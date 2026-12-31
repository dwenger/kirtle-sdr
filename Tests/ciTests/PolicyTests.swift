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
    #expect(Policy.violations(path: "Sources/KirtleUSB/\u{0301}A.swift", contents: contents).isEmpty)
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

@Test func fileNamesAreCheckedBeforeReading() throws {
    try withPolicyFolder { root in
        let extensions = ["cu8", "cs8", "cs16", "cf32", "iq", "sigmf", "sigmf-data", "wav",
                          "caf", "aif", "aiff", "mp3", "m4a", "flac"]
        let rejected = extensions.map { "x.\($0)" } + ["a/B.WAV", ".wav", "x\u{0600}.wav"]
        let allowed = ["docs/mywav", "wav/notes.md", "iq.swift"]
        for path in rejected + allowed { try fixture(path, in: root) }
        var read: [String] = []
        let problems = try Policy.checkFiles(rejected + allowed, root: root) { path in
            read.append(path)
            return Data(notice.utf8)
        }
        #expect(read == allowed)
        for path in rejected { #expect(problems.contains { $0.hasPrefix(path + ":") }) }
        for path in allowed { #expect(!problems.contains { $0.hasPrefix(path + ":") }) }
    }
}

@Test func linksAreCheckedBeforeReadingOrFollowing() throws {
    try withPolicyFolder { root in
        try fixture("ordinary/notes.txt", in: root)
        try fixture("ordinary/\u{0301}notes.txt", in: root)
        try fixture("empty.cu8", in: root)
        for (path, target) in [("fixture.txt", "empty.cu8"), ("broken.txt", "absent.txt"), ("alias", "ordinary")] {
            try FileManager.default.createSymbolicLink(
                atPath: root.appending(path: path).path, withDestinationPath: target)
        }
        let rejected = ["fixture.txt", "broken.txt", "alias/notes.txt", "alias/\u{0301}notes.txt"]
        let problems = try Policy.checkFiles(rejected, root: root) { _ in
            Issue.record("A rejected path reached the reader")
            return Data()
        }
        for path in rejected { #expect(problems.contains { $0.hasPrefix(path + ":") }) }
    }
}

@Test func requiredEntitlementsAreCheckedFromTheScan() throws {
    try withPolicyFolder { root in
        let path = Policy.entitlementsPath
        for listed in [[], [path]] {
            let problems = try Policy.checkFiles(listed, root: root) { _ in
                Issue.record("A missing file reached the reader")
                return Data()
            }
            #expect(problems.contains { $0.hasPrefix(path + ":") })
        }
        try fixture(path, in: root)
        var read: [String] = []
        let valid = try PropertyListSerialization.data(fromPropertyList: [
            "com.apple.security.app-sandbox": true,
            "com.apple.developer.accessory-access.usb": true,
            "com.apple.security.temporary-exception.iokit-user-client-class": ["AppleUSBHostFrameworkInterfaceClient"],
        ], format: .xml, options: 0)
        for data in [Data([0xff]), Data("<plist><dict/></plist>".utf8), valid] {
            read.removeAll()
            let problems = try Policy.checkFiles([path], root: root) { name in
                read.append(name)
                return data
            }
            #expect(read == [path])
            #expect(problems.isEmpty == (data == valid))
        }
        let link = root.appending(path: path)
        try FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "missing")
        let rejected = try Policy.checkFiles([path], root: root) { _ in
            Issue.record("A rejected entitlement path reached the reader")
            return valid
        }
        #expect(rejected.contains { $0.hasPrefix(path + ":") })
    }
}

private func withPolicyFolder(_ body: (URL) throws -> Void) throws {
    let root = URL(filePath: ".build").appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    do { try body(root) } catch {
        try FileManager.default.removeItem(at: root)
        throw error
    }
    try FileManager.default.removeItem(at: root)
}

private func fixture(_ path: String, in root: URL) throws {
    let file = root.appending(path: path)
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data().write(to: file)
}

@Test func A22_onlyTheBundledNoticesMayIncludeAddresses() {
    let address = ["someone", "example.com"].joined(separator: "@")
    let path = "Sources/KirtleUI/Acknowledgements.txt"
    #expect(Policy.violations(path: path, contents: address).isEmpty)
    #expect(Policy.violations(path: "Tests/Acknowledgements.txt", contents: address).count == 1)
    let local = ["", "Users", "someone"].joined(separator: "/")
    #expect(Policy.violations(path: path, contents: local).count == 1)
}
