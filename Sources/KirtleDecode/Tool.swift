// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.


import AVFAudio
import Darwin
import Foundation
import KirtleDSP
import KirtleTestSignals

enum DecodeCommand {
    case decode(input: String, output: String, offset: Int, emphasis: Deemphasis)
    case generate(output: String, seconds: Int, offset: Int)
}

struct ToolFailure: Error {
    let code: Int32
    let message: LocalizedStringResource
    let system: String?

    init(_ code: Int32, _ message: LocalizedStringResource, errno: Int32? = nil) {
        self.code = code
        self.message = message
        system = errno.map { String(cString: strerror($0)) }
    }

    init(_ code: Int32, _ message: LocalizedStringResource, error: any Error) {
        self.code = code
        self.message = message
        let problem = error as NSError
        system = problem.domain.unicodeScalars.allSatisfy {
            "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-".unicodeScalars.contains($0)
        } ? "\(problem.domain) \(problem.code)" : String(problem.code)
    }
}

struct POSIXResult {
    let count: Int
    let error: Int32

    init(_ count: Int) {
        self.count = count
        error = count < 0 ? errno : 0
    }

    init(count: Int, error: Int32) {
        self.count = count
        self.error = error
    }
}

struct DecodeHooks {
    var readInput: (Int32, UnsafeMutableRawBufferPointer) throws -> POSIXResult = {
        POSIXResult(Darwin.read($0, $1.baseAddress, $1.count))
    }
    var didConvert: ([UInt8]) -> Void = { _ in }
    var makeRawBlock: (inout TestSignal, Range<Int>) -> [UInt8] = makeRawSamples
    var didDecode: (DecodeReport) -> Void = { _ in }
    var didMeasureSpectrum: (SpectrumFrame) -> Void = { _ in }
    var writeRaw: (Int32, UnsafeRawBufferPointer) -> POSIXResult = {
        POSIXResult(Darwin.write($0, $1.baseAddress, $1.count))
    }
    var syncRaw: (Int32) -> Int32 = { fsync($0) == 0 ? 0 : errno }
    var closeRaw: (Int32) -> Int32 = { Darwin.close($0) == 0 ? 0 : errno }
    var writeWAV: (AVAudioFile, AVAudioPCMBuffer) throws -> Void = { try $0.write(from: $1) }
    var wavFacts: (AVAudioFile) -> WAVFacts = { WAVFacts($0) }
    var readWAV: (AVAudioFile, AVAudioPCMBuffer) throws -> Void = { try $0.read(into: $1) }
    var makeSpectrum: () throws(SignalFailure) -> SpectrumAnalyzer = defaultSpectrum
    var region: () -> Locale = { .current }
    var beforeCheck: (URL) throws -> Void = { _ in }
    var beforePublish: (URL) throws -> Void = { _ in }
    var publish: (URL, URL) -> Int32 = { source, destination in
        source.path.withCString { from in
            destination.path.withCString { to in
                renamex_np(from, to, UInt32(RENAME_EXCL)) == 0 ? 0 : errno
            }
        }
    }
    var makeTemporary: (URL) throws -> URL = {
        try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                    appropriateFor: $0, create: true)
    }
    var removeTemporary: (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }
}

private func defaultSpectrum() throws(SignalFailure) -> SpectrumAnalyzer {
    try SpectrumAnalyzer()
}

