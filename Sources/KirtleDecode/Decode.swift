// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.


import AVFAudio
import Darwin
import Foundation
import KirtleDSP

private func readInput(_ descriptor: Int32, into bytes: inout [UInt8], start: Int, count: Int,
                       hooks: DecodeHooks) throws -> Int {
    while true {
        let result: POSIXResult
        do {
            result = try bytes.withUnsafeMutableBytes { storage in
                try hooks.readInput(descriptor, UnsafeMutableRawBufferPointer(rebasing: storage[start..<(start + count)]))
            }
        } catch {
            throw ToolFailure(74, .inputReadFailed, error: error)
        }
        if result.count > 0 { return result.count }
        if result.count == 0 { throw ToolFailure(74, .inputShrank) }
        if result.error != EINTR { throw ToolFailure(74, .inputReadFailed, errno: result.error) }
    }
}

func decodeFile(input: String, output outputPath: String, offset: Int, emphasis: Deemphasis, hooks: DecodeHooks,
                emit: (LocalizedStringResource) -> Void, cleanupFailed: () -> Void) throws -> (DecodeReport, Double) {
    let (start, descriptor) = try input.withCString { path in
        let start = ContinuousClock.now
        let descriptor = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else {
            let error = errno
            throw ToolFailure(66, .inputOpenFailed, errno: error)
        }
        return (start, descriptor)
    }
    defer { _ = Darwin.close(descriptor) }
    var info = stat()
    try systemCheck(fstat(descriptor, &info), 66, .inputOpenFailed)
    guard info.st_mode & S_IFMT == S_IFREG else { throw ToolFailure(66, .inputType) }
    try checkInputSize(info.st_size)
    let total = Int(info.st_size)
    var bytes = [UInt8](repeating: 0, count: 480_001)
    var headerCount = 0
    while headerCount < 4 {
        headerCount += try readInput(descriptor, into: &bytes, start: headerCount, count: 4 - headerCount, hooks: hooks)
    }
    if bytes.prefix(4).elementsEqual("RIFF".utf8) || bytes.prefix(4).elementsEqual("RF64".utf8) {
        throw ToolFailure(65, .wavInput)
    }
    let output = try resolveOutput(outputPath)
    let (report, end) = try withPublishedFile(output: output, extension: "wav", hooks: hooks, cleanupFailed: cleanupFailed) { file in
        try writeDecodedWAV(file, descriptor: descriptor, total: total, bytes: &bytes, output: output,
                            offset: offset, emphasis: emphasis, hooks: hooks, emit: emit)
    } check: { file in
        try checkWAV(file, expected: Int64(total / 100), hooks: hooks)
    }
    for warning in decodeWarnings(samples: report.samples, saturated: report.saturated,
                                  carrier: report.carrier, odd: !total.isMultiple(of: 2)) {
        emit(warning)
    }
    return (report, recordingSpeed(seconds: report.seconds, elapsed: start.duration(to: end)))
}

private func writeDecodedWAV(
    _ file: URL, descriptor: Int32, total: Int, bytes: inout [UInt8], output: URL, offset: Int,
    emphasis: Deemphasis, hooks: DecodeHooks, emit: (LocalizedStringResource) -> Void
) throws -> DecodeReport {
    var receiver = try FMReceiver(stationOffset: offset, deemphasis: emphasis)
    var spectrum = try hooks.makeSpectrum()
    var average = SpectrumAverage()
    var converter = SampleConverter()
    var progress = Progress()
    var consumed = 4
    var blockCount = 4
    var frames = 0
    var limited = 0
    let wav: AVAudioFile
    do {
        wav = try AVAudioFile(forWriting: file, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsNonInterleaved: false
        ], commonFormat: .pcmFormatInt16, interleaved: true)
    } catch {
        throw ToolFailure(74, .wavWriteFailed, error: error)
    }
    defer { wav.close() }
    guard let buffer = AVAudioPCMBuffer(pcmFormat: wav.processingFormat, frameCapacity: 4800),
          let channel = buffer.int16ChannelData else { throw ToolFailure(74, .wavWriteFailed) }
    while true {
        let carry = blockCount % 2
        let complete = blockCount - carry
        if complete > 0 {
            let block = Array(bytes.prefix(complete))
            hooks.didConvert(block)
            let iq = try converter.convert(block.span)
            let audio = pcm16(receiver.process(iq), limited: &limited)
            if !audio.isEmpty {
                buffer.frameLength = AVAudioFrameCount(audio.count)
                for (index, sample) in audio.enumerated() { channel[0][index] = sample }
                do { try hooks.writeWAV(wav, buffer) }
                catch { throw ToolFailure(74, .wavWriteFailed, error: error) }
                frames += audio.count
            }
            for frame in spectrum.process(iq) {
                hooks.didMeasureSpectrum(frame)
                average.add(frame.levels)
            }
        }
        progress.update(done: consumed, total: total, emit: emit)
        if consumed == total { break }
        if carry > 0 { bytes[0] = bytes[complete] }
        let count = try readInput(descriptor, into: &bytes, start: carry, count: min(480_000, total - consumed), hooks: hooks)
        consumed += count
        blockCount = carry + count
    }
    return DecodeReport(name: displayFileName(output), samples: converter.sampleCount, frames: frames,
                        limited: limited, channel: receiver.measurements.channelPower,
                        carrier: receiver.measurements.carrierOffset, saturated: converter.saturatedCount,
                        spectrum: average.peak)
}

struct WAVFacts {
    var sampleRate: Double
    var channels: AVAudioChannelCount
    let format: AudioFormatID
    let flags: AudioFormatFlags
    var bits: UInt32
    var frames: AVAudioFramePosition

    init(_ file: AVAudioFile) {
        let description = file.fileFormat.streamDescription.pointee
        sampleRate = description.mSampleRate
        channels = description.mChannelsPerFrame
        format = description.mFormatID
        flags = description.mFormatFlags
        bits = description.mBitsPerChannel
        frames = file.length
    }
}

private func checkWAV(_ url: URL, expected: AVAudioFramePosition, hooks: DecodeHooks) throws {
    let file: AVAudioFile
    do { file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: true) }
    catch { throw ToolFailure(74, .wavOpenCheck, error: error) }
    let facts = hooks.wavFacts(file)
    guard facts.sampleRate == 48_000, facts.channels == 1, facts.bits == 16,
          facts.format == kAudioFormatLinearPCM, facts.flags & kAudioFormatFlagIsSignedInteger != 0,
          facts.flags & kAudioFormatFlagIsBigEndian == 0 else { throw ToolFailure(74, .wavFormatCheck) }
    guard facts.frames == expected else { throw ToolFailure(74, .wavLengthCheck) }
    guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4096)
    else { throw ToolFailure(74, .wavReadCheck) }
    var remaining = expected
    while remaining > 0 {
        buffer.frameLength = 0
        do { try hooks.readWAV(file, buffer) }
        catch { throw ToolFailure(74, .wavReadCheck, error: error) }
        let received = AVAudioFramePosition(buffer.frameLength)
        guard received > 0, received <= remaining else { throw ToolFailure(74, .wavReadCheck) }
        remaining -= received
    }
}
