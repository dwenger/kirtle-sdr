// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Accelerate

public enum SignalFailure: Error, Equatable, Sendable {
    case offsetOutOfRange(Int)
    case incompleteSample(byteCount: Int)
    case transformUnavailable
    case unexpectedSample
}

/// Complex samples with I and Q in separate arrays of equal length.
public struct IQBlock: Equatable, Sendable {
    public let i: [Float], q: [Float]

    init(i: [Float], q: [Float]) {
        precondition(i.count == q.count)
        self.i = i
        self.q = q
    }
}

/// Stage 1. Throws for an odd byte count before converting anything.
public struct SampleConverter: Sendable {
    public private(set) var sampleCount = 0
    /// Samples where I or Q is 0 or 255.
    public private(set) var saturatedCount = 0

    public init() {}

    public mutating func convert(_ bytes: Span<UInt8>) throws(SignalFailure) -> IQBlock {
        guard bytes.count.isMultiple(of: 2) else { throw .incompleteSample(byteCount: bytes.count) }
        let count = bytes.count / 2
        guard count > 0 else { return IQBlock(i: [], q: []) }
        var i = Array(repeating: Float.zero, count: count)
        var q = i
        bytes.withUnsafeBufferPointer { input in
            i.withUnsafeMutableBufferPointer { real in
                q.withUnsafeMutableBufferPointer { imaginary in
                    guard let source = input.baseAddress, let real = real.baseAddress,
                          let imaginary = imaginary.baseAddress else { return }
                    vDSP_vfltu8(source, 2, real, 1, vDSP_Length(count))
                    vDSP_vfltu8(source + 1, 2, imaginary, 1, vDSP_Length(count))
                }
            }
        }
        for index in 0..<count {
            let real = i[index], imaginary = q[index]
            if real == 0 || real == 255 || imaginary == 0 || imaginary == 255 {
                saturatedCount += 1
            }
            i[index] = (real - 127.5) / 127.5
            q[index] = (imaginary - 127.5) / 127.5
        }
        sampleCount += count
        return IQBlock(i: i, q: q)
    }
}

struct FrequencyShift {
    let offset: Int
    private var phase = 0

    private let rate: Int

    init(offset: Int, rate: Int = 2_400_000) {
        self.rate = rate
        self.offset = offset
    }

    mutating func process(_ block: IQBlock) -> IQBlock {
        guard offset != 0, !block.i.isEmpty else { return block }
        let count = block.i.count
        var i = Array(repeating: Float.zero, count: count)
        var q = i
        for start in stride(from: 0, to: count, by: 240_000) {
            let end = start + min(240_000, count - start)
            var angles = Array(repeating: Float.zero, count: end - start)
            for index in angles.indices {
                angles[index] = Float(-2 * Double.pi * Double(phase) / Double(rate))
                phase = (phase + offset) % rate
            }
            var sine = angles
            var cosine = angles
            vForce.sincos(angles, sinResult: &sine, cosResult: &cosine)
            for index in start..<end {
                let s = sine[index - start], c = cosine[index - start]
                i[index] = block.i[index] * c - block.q[index] * s
                q[index] = block.i[index] * s + block.q[index] * c
            }
        }
        return IQBlock(i: i, q: q)
    }
}

struct FIR {
    let taps: [Float]
    let factor: Int
    private var history: [Float]

    static var channel: FIR { FMRate.recording.channel }
    static var audio: FIR { FMRate.recording.audio }

    init(rate: Double, cutoff: Double, factor: Int, radius: Int = 160) {
        self.factor = factor
        history = Array(repeating: 0, count: radius * 2)
        let beta = 7.85726
        let scale = Self.bessel(beta)
        let weights = (-radius...radius).map { index in
            let distance = Double(abs(index))
            let u = 2 * cutoff * distance / rate
            let sinc = u == 0 ? 1 : sin(Double.pi * u) / (Double.pi * u)
            let fraction = distance / Double(radius)
            return sinc * Self.bessel(beta * sqrt(1 - fraction * fraction)) / scale
        }
        let sum = weights.reduce(0, +)
        taps = weights.map { Float($0 / sum) }
    }

    private static func bessel(_ value: Double) -> Double {
        var term = 1.0
        var sum = 1.0
        var index = 1.0
        repeat {
            let ratio = value / (2 * index)
            term *= ratio * ratio
            sum += term
            index += 1
        } while term >= 1e-17 * sum
        return sum
    }

    mutating func process(_ input: [Float]) -> [Float] {
        history.append(contentsOf: input)
        let count = (history.count - (taps.count - 1)) / factor
        guard count > 0 else { return [] }
        let samples = history[(factor - 1)...]
        precondition(samples.count >= factor * (count - 1) + taps.count)
        var output = Array(repeating: Float.zero, count: count)
        vDSP.downsample(samples, decimationFactor: factor, filter: taps, result: &output)
        history.removeFirst(factor * count)
        return output
    }
}
