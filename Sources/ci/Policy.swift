// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// The repository rules that a compiler cannot check. AGENTS.md explains each one.
enum Policy {
    static let usbLayer = "Sources/KirtleUSB/"
    static let entitlementsPath = "App/KirtleSDR/KirtleSDR.entitlements"
    /// Languages other than Swift and Metal, by file extension.
    static let otherLanguages: Set<String> = [
        "c", "cc", "cpp", "cxx", "h", "hpp", "m", "mm", "s", "py", "rb", "pl", "sh", "zsh", "bash", "js", "ts", "go", "rs",
    ]

    private static let recordingExtensions: Set<String> = [
        "cu8", "cs8", "cs16", "cf32", "iq", "sigmf", "sigmf-data",
        "wav", "caf", "aif", "aiff", "mp3", "m4a", "flac",
    ]

    static func checkFiles(_ paths: [String], root: URL, read: (String) throws -> Data) throws -> [String] {
        var problems: [String] = []
        var checkedEntitlements = false
        for path in paths {
            if let name = path.unicodeScalars.split(separator: "/").last,
               let period = name.lastIndex(of: "."),
               recordingExtensions.contains(String(name[name.index(after: period)...]).lowercased()) {
                problems.append("\(path): recording files are not allowed")
                continue
            }
            if containsSymbolicLink(path, root: root) {
                problems.append("\(path): symbolic links are not allowed")
                continue
            }
            guard FileManager.default.fileExists(atPath: root.appending(path: path).path) else { continue }
            let data = try read(path)
            if path == entitlementsPath {
                checkedEntitlements = true
                do {
                    problems += try entitlementViolations(data).map { "\(path): \($0)" }
                } catch {
                    problems.append("\(path): invalid entitlements property list")
                }
            }
            if let contents = String(data: data, encoding: .utf8) {
                problems += violations(path: path, contents: contents).map { "\(path): \($0)" }
            }
        }
        if !checkedEntitlements {
            problems.append("\(entitlementsPath): required entitlements were not checked")
        }
        return problems
    }

    private static func containsSymbolicLink(_ path: String, root: URL) -> Bool {
        var location = root
        for component in path.unicodeScalars.split(separator: "/") {
            location.append(path: String(component))
            var status = stat()
            if lstat(location.path, &status) == 0, status.st_mode & S_IFMT == S_IFLNK {
                return true
            }
        }
        return false
    }

    /// Returns one message for each rule that a tracked text file breaks.
    static func violations(path: String, contents: String) -> [String] {
        var found: [String] = []
        let ext = (path as NSString).pathExtension.lowercased()

        if otherLanguages.contains(ext) { found.append("code must be Swift or Metal") }
        if ext == "swift" {
            if path != "Package.swift", !contents.hasPrefix("// This Source Code Form is subject to the terms of the Mozilla") {
                found.append("missing the MPL 2.0 notice")
            }
            if contents.contains(/^\s*(?:@\w+\s+)*(?:\w+\s+)?import\s+(?:\w+\s+)?IOKit\.usb/.anchorsMatchLineEndings()) { found.append("the older USB library is not allowed") }
            if !path.utf8.starts(with: usbLayer.utf8), contents.contains(/^\s*(?:@\w+\s+)*(?:\w+\s+)?import\s+(?:\w+\s+)?(?:AccessoryAccess|IOKit|IOUSBHost)\b/.anchorsMatchLineEndings()) {
                found.append("USB frameworks belong in \(usbLayer) only")
            }
        }
        if ext == "pbxproj" || ext == "xcconfig", contents.contains(/DEVELOPMENT_TEAM\s*=\s*"?[A-Z0-9]{10}/) {
            found.append("the signing team belongs in App/Local.xcconfig, which is not tracked")
        }
        if contents.contains(/\/Users\/[A-Za-z0-9]/) { found.append("contains a path from someone's Mac") }
        for match in contents.matches(of: /[A-Za-z0-9._%+\-]+@[A-Za-z0-9\-]+(?:\.[A-Za-z0-9\-]+)*\.[A-Za-z]{2,}/)
        where !path.utf8.elementsEqual("Sources/KirtleUI/Acknowledgements.txt".utf8) && !isPublicAddress(String(match.output)) {
            found.append("contains an email address")
        }
        return found
    }

    /// Addresses that identify nobody's mailbox.
    static func isPublicAddress(_ address: String) -> Bool {
        address.hasSuffix("@users.noreply.github.com") || address == "noreply@github.com" || address.hasPrefix("git@")
    }

    /// The app's permissions must match this list exactly, so a new one is always a deliberate change.
    static func entitlementViolations(_ plist: Data) throws -> [String] {
        let actual = try PropertyListSerialization.propertyList(from: plist, format: nil) as? NSDictionary
        let expected: NSDictionary = [
            "com.apple.security.app-sandbox": true,
            "com.apple.developer.accessory-access.usb": true,
            "com.apple.security.temporary-exception.iokit-user-client-class": ["AppleUSBHostFrameworkInterfaceClient"],
        ]
        return actual == expected ? [] : ["does not match the approved entitlements in Sources/ci/Policy.swift"]
    }
}
