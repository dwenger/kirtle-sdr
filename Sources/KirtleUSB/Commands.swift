// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

// Spec 2, section 4. Only the two request tables can construct a vendor transfer.
struct Control: Sendable {
    let number: UInt8
    let direction: UInt8
    let value: UInt16
    let index: UInt16
    let length: Int
    let payload: [UInt8]
    let name: String

    fileprivate init(_ number: UInt8, _ label: LocalizedStringResource, read: Int = 0,
                     value: UInt16 = 0, index: UInt16 = 0, frequency: UInt32? = nil) {
        self.number = number
        direction = read == 0 ? 0x40 : 0xC0
        self.value = value
        self.index = index
        payload = frequency.map { withUnsafeBytes(of: $0, Array.init) } ?? []
        length = max(read, payload.count)
        name = String(localized: label)
    }
}

enum MiniRequest: CaseIterable {
    case off, on, rate, frequency, lna, mixer, vga, lnaOff, mixerOff, biasOff, count, rates, packingOff

    func control(index: UInt16 = 0, hz: UInt32 = 0) -> Control {
        switch self {
        case .off: Control(1, .receiverOff)
        case .on: Control(1, .receiverOn, value: 1)
        case .rate: Control(12, .setRate, read: 1, index: index)
        case .frequency: Control(13, .frequency, frequency: hz.littleEndian)
        case .lna: Control(14, .lna, read: 1, index: index)
        case .mixer: Control(15, .mixer, read: 1, index: index)
        case .vga: Control(16, .vga, read: 1, index: index)
        case .lnaOff: Control(17, .lnaOff, read: 1)
        case .mixerOff: Control(18, .mixerOff, read: 1)
        case .biasOff: Control(21, .biasOff, index: 45)
        case .count: Control(25, .rateCount, read: 4)
        case .rates: Control(25, .rates, read: Int(index) * 4, index: index)
        case .packingOff: Control(26, .packingOff, read: 1)
        }
    }
}

enum HFRequest: CaseIterable {
    case off, on, frequency, count, rates, rate, board, automatic, attenuation, preamp, tuning

    func control(index: UInt16 = 0, khz: UInt32 = 0) -> Control {
        switch self {
        case .off: Control(1, .receiverOff)
        case .on: Control(1, .receiverOn, value: 1)
        case .frequency: Control(2, .frequency, frequency: khz.bigEndian)
        case .count: Control(3, .rateCount, read: 4)
        case .rates: Control(3, .rates, read: Int(index) * 4, index: index)
        case .rate: Control(4, .setRate, index: index)
        case .board: Control(7, .board, read: 20)
        case .automatic: Control(10, .automatic, value: 1)
        case .attenuation: Control(12, .attenuation)
        case .preamp: Control(13, .preamp)
        case .tuning: Control(16, .tuning, read: 4)
        }
    }
}