func readArguments(_ arguments: [String]) throws -> DecodeCommand {
    guard let command = arguments.first, !command.isEmpty else { throw ToolFailure(64, .missingCommand) }
    let allowed: [String]
    let missingFile: LocalizedStringResource
    switch command {
    case "decode":
        allowed = ["--offset", "--deemphasis", "--output"]
        missingFile = .missingInputFile
    case "generate":
        allowed = ["--seconds", "--offset"]
        missingFile = .missingOutputFile
    default: throw ToolFailure(64, .unknownCommand)
    }
    let knownOptions = ["--offset", "--deemphasis", "--output", "--seconds"]
    guard arguments.count >= 2, !arguments[1].isEmpty, !knownOptions.contains(arguments[1])
    else { throw ToolFailure(64, missingFile) }
    guard arguments.allSatisfy({ !$0.utf8.contains(0) }) else { throw ToolFailure(64, .invalidArguments) }
    let file = arguments[1]
    var options: [String: String] = [:]
    for index in stride(from: 2, to: arguments.count, by: 2) {
        let option = arguments[index]
        guard knownOptions.contains(option) else { throw ToolFailure(64, .unknownOption) }
        guard allowed.contains(option) else { throw ToolFailure(64, .optionUnavailable(option)) }
        guard options[option] == nil else { throw ToolFailure(64, .repeatedOption(option)) }
        guard index + 1 < arguments.count, !arguments[index + 1].isEmpty,
              !knownOptions.contains(arguments[index + 1]) else { throw ToolFailure(64, .missingOptionValue(option)) }
        options[option] = arguments[index + 1]
    }
    if let missing = allowed.first(where: { options[$0] == nil }) {
        throw ToolFailure(64, .missingOption(missing))
    }
    guard let text = options["--offset"], let offset = Int(text), (-1_100_000...1_100_000).contains(offset)
    else { throw ToolFailure(64, .invalidOffset) }
    if command == "generate" {
        guard file.lowercased().hasSuffix(".cu8")
        else { throw ToolFailure(64, .invalidRawName) }
        guard let text = options["--seconds"], let seconds = Int(text), (1...600).contains(seconds)
        else { throw ToolFailure(64, .invalidSeconds) }
        return .generate(output: file, seconds: seconds, offset: offset)
    }
    let emphasis: Deemphasis
    switch options["--deemphasis"] {
    case "50": emphasis = .microseconds50
    case "75": emphasis = .microseconds75
    default: throw ToolFailure(64, .invalidEmphasis)
    }
    guard let path = options["--output"], path.lowercased().hasSuffix(".wav")
    else { throw ToolFailure(64, .invalidWAVName) }
    return .decode(input: file, output: path, offset: offset, emphasis: emphasis)
}

func checkInputSize(_ size: Int64) throws {
    guard size >= 100 else { throw ToolFailure(65, .tooShort) }
    guard size <= 207_360_000_000 else { throw ToolFailure(65, .tooLong) }
}

func systemCheck(_ call: @autoclosure () -> Int32, _ code: Int32, _ message: LocalizedStringResource) throws {
    if call() != 0 {
        let error = errno
        throw ToolFailure(code, message, errno: error)
    }
}

func resolveOutput(_ path: String) throws -> URL {
    let bytes = path.utf8
    let nameStart = bytes.lastIndex(of: 0x2F).map { bytes.index(after: $0) } ?? bytes.startIndex
    let folder = nameStart == bytes.startIndex ? "." : String(decoding: bytes[..<nameStart], as: UTF8.self)
    let name = String(decoding: bytes[nameStart...], as: UTF8.self)
    guard let resolved = folder.withCString({ realpath($0, nil) }) else {
        throw ToolFailure(73, .outputFolder, errno: errno)
    }
    defer { free(resolved) }
    let directory = String(cString: resolved)
    return URL(fileURLWithPath: (directory == "/" ? directory : directory + "/") + name)
}

private func checkOutput(_ output: URL) throws {
    var info = stat()
    let error = output.path.withCString { path in lstat(path, &info) == 0 ? 0 : errno }
    if error == 0 {
        let message: LocalizedStringResource = info.st_mode & S_IFMT == S_IFREG
            ? .outputExists(displayFileName(output)) : .outputTaken
        throw ToolFailure(73, message)
    }
    guard error == ENOENT else { throw ToolFailure(73, .outputFolder, errno: error) }
    let folder = output.deletingLastPathComponent()
    try folder.path.withCString { path in
        try systemCheck(stat(path, &info), 73, .outputFolder)
        guard info.st_mode & S_IFMT == S_IFDIR else { throw ToolFailure(73, .outputFolder) }
        try systemCheck(access(path, W_OK | X_OK), 73, .outputFolder)
    }
}

