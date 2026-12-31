// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

package struct TestSignal {
    private let offset: Double
    private var index = 0
    private var modulationSum = 0.0

    package init(offset: Int) {
        self.offset = Double(offset)
    }

    package mutating func fm(amplitude: Double, modulation: Double) -> (i: Double, q: Double) {
        modulationSum += modulation
        let phase = (2 * Double.pi / 2_400_000) * (75_000 * modulationSum + offset * Double(index))
        index += 1
        return (amplitude * cos(phase), amplitude * sin(phase))
    }

    package static func multiplex(left: Double, right: Double, time: Double) -> Double {
        let angle = 2 * Double.pi * time
        return 0.9 * ((left + right) / 2 + (left - right) / 2 * sin(38_000 * angle))
            + 0.09 * sin(19_000 * angle) + 0.03 * sin(57_000 * angle)
    }

    package static func byte(_ sample: Double) -> UInt8 {
        UInt8(clamping: Int((127.5 * sample + 127.5).rounded()))
    }
}

package struct SignalRandom {
    private var state: UInt64

    package init(seed: UInt64) {
        state = seed
    }

    package mutating func next() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var value = state
        value = (value ^ (value >> 30)) &* 0xbf58476d1ce4e5b9
        value = (value ^ (value >> 27)) &* 0x94d049bb133111eb
        return value ^ (value >> 31)
    }

    package mutating func gaussianPair(deviation: Double) -> (i: Double, q: Double) {
        let uniform = (Double(next() >> 11) + 1) / 9_007_199_254_740_992
        let angle = 2 * Double.pi * Double(next() >> 11) / 9_007_199_254_740_992
        let radius = deviation * sqrt(-2 * log(uniform))
        return (radius * cos(angle), radius * sin(angle))
    }
}
