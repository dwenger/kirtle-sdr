// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing

@testable import ci

private let notice = "// This Source Code Form is subject to the terms of the Mozilla Public\n"

@Test func ordinarySwiftPasses() {
    #expect(Policy.violations(path: "Sources/KirtleUI/A.swift", contents: notice + "import SwiftUI\n").isEmpty)
}

@Test(arguments: ["AccessoryAccess", "IOKit", "IOUSBHost"])
func usbFrameworksStayInTheirLayer(framework: String) {
    let contents = notice + "import \(framework)\n"
    #expect(Policy.violations(path: "Sources/KirtleUSB/A.swift", contents: contents).isEmpty)
    #expect(Policy.violations(path: "Sources/KirtleUI/A.swift", contents: contents).count == 1)
}

@Test func theOlderUSBLibraryIsRejectedEverywhere() {
    let contents = notice + "import IOKit.usb.IOUSBLib\n"
    #expect(Policy.violations(path: "Sources/KirtleUSB/A.swift", contents: contents).count == 1)
}

@Test func otherLanguagesAndMissingNoticesAreRejected() {
    #expect(Policy.violations(path: "tools/a.py", contents: "").count == 1)
    #expect(Policy.violations(path: "Sources/KirtleUI/A.swift", contents: "import SwiftUI").count == 1)
}

@Test func privateDetailsAreRejected() {
    // Assembled here so that this file passes the check itself.
    let address = ["someone", "example.com"].joined(separator: "@")
    let path = ["", "Users", "someone"].joined(separator: "/")
    let team = "DEVELOPMENT_TEAM" + " = ABCDE12345;"
    #expect(Policy.violations(path: "README.md", contents: address).count == 1)
    #expect(Policy.violations(path: "README.md", contents: path).count == 1)
    #expect(Policy.violations(path: "App/a.pbxproj", contents: team).count == 1)
    #expect(Policy.violations(path: "README.md", contents: "1+a@users.noreply.github.com").isEmpty)
}

@Test func anExtraEntitlementIsRejected() throws {
    let extra = ["com.apple.security.network.client": true]
    let plist = try PropertyListSerialization.data(fromPropertyList: extra, format: .xml, options: 0)
    #expect(try Policy.entitlementViolations(plist).count == 1)
}
