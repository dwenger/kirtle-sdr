// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.


import Darwin
import Foundation
import KirtleTestSignals

func generateFile(output: URL, seconds: Int, offset: Int, hooks: DecodeHooks,
                  emit: (LocalizedStringResource) -> Void, cleanupFailed: () -> Void) throws {
    let samples = seconds * 2_400_000
    let total = samples * 2
    _ = try withPublishedFile(output: output, extension: "cu8", hooks: hooks, cleanupFailed: cleanupFailed) { file in
        try writeRaw(file, samples: samples, offset: offset, hooks: hooks, emit: emit)
    } check: { file in
        var info = stat()
        try file.path.withCString { path in
            try systemCheck(stat(path, &info), 74, .rawSizeCheck)
        }
        guard info.st_size == total else { throw ToolFailure(74, .rawSizeCheck) }
    }
}

private func writeRaw(_ file: URL, samples: Int, offset: Int, hooks: DecodeHooks,
                      emit: (LocalizedStringResource) -> Void) throws {
    let descriptor = try file.path.withCString { path in
        let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, mode_t(0o600))
        guard descriptor >= 0 else {
            let error = errno
            throw ToolFailure(74, .rawWriteFailed, errno: error)
        }
        return descriptor
    }
    var closed = false
    defer { if !closed { _ = Darwin.close(descriptor) } }
    var signal = TestSignal(offset: offset)
    var progress = Progress()
    for start in stride(from: 0, to: samples, by: 240_000) {
        let end = min(samples, start + 240_000)
        let bytes = hooks.makeRawBlock(&signal, start..<end)
        try bytes.withUnsafeBytes { storage in
            var written = 0
            while written < storage.count {
                let result = hooks.writeRaw(descriptor, UnsafeRawBufferPointer(rebasing: storage[written...]))
                if result.count > 0 { written += result.count }
                else if result.count == 0 { throw ToolFailure(74, .rawWriteFailed) }
                else if result.error != EINTR { throw ToolFailure(74, .rawWriteFailed, errno: result.error) }
            }
        }
        progress.update(done: end, total: samples, emit: emit)
    }
    let syncError = hooks.syncRaw(descriptor)
    if syncError != 0 { throw ToolFailure(74, .rawSyncFailed, errno: syncError) }
    let closeError = hooks.closeRaw(descriptor)
    closed = true
    if closeError != 0 { throw ToolFailure(74, .rawCloseFailed, errno: closeError) }
}

func makeRawSamples(_ signal: inout TestSignal, _ indices: Range<Int>) -> [UInt8] {
    var bytes: [UInt8] = []
    bytes.reserveCapacity(indices.count * 2)
    for n in indices {
        let t = Double(n) / 2_400_000
        let frequency = (n / 2_400_000).isMultiple(of: 2) ? 800.0 : 1200
        let audio = 0.5 * sin(2 * .pi * frequency * t)
        let modulation = TestSignal.multiplex(left: audio, right: audio, time: t)
        let sample = signal.fm(amplitude: 0.5, modulation: modulation)
        bytes.append(TestSignal.byte(sample.i))
        bytes.append(TestSignal.byte(sample.q))
    }
    return bytes
}
