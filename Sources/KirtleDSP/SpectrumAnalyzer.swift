// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Accelerate

public struct SpectrumFrame: Equatable, Sendable {
    public let firstSample: Int
    /// 4,096 levels in dBFS, lowest frequency first.
    public let levels: [Float]

    public static func frequency(ofBin bin: Int) -> Double {
        (Double(bin) - 2048) * 2_400_000 / 4096
    }
}

/// Accumulates nonoverlapping spectrum frames from successive input blocks.
public struct SpectrumAnalyzer: ~Copyable {
    private static let transformSize = 4096
    private static let transformsPerFrame = 20
    private let transform: vDSP.DiscreteFourierTransform<Float>
    private let window: [Float]
    private let normalization: Float
    private var inputI = Array(repeating: Float.zero, count: Self.transformSize)
    private var inputQ = Array(repeating: Float.zero, count: Self.transformSize)
    private var outputI = Array(repeating: Float.zero, count: Self.transformSize)
    private var outputQ = Array(repeating: Float.zero, count: Self.transformSize)
    private var power = Array(repeating: Float.zero, count: Self.transformSize)
    private var filled = 0
    private var transforms = 0
    private var firstSample = 0

    public init() throws(SignalFailure) {
        do {
            transform = try vDSP.DiscreteFourierTransform(
                count: Self.transformSize, direction: .forward, transformType: .complexComplex, ofType: Float.self
            )
        } catch {
            throw .transformUnavailable
        }
        let weights = (0..<Self.transformSize).map { index in
            0.5 - 0.5 * cos(2 * Double.pi * Double(index) / Double(Self.transformSize))
        }
        let sum = weights.reduce(0, +)
        window = weights.map(Float.init)
        normalization = Float(1 / (Double(Self.transformsPerFrame) * sum * sum))
    }

    public mutating func process(_ block: IQBlock) -> [SpectrumFrame] {
        var frames: [SpectrumFrame] = []
        var start = 0
        while start < block.i.count {
            let count = min(Self.transformSize - filled, block.i.count - start)
            for index in 0..<count {
                let destination = filled + index
                inputI[destination] = block.i[start + index] * window[destination]
                inputQ[destination] = block.q[start + index] * window[destination]
            }
            start += count
            filled += count
            guard filled == Self.transformSize else { continue }
            transform.transform(inputReal: inputI, inputImaginary: inputQ, outputReal: &outputI, outputImaginary: &outputQ)
            for bin in power.indices {
                let real = outputI[bin], imaginary = outputQ[bin]
                power[bin] += real * real + imaginary * imaginary
            }
            filled = 0
            transforms += 1
            if transforms == Self.transformsPerFrame {
                let levels = power.indices.map { bin in
                    let shifted = (bin + Self.transformSize / 2) % Self.transformSize
                    return 10 * log10(max(power[shifted] * normalization, 1e-20))
                }
                frames.append(SpectrumFrame(firstSample: firstSample, levels: levels))
                firstSample += Self.transformSize * Self.transformsPerFrame
                transforms = 0
                power = Array(repeating: 0, count: Self.transformSize)
            }
        }
        return frames
    }
}
