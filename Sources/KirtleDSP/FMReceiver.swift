// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Accelerate

public enum Deemphasis: Sendable { case off, microseconds50, microseconds75 }

public struct FMMeasurements: Equatable, Sendable {
    /// Mean channel power in dBFS, floored at −200. Nil until the first measurement after startup.
    public let channelPower: Float?
    /// Mean deviation in Hz after startup. Nil before measurement or if all products are zero.
    public let carrierOffset: Float?
}

/// Input rates and filter dimensions from spec 2, section 5.
public enum FMRate: Int, Sendable {
    case recording = 2_400_000, fiveMHz = 5_000_000, sixMHz = 6_000_000, discovery = 768_000

    var channelRate: Int {
        switch self {
        case .recording: 240_000
        case .fiveMHz, .sixMHz: 250_000
        case .discovery: 256_000
        }
    }

    public var audioRate: Int { channelRate / 5 }

    var channel: FIR {
        let radius = switch self {
        case .recording: 160
        case .fiveMHz, .sixMHz: 320
        case .discovery: 50
        }
        return FIR(rate: Double(rawValue), cutoff: Double(channelRate) / 2,
                   factor: rawValue / channelRate, radius: radius)
    }

    var audio: FIR { FIR(rate: Double(channelRate), cutoff: 17_000, factor: 5) }
}

/// A streaming mono FM receiver with history owned by one task.
public struct FMReceiver: ~Copyable {
    private var shift: FrequencyShift
    private var channelI: FIR
    private var channelQ: FIR
    private var audio: FIR
    private let channelRate: Int
    public var audioRate: Int { channelRate / 5 }
    private let feedforward: Float
    private let feedback: Float
    private var previousI: Float = 0
    private var previousQ: Float = 0
    private var previousDemodulated: Float = 0
    private var previousEmphasized: Float = 0
    private var startupRemaining: Int
    private var measuredCount = 0
    private var powerSum = 0.0
    private var deviationSum = 0.0
    private var hasNonzeroProduct = false

    public init(stationOffset: Int, deemphasis: Deemphasis, sampleRate: FMRate = .recording) throws(SignalFailure) {
        let limit = sampleRate.rawValue / 2 - 100_000
        guard (-limit...limit).contains(stationOffset) else { throw .offsetOutOfRange(stationOffset) }
        shift = FrequencyShift(offset: stationOffset, rate: sampleRate.rawValue)
        channelRate = sampleRate.channelRate
        channelI = sampleRate.channel
        channelQ = channelI
        audio = sampleRate.audio
        startupRemaining = (channelI.taps.count + channelI.factor - 1) / channelI.factor
        let k: Double = switch deemphasis {
        case .off: 0
        case .microseconds50: 2 * Double(channelRate) * 50e-6
        case .microseconds75: 2 * Double(channelRate) * 75e-6
        }
        feedforward = k == 0 ? 0 : Float(1 / (1 + k))
        feedback = k == 0 ? 0 : Float((k - 1) / (1 + k))
    }

    public mutating func process(_ block: IQBlock) -> [Float] {
        guard !block.i.isEmpty else { return [] }
        let shifted = shift.process(block)
        let real = channelI.process(shifted.i)
        let imaginary = channelQ.process(shifted.q)
        guard !real.isEmpty else { return [] }
        var demodulated = Array(repeating: Float.zero, count: real.count)
        for index in real.indices {
            let i = real[index], q = imaginary[index]
            if startupRemaining > 0 {
                startupRemaining -= 1
            } else {
                let x = i * previousI + q * previousQ
                let y = q * previousI - i * previousQ
                let value = demodulatedAngle(real: x, imaginary: y, rate: channelRate)
                measuredCount += 1
                powerSum += Double(i) * Double(i) + Double(q) * Double(q)
                deviationSum += Double(value)
                hasNonzeroProduct = hasNonzeroProduct || x != 0 || y != 0
                demodulated[index] = value
            }
            previousI = i
            previousQ = q
        }
        if feedforward != 0 {
            for index in demodulated.indices {
                let value = demodulated[index]
                let filtered = (value + previousDemodulated) * feedforward + previousEmphasized * feedback
                demodulated[index] = filtered
                previousDemodulated = value
                previousEmphasized = filtered
            }
        }
        return audio.process(demodulated)
    }

    /// Begin a new measurement interval without changing filter history.
    public mutating func takeMeasurements() -> FMMeasurements {
        let result = measurements
        measuredCount = 0
        powerSum = 0
        deviationSum = 0
        hasNonzeroProduct = false
        return result
    }

    public var measurements: FMMeasurements {
        guard measuredCount > 0 else { return FMMeasurements(channelPower: nil, carrierOffset: nil) }
        let count = Double(measuredCount)
        return FMMeasurements(
            channelPower: Float(10 * log10(max(powerSum / count, 1e-20))),
            carrierOffset: hasNonzeroProduct ? Float(deviationSum / count * 75_000) : nil
        )
    }
}

func demodulatedAngle(real: Float, imaginary: Float, rate: Int = 240_000) -> Float {
    if imaginary == 0 {
        if real < 0 { return Float(rate) / 150_000 }
        if real == 0 { return 0 }
    }
    return atan2(imaginary, real) * Float(Double(rate) / (2 * Double.pi * 75_000))
}