func withPublishedFile<Result>(
    output: URL, extension suffix: String, hooks: DecodeHooks, cleanupFailed: () -> Void,
    build: (URL) throws -> Result, check: (URL) throws -> Void
) throws -> (Result, ContinuousClock.Instant) {
    try checkOutput(output)
    let directory: URL
    do {
        directory = try hooks.makeTemporary(output.deletingLastPathComponent())
    } catch {
        throw ToolFailure(73, .temporaryFolder, error: error)
    }
    defer {
        do { try hooks.removeTemporary(directory) }
        catch { cleanupFailed() }
    }
    let file = directory.appending(path: "output.\(suffix)")
    let result = try build(file)
    do { try hooks.beforeCheck(file) }
    catch { throw ToolFailure(74, .beforeCheckFailed, error: error) }
    try check(file)
    do { try hooks.beforePublish(file) }
    catch { throw ToolFailure(74, .publishFailed, error: error) }
    let error = hooks.publish(file, output)
    switch error {
    case 0: return (result, .now)
    case EEXIST: throw ToolFailure(73, .outputTaken, errno: error)
    case ENOTSUP: throw ToolFailure(73, .publishUnsupported, errno: error)
    default:
        try checkOutput(output)
        throw ToolFailure(74, .publishFailed, errno: error)
    }
}

struct Progress {
    private var next = 1

    mutating func update(done: Int, total: Int, emit: (LocalizedStringResource) -> Void) {
        while next <= 10, done >= (total / 10) * next + ((total % 10) * next + 9) / 10 {
            emit(.progressValue(String(next * 10)))
            next += 1
        }
    }
}

/// Runs the command and returns its process exit code.
public func runDecode(_ arguments: [String]) -> Int32 {
    for descriptor in Int32(0)...2 {
        if fcntl(descriptor, F_GETFD) >= 0 { continue }
        guard errno == EBADF else { return 70 }
        let replacement = open("/dev/null", O_RDWR)
        guard replacement == descriptor else {
            if replacement >= 0 { _ = Darwin.close(replacement) }
            return 70
        }
    }
    return runDecode(arguments, hooks: DecodeHooks(), stdout: {
        writeLine($0, to: .standardOutput)
    }, stderr: {
        writeLine($0, to: .standardError)
    })
}

private func writeLine(_ text: String, to stream: FileHandle) {
    let fd = stream.fileDescriptor
    let previous = fcntl(fd, F_GETNOSIGPIPE)
    guard previous >= 0, fcntl(fd, F_SETNOSIGPIPE, 1) == 0 else { return }
    defer { _ = fcntl(fd, F_SETNOSIGPIPE, previous) }
    // A closed stream cannot change the result of a publish.
    try? stream.write(contentsOf: Data((text + "\n").utf8))
}

func runDecode(_ arguments: [String], hooks: DecodeHooks, stdout: (String) -> Void, stderr: (String) -> Void) -> Int32 {
    let region = hooks.region()
    var cleanupFailed = false
    func recordCleanupFailure() { cleanupFailed = true }
    defer { if cleanupFailed { emit(.cleanupWarning) } }

    func emit(_ resource: LocalizedStringResource) {
        stderr(localized(resource, region: region))
    }
    do {
        switch try readArguments(arguments) {
        case let .decode(input, output, offset, emphasis):
            let (report, speed) = try decodeFile(input: input, output: output, offset: offset, emphasis: emphasis,
                                                 hooks: hooks, emit: emit, cleanupFailed: recordCleanupFailure)
            hooks.didDecode(report)
            stdout(formatReport(report, speed: speed, region: region))
        case let .generate(path, seconds, offset):
            let output = try resolveOutput(path)
            try generateFile(output: output, seconds: seconds, offset: offset, hooks: hooks, emit: emit, cleanupFailed: recordCleanupFailure)
            stdout(localized(.wroteRaw(displayFileName(output), decimal(Double(seconds))), region: region))
        }
        return 0
    } catch let failure as ToolFailure {
        let message = localized(failure.message, region: region)
        if let system = failure.system { emit(.systemFailure(message, system)) }
        else { stderr(message) }
        if failure.code == 64 { emit(.usage) }
        return failure.code
    } catch SignalFailure.transformUnavailable {
        emit(.spectrumUnavailable)
        return 70
    } catch {
        emit(.unexpectedFailure)
        return 70
    }
}
