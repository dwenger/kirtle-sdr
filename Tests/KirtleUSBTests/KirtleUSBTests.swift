// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing

@testable import KirtleUSB

@Test(arguments: [
    (UInt8(0x81), UInt8(2), EndpointKind.bulkInput),
    (0x01, 2, .other),  // bulk output
    (0x81, 3, .other),  // interrupt input
    (0x82, 1, .other),  // isochronous input
])
func endpointKind(address: UInt8, attributes: UInt8, expected: EndpointKind) {
    #expect(EndpointKind(address: address, attributes: attributes) == expected)
}

@Test func failureKeepsTheSystemCode() {
    let error = NSError(domain: "IOUSBHostErrorDomain", code: Int(Int32(bitPattern: 0xE000_02C9)))
    let failure = USBFailure(step: .openInterface, error: error)
    #expect(failure.step == .openInterface)
    #expect(failure.detail.contains("IOUSBHostErrorDomain 0xe00002c9"))
}
