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

    fileprivate init(read number: UInt8, _ label: LocalizedStringResource, length: Int, index: UInt16 = 0) {
        self.number = number
        direction = 0xC0
        value = 0
        self.index = index
        self.length = length
        payload = []
        name = String(localized: label)
    }

    fileprivate init(write number: UInt8, _ label: LocalizedStringResource, value: UInt16 = 0,
                     index: UInt16 = 0, frequency: UInt32? = nil) {
        self.number = number
        direction = 0x40
        self.value = value
        self.index = index
        payload = frequency.map { withUnsafeBytes(of: $0, Array.init) } ?? []
        length = payload.count
        name = String(localized: label)
    }
}

enum MiniRequest: CaseIterable {
    case off, on, rate, frequency, lna, mixer, vga, lnaOff, mixerOff, biasOff, count, rates, packingOff

    func control(index: UInt16 = 0, hz: UInt32 = 0) -> Control {
        switch self {
        case .off: Control(write: 1, .receiverOff)
        case .on: Control(write: 1, .receiverOn, value: 1)
        case .rate: Control(read: 12, .setRate, length: 1, index: index)
        case .frequency: Control(write: 13, .frequency, frequency: hz.littleEndian)
        case .lna: Control(read: 14, .lna, length: 1, index: index)
        case .mixer: Control(read: 15, .mixer, length: 1, index: index)
        case .vga: Control(read: 16, .vga, length: 1, index: index)
        case .lnaOff: Control(read: 17, .lnaOff, length: 1)
        case .mixerOff: Control(read: 18, .mixerOff, length: 1)
        case .biasOff: Control(write: 21, .biasOff, index: 45)
        case .count: Control(read: 25, .rateCount, length: 4)
        case .rates: Control(read: 25, .rates, length: Int(index) * 4, index: index)
        case .packingOff: Control(read: 26, .packingOff, length: 1)
        }
    }
}

enum HFRequest: CaseIterable {
    case off, on, frequency, count, rates, rate, board, automatic, attenuation, preamp, tuning

    func control(index: UInt16 = 0, khz: UInt32 = 0) -> Control {
        switch self {
        case .off: Control(write: 1, .receiverOff)
        case .on: Control(write: 1, .receiverOn, value: 1)
        case .frequency: Control(write: 2, .frequency, frequency: khz.bigEndian)
        case .count: Control(read: 3, .rateCount, length: 4)
        case .rates: Control(read: 3, .rates, length: Int(index) * 4, index: index)
        case .rate: Control(write: 4, .setRate, index: index)
        case .board: Control(read: 7, .board, length: 20)
        case .automatic: Control(write: 10, .automatic, value: 1)
        case .attenuation: Control(write: 12, .attenuation)
        case .preamp: Control(write: 13, .preamp)
        case .tuning: Control(read: 16, .tuning, length: 4)
        }
    }
}
