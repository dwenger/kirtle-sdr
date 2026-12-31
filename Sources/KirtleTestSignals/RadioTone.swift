// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Half a second of quantized FM in the formats of spec 2, sections 4 and 9.
public func radioTone(rate: Int, frequency: Double = 1000, spike: Double = 0,
                      amplitude: Double = 0.5, deviation: Double = 0, depth: Double = 0.9) -> [UInt8] {
    let hf = rate == 768000
    let carrier = hf ? 200000.0 : Double(rate) / 4
    let step = 2 * Double.pi / Double(rate)
    var phase = 0.0
    var bytes: [UInt8] = []
    bytes.reserveCapacity(rate * (hf ? 2 : 1))
    func append(_ sample: Double) {
        let value = Int(sample.rounded())
        bytes.append(UInt8(truncatingIfNeeded: value))
        bytes.append(UInt8(truncatingIfNeeded: value >> 8))
    }
    for index in 0..<(rate/2) {
        phase += step * (deviation + 75000 * depth * sin(step * frequency * Double(index)))
        let angle = step * carrier * Double(index) + (hf ? phase : -phase)
        if hf {
            append(32768 * amplitude * sin(angle))
            append(32768 * (amplitude * cos(angle) + spike))
        } else {
            append(2048 + 2048 * amplitude * cos(angle))
        }
    }
    return bytes
}
