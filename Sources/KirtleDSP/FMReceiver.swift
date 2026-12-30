// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Accelerate

public enum Deemphasis: Sendable { case off, microseconds50, microseconds75 }

public struct FMMeasurements: Equatable, Sendable {
    /// Mean channel power in dBFS, floored at −200. Nil until 34 channel samples exist.
    public let channelPower: Float?
    /// Mean deviation in Hz after startup. Nil before measurement or if all products are zero.
    public let carrierOffset: Float?
}

/// A streaming mono FM receiver with history owned by one task.
public struct FMReceiver: ~Copyable {
    private var shift: FrequencyShift
    private var channelI = FIR.channel
    private var channelQ = FIR.channel
    private var audio = FIR.audio
    private let feedforward: Float
    private let feedback: Float
    private var previousI: Float = 0
    private var previousQ: Float = 0
    private var previousDemodulated: Float = 0
    private var previousEmphasized: Float = 0
    private var startupRemaining = 33
    private var measuredCount = 0
    private var powerSum = 0.0
    private var deviationSum = 0.0
    private var hasNonzeroProduct = false

    public init(stationOffset: Int, deemphasis: Deemphasis) throws(SignalFailure) {
        guard (-1_100_000...1_100_000).contains(stationOffset) else { throw .offsetOutOfRange(stationOffset) }
        shift = FrequencyShift(offset: stationOffset)
        let k: Double = switch deemphasis {
        case .off: 0
        case .microseconds50: 2 * 240_000 * 50e-6
        case .microseconds75: 2 * 240_000 * 75e-6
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
                let value = demodulatedAngle(real: x, imaginary: y)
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

    public var measurements: FMMeasurements {
        guard measuredCount > 0 else { return FMMeasurements(channelPower: nil, carrierOffset: nil) }
        let count = Double(measuredCount)
        return FMMeasurements(
            channelPower: Float(10 * log10(max(powerSum / count, 1e-20))),
            carrierOffset: hasNonzeroProduct ? Float(deviationSum / count * 75_000) : nil
        )
    }
}

func demodulatedAngle(real: Float, imaginary: Float) -> Float {
    if imaginary == 0 {
        if real < 0 { return 1.6 }
        if real == 0 { return 0 }
    }
    return atan2(imaginary, real) * Float(240_000 / (2 * Double.pi * 75_000))
}
