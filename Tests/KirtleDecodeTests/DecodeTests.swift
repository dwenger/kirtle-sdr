// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.


import AVFAudio
import Darwin
import Foundation
import Testing
@testable import KirtleDecode
import KirtleDSP
import KirtleTestSignals

@Suite(.serialized)
struct KirtleDecodeTests {
    @Test func t19PCMConversion() {
        var limited = 0
        let samples = pcm16([-1.5, -1, -0.5, 0, 0.5, 1, 1.5], limited: &limited)
        #expect(samples == [-32767, -32767, -16384, 0, 16384, 32767, 32767])
        #expect(limited == 2)
    }

    @Test func t40ReportAndSpeed() {
        var report = DecodeReport(name: "station.wav", samples: 144_000_000, frames: 2_880_000,
                                  limited: 0, channel: -6, carrier: 12, saturated: 0,
                                  spectrum: .init(frequency: 300_000, level: -14.2, frames: 1757))
        let speed = recordingSpeed(seconds: 60, elapsed: .milliseconds(2400))
        #expect(speed == 25)
        #expect(formatReport(report, speed: speed, region: Locale(identifier: "de_DE")) == """
        Read       60.0 s (144,000,000 samples)
        Wrote      station.wav, 60.0 s, 0 samples limited
        Channel    -6.0 dBFS
        Carrier    +12 Hz from the chosen offset
        Overload   0.00% of samples
        Spectrum   strongest at +300,000 Hz, -14.2 dBFS (average of 1,757 frames)
        Speed      25.0x real time
        """)
        report.channel = -0.04
        for (carrier, expected) in [(-12.0, "-12"), (-0.2, "+0"), (0, "+0")] {
            report.carrier = Float(carrier)
            let text = formatReport(report, speed: speed, region: Locale(identifier: "en_US"))
            #expect(text.contains("Carrier    \(expected) Hz"))
            #expect(text.contains("Channel    0.0 dBFS"))
        }
    }

    private var progress: [String] { (1...10).map { "\($0 * 10)%" } }

    private func withFolder(_ body: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "PrivateDecode-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer {
            do { try FileManager.default.removeItem(at: folder) }
            catch { Issue.record("Could not remove test directory") }
        }
        try body(folder)
    }

    private func decode(_ input: URL, _ output: URL, offset: Int = 300_000, emphasis: Int = 75) -> [String] {
        ["decode", input.path, "--offset", String(offset), "--deemphasis", String(emphasis), "--output", output.path]
    }

    private func generate(_ output: URL, seconds: Int = 1, offset: Int = -250_000) -> [String] {
        ["generate", output.path, "--seconds", String(seconds), "--offset", String(offset)]
    }

    private struct Run {
        let code: Int32
        let out: [String]
        let err: [String]
    }

    private func run(_ args: [String], _ hooks: DecodeHooks = .init()) -> Run {
        var out: [String] = []
        var err: [String] = []
        let code = runDecode(args, hooks: hooks, stdout: { out.append($0) }, stderr: { err.append($0) })
        return Run(code: code, out: out, err: err)
    }

    private func tone(count: Int = 1_200_000, offset: Int = 300_000, frequency: Double = 1000,
                      modulation: Double = 0.9, deviation: Double = 0) -> [UInt8] {
        var signal = TestSignal(offset: offset)
        var bytes: [UInt8] = []
        bytes.reserveCapacity(2 * count)
        for n in 0..<count {
            let m = modulation * sin(2 * .pi * frequency * Double(n) / 2_400_000) + deviation / 75_000
            let sample = signal.fm(amplitude: 0.5, modulation: m)
            bytes.append(TestSignal.byte(sample.i))
            bytes.append(TestSignal.byte(sample.q))
        }
        return bytes
    }

    private func audio(_ url: URL) throws -> [Int16] {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: true)
        #expect(file.fileFormat.sampleRate == 48_000)
        #expect(file.fileFormat.channelCount == 1)
        #expect(file.fileFormat.streamDescription.pointee.mBitsPerChannel == 16)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                                    frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        #expect(Int64(buffer.frameLength) == file.length)
        let data = try #require(buffer.int16ChannelData)
        return Array(UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength)))
    }

    private func reference(_ bytes: [UInt8], offset: Int = 300_000, emphasis: Deemphasis = .microseconds75)
        throws -> (audio: [Float], measurements: FMMeasurements, frames: [SpectrumFrame], saturated: Int) {
        var converter = SampleConverter()
        var receiver = try FMReceiver(stationOffset: offset, deemphasis: emphasis)
        var spectrum = try SpectrumAnalyzer()
        let block = try converter.convert(bytes.span)
        return (receiver.process(block), receiver.measurements, spectrum.process(block), converter.saturatedCount)
    }

    private func quantize(_ samples: [Float]) -> [Int16] {
        samples.map { Int16((min(max($0, -1), 1) * 32767).rounded()) }
    }

    private func fit(_ samples: ArraySlice<Float>, frequency: Double) -> (level: Double, sinad: Double) {
        let count = Double(samples.count)
        let mean = samples.reduce(0.0) { $0 + Double($1) } / count
        let angles = samples.indices.map { 2 * Double.pi * frequency * Double($0) / 48_000 }
        let sine = zip(samples, angles).reduce(0.0) { $0 + (Double($1.0) - mean) * sin($1.1) } * 2 / count
        let cosine = zip(samples, angles).reduce(0.0) { $0 + (Double($1.0) - mean) * cos($1.1) } * 2 / count
        let residual = zip(samples, angles).reduce(0.0) {
            let error = Double($1.0) - mean - sine * sin($1.1) - cosine * cos($1.1)
            return $0 + error * error
        } / count
        let power = sine * sine + cosine * cosine
        return (sqrt(power), 10 * log10(power / 2 / residual))
    }

    @Test func t18WAVRoundTrip() throws {
        try withFolder { folder in
            let input = folder.appending(path: "input.cu8")
            let bytes = tone()
            try Data(bytes).write(to: input)
            let expected = try reference(bytes)
            var reports: [[String]] = []
            for region in ["en_US", "de_DE"] {
                let output = folder.appending(path: "out.wav")
                var hooks = DecodeHooks()
                hooks.region = { Locale(identifier: region) }
                let result = run(decode(input, output), hooks)
                #expect(result.code == 0)
                #expect(result.err == progress)
                let samples = try audio(output)
                let wanted = quantize(expected.audio)
                #expect(samples.count == wanted.count)
                let difference = zip(samples, wanted).map { abs(Int($0) - Int($1)) }.max()
                #expect((difference ?? Int.max) <= 1)
                let measured = fit(samples.map { Float($0) / 32767 }.dropFirst(2400), frequency: 1000)
                let wantedLevel = 0.9 / sqrt(1 + pow(2 * .pi * 1000 * 75e-6, 2))
                let levelError = abs(20 * log10(measured.level / wantedLevel))
                #expect(levelError <= 0.25)
                var sums = [Double](repeating: 0, count: 4096)
                for frame in expected.frames {
                    for bin in sums.indices { sums[bin] += pow(10, Double(frame.levels[bin]) / 10) }
                }
                let strongest = try #require(sums.indices.max { sums[$0] < sums[$1] })
                let peak = 10 * log10(sums[strongest] / Double(expected.frames.count))
                let channel = try #require(expected.measurements.channelPower)
                let carrier = try #require(expected.measurements.carrierOffset)
                let carrierText = String(format: "%+.0f", Double(carrier.rounded()) + 0.0)
                let frequency = Int(SpectrumFrame.frequency(ofBin: strongest).rounded())
                let signedFrequency = (frequency >= 0 ? "+" : "") + frequency.formatted(.number.locale(Locale(identifier: "en_US")))
                let lines = result.out.joined(separator: "\n").split(separator: "\n").map(String.init)
                #expect(Array(lines.dropLast()) == [
                    "Read       0.5 s (1,200,000 samples)",
                    "Wrote      out.wav, 0.5 s, 0 samples limited",
                    String(format: "Channel    %.1f dBFS", Double(channel)),
                    "Carrier    \(carrierText) Hz from the chosen offset",
                    String(format: "Overload   %.2f%% of samples", Double(expected.saturated) / 12_000),
                    "Spectrum   strongest at \(signedFrequency) Hz, \(String(format: "%.1f", peak)) dBFS (average of \(expected.frames.count) frames)"
                ])
                #expect(lines.last?.hasPrefix("Speed      ") == true)
                reports.append(Array(lines.dropLast()))
                try FileManager.default.removeItem(at: output)
                print("T18 max PCM difference \(difference ?? -1), level \(measured.level), error \(levelError) dB")
            }
            #expect(reports.first == reports.last)
        }
    }

    @Test func t20MeasurementBoundaries() throws {
        try withFolder { folder in
            let bytes = tone(count: 81_920)
            for length in [100, 660, 680, 163_838, 163_840] {
                let input = folder.appending(path: "input.cu8")
                let output = folder.appending(path: "\(length).wav")
                try Data(bytes.prefix(length)).write(to: input)
                let result = run(decode(input, output))
                #expect(result.code == 0)
                #expect(result.err.filter { progress.contains($0) } == progress)
                if length < 680 { #expect(result.err == progress) }
                let lines = result.out.joined(separator: "\n").split(separator: "\n")
                let channel = try #require(lines.first { $0.hasPrefix("Channel    ") })
                let carrier = try #require(lines.first { $0.hasPrefix("Carrier    ") })
                let spectrum = try #require(lines.first { $0.hasPrefix("Spectrum   ") })
                if length < 680 {
                    #expect(channel == "Channel    not measured")
                    #expect(carrier == "Carrier    not measured")
                } else {
                    #expect(channel.wholeMatch(of: /Channel    -?[0-9]+\.[0-9] dBFS/) != nil)
                    #expect(carrier.wholeMatch(of: /Carrier    [+-][0-9,]+ Hz from the chosen offset/) != nil)
                }
                if length < 163_840 {
                    #expect(spectrum == "Spectrum   not measured")
                } else {
                    #expect(spectrum.wholeMatch(of: /Spectrum   strongest at [+-][0-9,]+ Hz, -?[0-9]+\.[0-9] dBFS \(average of 1 frames\)/) != nil)
                }
                print("T20 \(length) bytes: \(channel), \(carrier), \(spectrum)")
            }
        }
    }

    @Test func t21SpectrumAverage() throws {
        for (b, expectedBin, expectedLevel) in [(-2.0, 200, -2.0), (-100, 100, -2.97), (0, 100, 0)] {
            var spectrum = SpectrumAverage()
            for a: Float in [0, b == 0 ? 0 : -20] {
                var levels = [Float](repeating: -100, count: 4096)
                levels[100] = a
                levels[200] = Float(b)
                spectrum.add(levels)
            }
            let peak = try #require(spectrum.peak)
            #expect(peak.frequency == SpectrumFrame.frequency(ofBin: expectedBin))
            #expect(abs(peak.level - expectedLevel) <= 0.01)
            print("T21 peak \(peak.level) dBFS")
        }
    }

    @Test func t22WarningThresholds() throws {
        try withFolder { folder in
            for (index, saturated, deviation, odd) in [
                (0, 99, 0.0, false), (1, 101, 0, false),
                (2, 0, 9950, false), (3, 0, 10050, false),
                (4, 0, -9950, false), (5, 0, -10050, false), (6, 0, 0, true),
            ] {
                let input = folder.appending(path: "input.cu8")
                var bytes = tone(count: 100_000, modulation: 0, deviation: deviation)
                for sample in 0..<saturated { bytes[2 * sample] = 255 }
                if odd { bytes.append(127) }
                try Data(bytes).write(to: input)
                var hooks = DecodeHooks()
                var report: DecodeReport?
                hooks.didDecode = { report = $0 }
                let result = run(decode(input, folder.appending(path: "\(index).wav")), hooks)
                #expect(result.code == 0)
                let measured = try #require(report)
                #expect(measured.saturated == saturated)
                if deviation != 0 {
                    print("T22 carrier \(try #require(measured.carrier)) Hz")
                }
                let warnings = result.err.filter { !progress.contains($0) }
                let expected: [String] = switch index {
                case 1: ["The recording is overloaded. Record it again with less gain."]
                case 3, 5: ["The offset may be wrong, or there may be no station there."]
                case 6: ["The last sample is incomplete and was left out."]
                default: []
                }
                #expect(warnings == expected)
            }
        }
        for carrier: Float in [-10_000, 10_000] {
            #expect(decodeWarnings(samples: 1000, saturated: 1, carrier: carrier, odd: false).isEmpty)
        }
    }

    @Test func t34Deemphasis() throws {
        try withFolder { folder in
            let input = folder.appending(path: "input.cu8")
            try Data(tone(offset: -250_000, frequency: 10_000, modulation: 0.3)).write(to: input)
            for emphasis in [50, 75] {
                let output = folder.appending(path: "\(emphasis).wav")
                #expect(run(decode(input, output, offset: -250_000, emphasis: emphasis)).code == 0)
                let samples = try audio(output)
                let measured = fit(samples.map { Float($0) / 32767 }.dropFirst(2400), frequency: 10_000)
                let attenuation = 20 * log10(measured.level / 0.3)
                let expected = -10 * log10(1 + pow(2 * .pi * 10_000 * Double(emphasis) * 1e-6, 2))
                #expect(abs(attenuation - expected) <= 0.25)
                print("T34 \(emphasis) µs: \(attenuation) dB, expected \(expected) dB")
            }
        }
    }

    @Test func t39LimitedCount() throws {
        try withFolder { folder in
            let input = folder.appending(path: "input.cu8")
            let bytes = tone(modulation: 1.2)
            try Data(bytes).write(to: input)
            let expected = try reference(bytes).audio.count { abs($0) > 1 }
            let result = run(decode(input, folder.appending(path: "out.wav")))
            #expect(result.code == 0)
            #expect(expected > 0)
            let count = expected.formatted(.number.locale(Locale(identifier: "en_US")))
            #expect(result.out.joined().contains("\(count) samples limited"))
            print("T39 \(expected) samples limited")
        }
    }

    @Test func t23InputChanges() throws {
        try withFolder { folder in
            let bytes = tone(count: 5000)
            let expected = quantize(try reference(bytes).audio)
            for change in ["grow", "shrink", "replace"] {
                let input = folder.appending(path: "\(change).cu8")
                let output = folder.appending(path: "\(change).wav")
                try Data(bytes).write(to: input)
                var hooks = DecodeHooks()
                var changed = false
                hooks.readInput = { descriptor, buffer in
                    let result = POSIXResult(Darwin.read(descriptor, buffer.baseAddress, buffer.count))
                    if !changed {
                        changed = true
                        switch change {
                        case "grow":
                            let handle = try FileHandle(forWritingTo: input)
                            try handle.seekToEnd()
                            try handle.write(contentsOf: Data(repeating: 0, count: 100))
                            try handle.close()
                        case "shrink": try Data().write(to: input)
                        default: try Data(repeating: 127, count: bytes.count).write(to: input, options: .atomic)
                        }
                    }
                    return result
                }
                let result = run(decode(input, output), hooks)
                if change == "shrink" {
                    #expect(result.code == 74)
                    #expect(result.err.last == "The input file got shorter. Try again with a complete file.")
                    #expect(!FileManager.default.fileExists(atPath: output.path))
                } else {
                    #expect(result.code == 0)
                    #expect(try audio(output) == expected)
                }
            }
        }
    }

    @Test func t24PublishRace() throws {
        try withFolder { folder in
            let input = folder.appending(path: "input.cu8")
            let output = folder.appending(path: "out.wav")
            let other = Data([42])
            try Data(tone(count: 5000)).write(to: input)
            var hooks = DecodeHooks()
            var temporary: URL?
            hooks.beforePublish = { file in
                temporary = file.deletingLastPathComponent()
                try other.write(to: output)
            }
            let result = run(decode(input, output), hooks)
            #expect(result.code == 73)
            #expect(result.err.last?.contains("already exists") == true)
            #expect(try Data(contentsOf: output) == other)
            let directory = try #require(temporary)
            #expect(!FileManager.default.fileExists(atPath: directory.path))
        }
    }

    @Test(arguments: [true, false])
    func outputFolderChangesBeforePublish(removeFolder: Bool) throws {
        try withFolder { folder in
            let input = folder.appending(path: "input.cu8")
            let destination = folder.appending(path: "destination")
            let output = destination.appending(path: "out.wav")
            let manager = FileManager.default
            try manager.createDirectory(at: destination, withIntermediateDirectories: false)
            defer { if !removeFolder { _ = chmod(destination.path, 0o700) } }
            try Data(tone(count: 5000)).write(to: input)
            var hooks = DecodeHooks()
            var temporary: URL?
            hooks.beforePublish = { file in
                temporary = file.deletingLastPathComponent()
                if removeFolder {
                    try manager.removeItem(at: destination)
                } else {
                    try #require(chmod(destination.path, 0o500) == 0)
                }
            }
            let result = run(decode(input, output), hooks)
            let error = String(cString: strerror(removeFolder ? ENOENT : EACCES))
            #expect(result.code == 73)
            #expect(result.err.last == "The output folder is missing or cannot be written. Choose another location. (\(error))")
            #expect(!manager.fileExists(atPath: output.path))
            let directory = try #require(temporary)
            #expect(!manager.fileExists(atPath: directory.path))
        }
    }

    @Test func t25CleanupFailure() throws {
        try withFolder { folder in
            let input = folder.appending(path: "input.cu8")
            try Data(tone(count: 5000)).write(to: input)
            for failure in [false, true] {
                let output = folder.appending(path: "\(failure).wav")
                var hooks = DecodeHooks()
                var leftover: URL?
                hooks.removeTemporary = { directory in
                    leftover = directory
                    throw POSIXError(.EIO)
                }
                if failure { hooks.publish = { _, _ in EIO } }
                let result = run(decode(input, output), hooks)
                let directory = try #require(leftover)
                #expect(FileManager.default.fileExists(atPath: directory.path))
                try FileManager.default.removeItem(at: directory)
                #expect(result.code == (failure ? 74 : 0))
                #expect(result.err.last == "A temporary folder could not be removed.")
                #expect(FileManager.default.fileExists(atPath: output.path) == !failure)
            }
        }
    }

    @Test func t26FailuresAndLimits() throws {
        try withFolder { folder in
            let input = folder.appending(path: "input.cu8")
            let output = folder.appending(path: "out.wav")
            let raw = folder.appending(path: "out.cu8")
            try checkInputSize(207_359_999_999)
            try checkInputSize(207_360_000_000)
            let tooLong = #expect(throws: ToolFailure.self) {
                try checkInputSize(207_360_000_001)
            }
            #expect(tooLong?.code == 65)
            #expect(tooLong.map { String(localized: $0.message) } == "The input exceeds 12 hours. Choose a shorter recording.")
            for seconds in [1, 600] {
                for offset in [-1_100_000, 1_100_000] {
                    _ = try readArguments(generate(raw, seconds: seconds, offset: offset))
                    _ = try readArguments(decode(input, output, offset: offset))
                }
            }
            _ = try readArguments(["decode", "--input.cu8", "--offset", "0",
                                   "--deemphasis", "75", "--output", "--output.wav"])
            let base = decode(input, output)
            let gen = generate(raw)
            let missingOffset = "Missing --offset. Supply it with a value."
            let invalid: [([String], String)] = [
                ([], "Missing command. Choose decode or generate."),
                (["wrong"], "Unknown command. Choose decode or generate."),
                (["decode"], "Missing input file. Supply it after decode."),
                (["generate"], "Missing output file. Supply it after generate."),
                (Array(base.dropLast(2)), "Missing --output. Supply it with a value."),
                (base + ["--offset", "0"], "Repeated --offset. Supply it once."),
                (Array(base.dropLast()), "Missing value for --output. Supply a value after it."),
                (base + ["--unknown/secret", "1"], "Unknown option. Use the options below."),
                (decode(input, raw), "The output argument must end in .wav."),
                (decode(input, output, emphasis: 60), "The de-emphasis argument must be 50 or 75."),
                (decode(input, output, offset: 1_100_001), "The offset argument must be a whole number from -1,100,000 to +1,100,000 Hz."),
                (base.map { $0 == "300000" ? "1.5" : $0 }, "The offset argument must be a whole number from -1,100,000 to +1,100,000 Hz."),
                (Array(gen.dropLast(2)), missingOffset),
                (gen + ["--seconds", "2"], "Repeated --seconds. Supply it once."),
                (Array(gen.dropLast()), "Missing value for --offset. Supply a value after it."),
                (Array(gen.dropLast()) + [""], "Missing value for --offset. Supply a value after it."),
                (["generate", raw.path, "--seconds", "--offset", "0"], "Missing value for --seconds. Supply a value after it."),
                (gen + ["--output", output.path], "--output does not apply to this command. Use the options below."),
                (gen + ["--unknown\0", "1"], "An argument contains a null character. Remove it and try again."),
                (gen + ["--unknown", "1"], "Unknown option. Use the options below."),
                (generate(output), "The output argument must end in .cu8."),
                (generate(raw, seconds: 0), "The seconds argument must be a whole number from 1 to 600."),
                (generate(raw, seconds: 601), "The seconds argument must be a whole number from 1 to 600."),
            ]
            for (args, message) in invalid {
                let result = run(args)
                #expect(result.code == 64)
                #expect(result.err.count == 2)
                #expect(result.err.first == message)
                #expect(result.err.last?.contains("Usage") == true)
                #expect(result.out.isEmpty)
            }
            let other = Data([42])
            try other.write(to: output)
            try other.write(to: raw)
            #expect(run(decode(input, output, emphasis: 60)).code == 64)
            let invalidGeneration = run(generate(raw, seconds: 0))
            #expect(invalidGeneration.code == 64)
            #expect(invalidGeneration.err.first == "The seconds argument must be a whole number from 1 to 600.")
            let occupiedGeneration = run(gen)
            #expect(occupiedGeneration.code == 73)
            #expect(occupiedGeneration.err == ["out.cu8 already exists. Choose another output name."])
            let missing = run(base)
            #expect(missing.code == 66)
            #expect(missing.err.first?.hasPrefix("Could not open the input for reading.") == true)
            let directoryInput = run(decode(folder, output))
            #expect(directoryInput.code == 66)
            #expect(directoryInput.err.first?.contains("is not a regular file") == true)
            let pipe = folder.appending(path: "pipe")
            #expect(mkfifo(pipe.path, 0o600) == 0)
            let pipeInput = run(decode(pipe, output))
            #expect(pipeInput.code == 66)
            #expect(pipeInput.err.first?.contains("is not a regular file") == true)
            try Data(count: 100).write(to: input)
            #expect(chmod(input.path, 0) == 0)
            let unreadable = run(base)
            #expect(unreadable.code == 66)
            #expect(unreadable.err.first?.hasPrefix("Could not open the input for reading.") == true)
            #expect(chmod(input.path, 0o600) == 0)
            for data in [Data(), Data(repeating: 127, count: 99), Data("RIFF".utf8) + Data(count: 96),
                         Data("RF64".utf8) + Data(count: 96)] {
                try data.write(to: input)
                let result = run(base)
                #expect(result.code == 65)
                let expected = data.starts(with: "R".utf8)
                    ? "This looks like a WAV file. The tool needs raw 8-bit samples."
                    : "The input is shorter than 100 bytes. Choose a longer recording."
                #expect(result.err == [expected])
            }
            try Data(tone(count: 500)).write(to: input)
            for args in [base, gen, decode(input, folder.appending(path: "missing/out.wav")),
                         generate(folder.appending(path: "missing/out.cu8"))] {
                let result = run(args)
                #expect(result.code == 73)
                #expect(result.out.isEmpty)
                #expect(result.err.count == 1)
            }
            #expect(try Data(contentsOf: output) == other)
            #expect(try Data(contentsOf: raw) == other)
            var hooks = DecodeHooks()
            hooks.makeSpectrum = { () throws(SignalFailure) -> SpectrumAnalyzer in throw .transformUnavailable }
            let failed = folder.appending(path: "failed.wav")
            let temporary = folder.appending(path: "temporary")
            hooks.makeTemporary = { _ in
                try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: false)
                return temporary
            }
            let unavailable = run(decode(input, failed), hooks)
            #expect(!FileManager.default.fileExists(atPath: temporary.path))
            hooks.writeRaw = { _, _ in POSIXResult(count: -1, error: EIO) }
            let failedGeneration = folder.appending(path: "failed-generation.cu8")
            #expect(run(generate(failedGeneration), hooks).code == 74)
            #expect(!FileManager.default.fileExists(atPath: temporary.path))
            #expect(!FileManager.default.fileExists(atPath: failedGeneration.path))
            #expect(unavailable.code == 70)
            #expect(unavailable.err == ["The spectrum analyzer could not start. Try running the tool again."])
            #expect(!FileManager.default.fileExists(atPath: failed.path))
            let locked = folder.appending(path: "locked")
            try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: false)
            #expect(chmod(locked.path, 0o500) == 0)
            for args in [decode(input, locked.appending(path: "out.wav")), generate(locked.appending(path: "out.cu8"))] {
                let result = run(args)
                #expect(result.code == 73)
                #expect(result.err.first?.hasPrefix("The output folder is missing or cannot be written.") == true)
            }
            #expect(chmod(locked.path, 0o700) == 0)
            let failedRaw = folder.appending(path: "failed.cu8")
            var noTemporary = DecodeHooks()
            noTemporary.makeTemporary = { _ in throw POSIXError(.EACCES) }
            for args in [decode(input, failed), generate(failedRaw)] {
                let result = run(args, noTemporary)
                #expect(result.code == 73)
                #expect(result.err == ["Could not create a temporary folder. Choose another output location. (NSPOSIXErrorDomain 13)"])
            }
            #expect(!FileManager.default.fileExists(atPath: failed.path))
            #expect(!FileManager.default.fileExists(atPath: failedRaw.path))
        }
    }

    @Test func t27PrivateMessages() throws {
        try withFolder { folder in
            let input = folder.appending(path: "input.cu8")
            let output = folder.appending(path: "line\nbreak.wav")
            let raw = folder.appending(path: "line\nbreak.cu8")
            try Data(tone(count: 5000)).write(to: input)
            let results = [run(decode(input, output)), run(generate(raw)), run(decode(input, output)),
                           run(["--unknown", folder.path]), run(decode(folder.appending(path: "missing"), output))]
            #expect(results.map(\.code) == [0, 0, 73, 64, 66])
            for result in results {
                #expect(!result.out.joined().contains(folder.lastPathComponent))
                #expect(!result.err.joined().contains(folder.lastPathComponent))
                #expect(result.err.allSatisfy { !$0.contains("\nbreak") })
            }
            #expect(results[0].out.joined().contains("Wrote      line?break.wav"))
            #expect(results[1].out.joined().contains("Wrote      line?break.cu8"))
            #expect(results[2].err.last?.contains("line?break.wav") == true)
            let namedDirectory = folder.appending(path: "PrivateOutputFolder.wav")
            try FileManager.default.createDirectory(at: namedDirectory, withIntermediateDirectories: false)
            let directoryInput = run(decode(folder, output))
            let directoryOutput = run(decode(input, namedDirectory))
            #expect(directoryInput.code == 66)
            #expect(directoryOutput.code == 73)
            #expect(!directoryInput.err.joined().contains(folder.lastPathComponent))
            #expect(!directoryOutput.err.joined().contains(namedDirectory.lastPathComponent))
        }
    }

    @Test func t38ReadWriteAndPublishFailures() throws {
        try withFolder { folder in
            let input = folder.appending(path: "input.cu8")
            try Data(tone(count: 5000)).write(to: input)
            let normal = folder.appending(path: "normal.wav")
            #expect(run(decode(input, normal)).code == 0)
            for (name, code) in [("interrupted", 0), ("read", 74), ("wav", 74), ("unsupported", 73), ("publish", 74)] {
                let output = folder.appending(path: "\(name).wav")
                var hooks = DecodeHooks()
                var interrupted = false
                switch name {
                case "interrupted":
                    hooks.readInput = { fd, buffer in
                        if !interrupted {
                            interrupted = true
                            return POSIXResult(count: -1, error: EINTR)
                        }
                        return POSIXResult(Darwin.read(fd, buffer.baseAddress, buffer.count))
                    }
                case "read":
                    var first = true
                    hooks.readInput = { fd, buffer in
                        guard first else { return POSIXResult(count: -1, error: EIO) }
                        first = false
                        return POSIXResult(Darwin.read(fd, buffer.baseAddress, buffer.count))
                    }
                case "wav": hooks.writeWAV = { _, _ in throw POSIXError(.EIO) }
                case "unsupported": hooks.publish = { _, _ in ENOTSUP }
                default: hooks.publish = { _, _ in EIO }
                }
                var removed = false
                hooks.removeTemporary = { directory in
                    try FileManager.default.removeItem(at: directory)
                    removed = true
                }
                let result = run(decode(input, output), hooks)
                #expect(result.code == Int32(code))
                #expect(removed)
                if code == 0 {
                    #expect(interrupted)
                    #expect(try audio(output) == audio(normal))
                } else {
                    let ioError = String(cString: strerror(EIO))
                    let unsupported = String(cString: strerror(ENOTSUP))
                    let messages = [
                        "read": "Could not read the input file. Check the file and try again. (\(ioError))",
                        "wav": "Could not write the WAV file. Check the disk and try again. (NSPOSIXErrorDomain \(EIO))",
                        "publish": "Could not save the output. Check the disk and try again. (\(ioError))",
                        "unsupported": "This disk does not support saving without replacing an existing file. Save to another disk. (\(unsupported))",
                    ]
                    #expect(result.err.last == messages[name])
                    #expect(!FileManager.default.fileExists(atPath: output.path))
                }
            }
        }
    }

    @Test func t29SplitReads() throws {
        try withFolder { folder in
            let bytes = tone(count: 500_000) + [127]
            let input = folder.appending(path: "input.cu8")
            try Data(bytes).write(to: input)
            var readings: [[Int16]] = []
            var results: [Run] = []
            var measurements: [DecodeReport] = []
            var spectra: [[SpectrumFrame]] = []
            var requests: [Int] = []
            for split in [false, true] {
                let output = folder.appending(path: "\(split).wav")
                var hooks = DecodeHooks()
                var calls = 0
                var rng = SignalRandom(seed: 29)
                var pendingFrames = 0
                var converted: [UInt8] = []
                hooks.readInput = { fd, buffer in
                    #expect(pendingFrames == 0)
                    requests.append(buffer.count)
                    let limit = split ? (calls < 3 ? [1, 3, 99][calls] : Int(rng.next() % 5000) * 2 + 1) : buffer.count
                    calls += 1
                    return POSIXResult(Darwin.read(fd, buffer.baseAddress, min(limit, buffer.count)))
                }
                var spectrum: [SpectrumFrame] = []
                hooks.didDecode = { measurements.append($0) }
                hooks.didMeasureSpectrum = { spectrum.append($0) }
                hooks.didConvert = { block in
                    #expect(block.count.isMultiple(of: 2))
                    pendingFrames = (converted.count + block.count) / 100 - converted.count / 100
                    converted.append(contentsOf: block)
                }
                hooks.writeWAV = { file, buffer in
                    #expect(Int(buffer.frameLength) == pendingFrames)
                    try file.write(from: buffer)
                    pendingFrames -= Int(buffer.frameLength)
                }
                results.append(run(decode(input, output), hooks))
                #expect(results.last?.code == 0)
                #expect(converted == Array(bytes.dropLast()))
                spectra.append(spectrum)
                readings.append(try audio(output))
            }
            #expect(results[0].err == progress + ["The last sample is incomplete and was left out."])
            #expect(results[0].err == results[1].err)
            let reports = results.map { $0.out.joined(separator: "\n").split(separator: "\n").dropLast() }
            #expect(reports[0].dropFirst(2) == reports[1].dropFirst(2))
            #expect(readings[0].count == readings[1].count)
            let difference = zip(readings[0], readings[1]).map { abs(Int($0) - Int($1)) }.max()
            #expect((difference ?? Int.max) <= 1)
            try #require(measurements.count == 2)
            let a = measurements[0]
            let b = measurements[1]
            #expect(a.samples == b.samples)
            #expect(a.frames == b.frames)
            #expect(a.saturated == b.saturated)
            #expect(a.limited == b.limited)
            let channelError = abs((try #require(a.channel)) - (try #require(b.channel)))
            let carrierError = abs((try #require(a.carrier)) - (try #require(b.carrier)))
            let firstPeak = try #require(a.spectrum)
            let secondPeak = try #require(b.spectrum)
            let spectrumError = abs(firstPeak.level - secondPeak.level)
            #expect(channelError <= 0.001)
            #expect(carrierError <= 0.1)
            #expect(firstPeak.frames == secondPeak.frames)
            #expect(firstPeak.frequency == secondPeak.frequency)
            #expect(spectrumError <= 0.01)
            #expect(spectra[0].count == spectra[1].count)
            var binError: Float = 0
            for (first, second) in zip(spectra[0], spectra[1]) {
                #expect(first.firstSample == second.firstSample)
                #expect(first.levels.count == second.levels.count)
                for (lhs, rhs) in zip(first.levels, second.levels) where max(lhs, rhs) > -100 {
                    binError = max(binError, abs(lhs - rhs))
                }
            }
            #expect(binError <= 0.01)
            let maxRead = try #require(requests.max())
            #expect(maxRead <= 480_000)
            print("T29 max read \(maxRead) bytes, max PCM difference \(difference ?? -1), channel \(channelError) dB, carrier \(carrierError) Hz, spectrum \(binError) dB")
            for header in ["RIFF", "RF64"] {
                try (Data(header.utf8) + Data(count: 196)).write(to: input)
                let output = folder.appending(path: "\(header).wav")
                var hooks = DecodeHooks()
                var calls = 0
                hooks.readInput = { fd, buffer in
                    let count = min(buffer.count, calls == 0 ? 1 : calls == 1 ? 3 : buffer.count)
                    calls += 1
                    return POSIXResult(Darwin.read(fd, buffer.baseAddress, count))
                }
                #expect(run(decode(input, output), hooks).code == 65)
                #expect(!FileManager.default.fileExists(atPath: output.path))
            }
        }
    }

    @Test func t30WAVChecks() throws {
        try withFolder { folder in
            let input = folder.appending(path: "input.cu8")
            try Data(tone(count: 600_000)).write(to: input)
            for mode in ["cut", "format", "channels", "rate", "length", "error", "early", "normal"] {
                let output = folder.appending(path: "\(mode).wav")
                var hooks = DecodeHooks()
                var temp: URL?
                hooks.beforeCheck = { file in
                    temp = file.deletingLastPathComponent()
                    if mode == "cut" {
                        let handle = try FileHandle(forWritingTo: file)
                        try handle.truncate(atOffset: 100)
                        try handle.close()
                    }
                }
                var frames = 0
                var calls = 0
                hooks.wavFacts = { file in
                    var facts = WAVFacts(file)
                    if mode == "format" { facts.bits = 32 }
                    if mode == "channels" { facts.channels = 2 }
                    if mode == "rate" { facts.sampleRate = 44_100 }
                    if mode == "length" { facts.frames -= 1 }
                    return facts
                }
                hooks.readWAV = { file, buffer in
                    calls += 1
                    if calls == 2, mode == "error" { throw POSIXError(.EIO) }
                    if calls == 2, mode == "early" { return }
                    try file.read(into: buffer)
                    frames += Int(buffer.frameLength)
                }
                hooks.beforePublish = { _ in #expect(frames == 12_000) }
                let result = run(decode(input, output), hooks)
                #expect(result.code == (mode == "normal" ? 0 : 74))
                let failures = [
                    "cut": "The WAV file failed the length check. Try saving it again.",
                    "format": "The WAV file failed the format check. Try saving it again.",
                    "channels": "The WAV file failed the format check. Try saving it again.",
                    "rate": "The WAV file failed the format check. Try saving it again.",
                    "length": "The WAV file failed the length check. Try saving it again.",
                    "early": "The WAV file failed the audio read check. Try saving it again.",
                    "error": "The WAV file failed the audio read check. Try saving it again. (NSPOSIXErrorDomain \(EIO))",
                ]
                if let message = failures[mode] { #expect(result.err.last == message) }
                let directory = try #require(temp)
                #expect(!FileManager.default.fileExists(atPath: directory.path))
                #expect(FileManager.default.fileExists(atPath: output.path) == (mode == "normal"))
            }
        }
    }

    @Test func publishedModesFollowUmask() throws {
        try withFolder { folder in
            let probe = folder.appending(path: "mode-probe")
            let fd = open(probe.path, O_WRONLY | O_CREAT | O_EXCL, mode_t(0o666))
            try #require(fd >= 0)
            try #require(Darwin.close(fd) == 0)
            func mode(_ file: URL) throws -> mode_t {
                var info = stat()
                try #require(stat(file.path, &info) == 0)
                return info.st_mode & 0o777
            }
            let raw = folder.appending(path: "mode.cu8")
            let wav = folder.appending(path: "mode.wav")
            try #require(run(generate(raw)).code == 0)
            try #require(run(decode(raw, wav, offset: -250_000)).code == 0)
            let expected = try mode(probe)
            #expect(try mode(raw) == expected)
            #expect(try mode(wav) == expected)
        }
    }

    @Test func t31GeneratedSignal() throws {
        try withFolder { folder in
            let output = folder.appending(path: "signal.cu8")
            let result = run(generate(output, seconds: 3))
            #expect(result.code == 0)
            #expect(result.err == progress)
            #expect(result.out == ["Wrote      signal.cu8, 3.0 s"])
            let bytes = try Array(Data(contentsOf: output))
            try #require(bytes.count == 14_400_000)
            var phase = 0.0
            var matches = 0
            var maximum = 0
            for n in 0..<7_200_000 {
                let t = Double(n) / 2_400_000
                let angle = 2 * Double.pi * t
                let f = n / 2_400_000 == 1 ? 1200.0 : 800
                let m = 0.45 * sin(f * angle) + 0.09 * sin(19_000 * angle) + 0.03 * sin(57_000 * angle)
                phase += 2 * .pi * m / 32
                let phi = phase - 2 * .pi * 250_000 * t
                let i = Int((63.75 * cos(phi) + 127.5).rounded())
                let q = Int((63.75 * sin(phi) + 127.5).rounded())
                let di = abs(i - Int(bytes[2 * n]))
                let dq = abs(q - Int(bytes[2 * n + 1]))
                maximum = max(maximum, di, dq)
                matches += (di == 0 ? 1 : 0) + (dq == 0 ? 1 : 0)
            }
            #expect(maximum <= 1)
            #expect(Double(matches) / Double(bytes.count) >= 0.999)
            print("T31 \(bytes.count) bytes, \(maximum) max difference, \(matches) exact")
            let samples = try reference(bytes, offset: -250_000, emphasis: .off).audio
            for (second, frequency) in [800.0, 1200, 800].enumerated() {
                let start = second * 48_000
                let measured = fit(samples[(start + 2400)..<(start + 45_600)], frequency: frequency)
                #expect(abs(20 * log10(measured.level / 0.45)) <= 0.1)
                #expect(measured.sinad >= 60)
                print("T31 \(frequency) Hz, level \(measured.level), SINAD \(measured.sinad) dB")
            }
        }
    }

    @Test func t32RawWrites() throws {
        try withFolder { folder in
            let baseline = folder.appending(path: "baseline.cu8")
            #expect(run(generate(baseline)).code == 0)
            let expected = try Data(contentsOf: baseline)
            var maxBlock = 0
            var maxWrite = 0
            for mode in ["partial", "interrupt", "write", "sync", "close", "cut", "race"] {
                let output = folder.appending(path: "\(mode).cu8")
                var hooks = DecodeHooks()
                var pending = 0
                var writes: [Int] = []
                var blocks: [Int] = []
                var temp: URL?
                hooks.makeRawBlock = { signal, indices in
                    #expect(pending == 0)
                    let bytes = makeRawSamples(&signal, indices)
                    pending = bytes.count
                    blocks.append(bytes.count)
                    return bytes
                }
                hooks.writeRaw = { fd, buffer in
                    #expect(buffer.count == pending)
                    writes.append(buffer.count)
                    if mode == "interrupt", writes.count == 1 { return POSIXResult(count: -1, error: EINTR) }
                    if mode == "write" { return POSIXResult(count: -1, error: EIO) }
                    let limit = mode == "partial" ? max(1, buffer.count / 2) : buffer.count
                    let result = POSIXResult(Darwin.write(fd, buffer.baseAddress, limit))
                    if result.count > 0 { pending -= result.count }
                    return result
                }
                if mode == "sync" { hooks.syncRaw = { _ in EIO } }
                if mode == "close" { hooks.closeRaw = { fd in _ = Darwin.close(fd); return EIO } }
                hooks.beforeCheck = { file in
                    if mode == "cut" {
                        let handle = try FileHandle(forWritingTo: file)
                        try handle.truncate(atOffset: 100)
                        try handle.close()
                    }
                }
                hooks.beforePublish = { _ in
                    if mode == "race" { try Data([42]).write(to: output) }
                }
                hooks.removeTemporary = { directory in
                    temp = directory
                    try FileManager.default.removeItem(at: directory)
                }
                let result = run(generate(output), hooks)
                switch mode {
                case "partial", "interrupt":
                    #expect(result.code == 0)
                    #expect(try Data(contentsOf: output) == expected)
                    #expect(pending == 0)
                case "race":
                    #expect(result.code == 73)
                    #expect(try Data(contentsOf: output) == Data([42]))
                default:
                    #expect(result.code == 74)
                    #expect(!FileManager.default.fileExists(atPath: output.path))
                }
                let ioError = String(cString: strerror(EIO))
                let exists = String(cString: strerror(EEXIST))
                let failures = [
                    "write": "Could not write the raw file. Check the disk and try again. (\(ioError))",
                    "sync": "Could not sync the raw file. Check the disk and try again. (\(ioError))",
                    "close": "Could not close the raw file. Check the disk and try again. (\(ioError))",
                    "race": "The output name already exists. Choose another output name. (\(exists))",
                ]
                if let message = failures[mode] { #expect(result.err.last == message) }
                if mode == "write" { #expect(blocks.count == 1) }
                maxBlock = max(maxBlock, try #require(blocks.max()))
                maxWrite = max(maxWrite, try #require(writes.max()))
                if mode == "cut" { #expect(result.err.last == "The raw file failed the size check. Try saving it again.") }
                let directory = try #require(temp)
                #expect(!FileManager.default.fileExists(atPath: directory.path))
            }
            #expect(maxBlock <= 480_000)
            #expect(maxWrite <= 480_000)
            print("T32 largest block \(maxBlock) bytes, largest write \(maxWrite) bytes")
        }
    }
}
