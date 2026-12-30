// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Every CI check for this repository. Run on Mac, from the repository root: swift run ci
import Foundation

struct CommandFailure: Error { let command: String, status: Int32 }

/// Runs a tool and shows its output. Throws if it fails.
func run(_ arguments: String...) throws {
    print("\n$ \(arguments.joined(separator: " "))")
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/env")
    process.arguments = arguments
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        throw CommandFailure(command: arguments.joined(separator: " "), status: process.terminationStatus)
    }
}

/// Runs a tool and returns its output. Throws if it fails.
func output(of arguments: String...) throws -> String {
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(filePath: "/usr/bin/env")
    process.arguments = arguments
    process.standardOutput = pipe
    try process.run()
    let data = try pipe.fileHandleForReading.readToEnd() ?? Data()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        throw CommandFailure(command: arguments.joined(separator: " "), status: process.terminationStatus)
    }
    return String(decoding: data, as: UTF8.self)
}

func checkPolicy() throws -> [String] {
    var problems: [String] = []
    // New files count too, so a problem shows up before it is committed.
    let listing = try output(of: "git", "ls-files", "-z", "--cached", "--others", "--exclude-standard")
    let paths = listing.split(separator: "\0").map(String.init).filter { FileManager.default.fileExists(atPath: $0) }
    guard paths.contains("Package.swift") else { return ["Run this from the repository root."] }
    for path in paths {
        guard let contents = String(data: try Data(contentsOf: URL(filePath: path)), encoding: .utf8) else { continue }
        problems += Policy.violations(path: path, contents: contents).map { "\(path): \($0)" }
    }
    problems += try Policy.entitlementViolations(Data(contentsOf: URL(filePath: Policy.entitlementsPath)))
        .map { "\(Policy.entitlementsPath): \($0)" }

    // A new repository has no commits yet.
    if try !output(of: "git", "rev-list", "--all", "--max-count=1").isEmpty {
        let addresses = try output(of: "git", "log", "--all", "--format=%ae%n%ce").split(separator: "\n").map(String.init)
        for address in Set(addresses) where !Policy.isPublicAddress(address) {
            problems.append("The commit history contains a personal email address.")
        }
    }
    return problems
}

setlinebuf(stdout)  // Keep this output in order with the tools it runs.
do {
    print("Checking repository rules")
    let problems = try checkPolicy()
    guard problems.isEmpty else {
        for problem in problems { print("error: \(problem)") }
        exit(1)
    }
    try run("swift", "test")
    // Release, because Debug adds an entitlement for the debugger and skips the optimizer.
    try run(
        "xcodebuild", "-project", "App/KirtleSDR.xcodeproj", "-scheme", "KirtleSDR", "-configuration", "Release",
        "-destination", "generic/platform=macOS", "-derivedDataPath", ".build/xcode", "-quiet",
        "CODE_SIGNING_ALLOWED=NO", "build")
    print("\nAll checks passed.")
} catch let failure as CommandFailure {
    print("error: \(failure.command) exited with status \(failure.status)")
    exit(1)
}
