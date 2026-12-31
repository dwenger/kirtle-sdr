// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
@testable import KirtleDecode

private func inTemporaryFolder(_ body: (URL) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer {
        do { try FileManager.default.removeItem(at: folder) }
        catch { Issue.record("Could not remove test directory") }
    }
    try body(folder)
}

private final class TestBundleMarker {}

private func execute(_ args: [String], in folder: URL, closing descriptor: Int? = nil) throws
    -> (code: Int32, out: String, err: String) {
    let executable = Bundle(for: TestBundleMarker.self).bundleURL.deletingLastPathComponent().appending(path: "kirtle-decode")
    let process = Process()
    process.currentDirectoryURL = folder
    if let descriptor {
        let scripts = ["exec \"$@\" 0<&-", "exec \"$@\" 1>&-", "exec \"$@\" 2>&-"]
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", scripts[descriptor], "sh", executable.path] + args
    } else {
        process.executableURL = executable
        process.arguments = args
    }
    let out = Pipe()
    let err = Pipe()
    process.standardOutput = out
    process.standardError = err
    try process.run()
    process.waitUntilExit()
    return (process.terminationStatus,
            String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self),
            String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
}

private func decodeArguments(_ input: String, _ output: String) -> [String] {
    ["decode", input, "--offset", "0", "--deemphasis", "75", "--output", output]
}

private func generateArguments(_ output: String) -> [String] {
    ["generate", output, "--seconds", "1", "--offset", "0"]
}

@Test func pathsThroughLinkedFolder() throws {
    try inTemporaryFolder { folder in
        let real = folder.appending(path: "real")
        let sub = real.appending(path: "sub")
        let files = FileManager.default
        try files.createDirectory(at: sub, withIntermediateDirectories: true)
        try files.createSymbolicLink(at: folder.appending(path: "link"), withDestinationURL: sub)
        try Data(repeating: 127, count: 100).write(to: real.appending(path: "-in.cu8"))
        try Data("RIFF".utf8).write(to: folder.appending(path: "-in.cu8"))
        let decoded = try execute(decodeArguments("link/../-in.cu8", "plain.wav"), in: folder)
        #expect(decoded.code == 0)
        #expect(files.fileExists(atPath: folder.appending(path: "plain.wav").path))

        let wav = "e\u{301}.wav"
        let raw = "e\u{301}.cu8"
        for name in [wav, raw] {
            try files.createDirectory(at: folder.appending(path: name), withIntermediateDirectories: false)
        }
        let linkedDecode = try execute(decodeArguments("real/-in.cu8", "link/../" + wav), in: folder)
        #expect(linkedDecode.code == 0)
        #expect(files.fileExists(atPath: real.appending(path: wav).path))
        #expect(linkedDecode.out.utf8.split(separator: 10).contains {
            $0.elementsEqual("Wrote      \(wav), 0.0 s, 0 samples limited".utf8)
        })
        let linkedGenerate = try execute(generateArguments("link/../" + raw), in: folder)
        #expect(linkedGenerate.code == 0)
        #expect(files.fileExists(atPath: real.appending(path: raw).path))
        #expect(Array(linkedGenerate.out.utf8) == Array("Wrote      \(raw), 1.0 s\n".utf8))
    }
}

@Test func executableStreams() throws {
    try inTemporaryFolder { folder in
        let progress = (1...10).map { "\($0 * 10)%\n" }.joined()
        try Data(repeating: 127, count: 100).write(to: folder.appending(path: "-in.cu8"))
        var baselineRaw = Data()
        var baselineWAV = Data()
        for descriptor: Int? in [nil, 0, 1, 2] {
            let raw = "-generated.cu8"
            let generated = try execute(generateArguments(raw), in: folder, closing: descriptor)
            #expect(generated.code == 0)
            #expect(generated.out == (descriptor == 1 ? "" : "Wrote      \(raw), 1.0 s\n"))
            #expect(generated.err == (descriptor == 2 ? "" : progress))
            let wav = "decoded.wav"
            let decoded = try execute(decodeArguments("-in.cu8", wav), in: folder, closing: descriptor)
            #expect(decoded.code == 0)
            #expect(decoded.err == (descriptor == 2 ? "" : progress))
            if descriptor == 1 {
                #expect(decoded.out.isEmpty)
            } else {
                let expected = """
                    Read       0.0 s (50 samples)
                    Wrote      decoded.wav, 0.0 s, 0 samples limited
                    Channel    not measured
                    Carrier    not measured
                    Overload   0.00% of samples
                    Spectrum   not measured

                    """
                #expect(decoded.out.hasPrefix(expected))
                let speed = decoded.out.dropFirst(expected.count)
                #expect(speed.wholeMatch(of: /Speed      [0-9]+(?:,[0-9]{3})*\.[0-9]x real time\n/) != nil)
            }
            let rawURL = folder.appending(path: raw)
            let wavURL = folder.appending(path: wav)
            if generated.code == 0, decoded.code == 0 {
                let rawBytes = try Data(contentsOf: rawURL)
                let wavBytes = try Data(contentsOf: wavURL)
                if descriptor == nil {
                    baselineRaw = rawBytes
                    baselineWAV = wavBytes
                }
                #expect(rawBytes.count == 4_800_000)
                #expect(rawBytes == baselineRaw)
                #expect(wavBytes == baselineWAV)
                try FileManager.default.removeItem(at: rawURL)
                try FileManager.default.removeItem(at: wavURL)
            }
        }
    }
}

@Test func executableMissingFiles() throws {
    try inTemporaryFolder { folder in
        let usage = "Usage: kirtle-decode decode INPUT --offset HZ --deemphasis 50|75 --output OUTPUT.wav or kirtle-decode generate OUTPUT.cu8 --seconds SECONDS --offset HZ\n"
        for (arguments, message) in [
            (["decode", "--offset", "1", "--deemphasis", "75", "--output", "x.wav"],
             "Missing input file. Supply it after decode."),
            (["generate", "--seconds", "1", "--offset", "0"],
             "Missing output file. Supply it after generate."),
        ] {
            let result = try execute(arguments, in: folder)
            #expect(result.code == 64)
            #expect(result.out.isEmpty)
            #expect(result.err == message + "\n" + usage)
        }
    }
}

@Test func fileNameControls() {
    let file = URL(fileURLWithPath: "/hidden/a\nb\tc\u{1B}d\u{7F}e\u{80}f\u{2028}.wav")
    #expect(displayFileName(file) == "a?b?c?d?e?f?.wav")
}
