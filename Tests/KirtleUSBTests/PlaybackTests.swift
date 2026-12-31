// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import KirtleTestSignals
@testable import KirtleUSB
import Synchronization
import Testing
@testable import KirtleReceiver

private final class Output: AudioOutput, Sendable {
    struct State {
        var rate = 0
        var samples: [Float] = []
        var callbacks: [@Sendable () async -> Void] = []
        var change: (@Sendable () async -> Void)?
        var actions: [String] = []
        var refuse = false
    }
    let state = Mutex(State())

    func start(rate: Int, changed: @escaping @Sendable () async -> Void) throws {
        try state.withLock {
            if $0.refuse { throw CocoaError(.featureUnsupported) }
            $0.rate = rate
            $0.change = changed
            $0.actions.append("start")
        }
    }
    func schedule(_ audio: [Float], rendered: @escaping @Sendable () async -> Void) {
        state.withLock {
            $0.samples += audio
            $0.callbacks.append(rendered)
        }
    }
    func play() { state.withLock { $0.actions.append("play") } }
    func pause() { state.withLock { $0.actions.append("pause") } }
    func stop() { state.withLock { $0.actions.append("stop") } }
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true])
func A17_driverThroughAudio(hf: Bool) async throws {
    let link = Script(hf ? .hf : .mini)
    try await link.identify()
    let stream = try await link.start(station: 98500000, gain: hf ? nil : 10)
    let tone = radioTone(rate: hf ? 768000 : 6000000)
    let size = hf ? 19968 : 262144
    let limit = hf ? 64 : 32
    func deliver(_ n: Int) async {
        let start = n * size % tone.count
        let end = min(start + size, tone.count)
        let bytes = Array(tone[start..<end]) + tone.prefix(size - (end-start))
        await link.complete(n % 16, data: Array(bytes))
    }
    for n in 0...limit { await deliver(n) }
    #expect(stream.lostBlocks == 1)
    let output = Output()
    let player = Playback(output: output)
    let (statuses, sender) = AsyncStream<SignalStatus>.makeStream()
    try await player.start(stream, deemphasis: .off, status: { sender.yield($0) },
                           failed: { _ in Issue.record("Playback failed") })
    if hf {
        // The HF+ queue holds less than half a second. Let the consumer make room.
        while output.state.withLock({ $0.samples.count }) < 16000 {
            try Task.checkCancellation()
            await Task.yield()
        }
        for n in (limit+1)...100 { await deliver(n) }
    }
    var iterator = statuses.makeAsyncIterator()
    let status = try #require(await iterator.next())
    #expect(status.lost)
    #expect(abs(try #require(status.power) + 6.02) < 0.1)
    await player.stop()
    let (rate, samples, actions) = output.state.withLock { ($0.rate, $0.samples, $0.actions) }
    #expect(rate == (hf ? 51200 : 50000))
    #expect(actions.contains("play"))
    #expect(actions.last == "stop")
    let window = samples.dropFirst(rate/20).prefix(rate/4)
    #expect(window.count == rate/4)
    var x = 0.0, y = 0.0
    for (index, value) in window.enumerated() {
        let phase = 2 * Double.pi * 1000 * Double(index) / Double(rate)
        x += Double(value) * cos(phase)
        y += Double(value) * sin(phase)
    }
    #expect(abs(20 * log10(2 * hypot(x,y) / Double(window.count) / 0.9)) < 0.1)
    await link.complete(0)
    #expect(output.state.withLock { $0.samples.count } == samples.count)
    try await link.stop()
}

@Test func A18_playbackLimitsAndRestarts() async throws {
    let output = Output()
    let player = Playback(output: output)
    let (blocks, sender) = AsyncThrowingStream<RadioBlock, any Error>.makeStream()
    let stream = RadioStream(encoding: .unsigned12Real, sampleRate: 6000000,
                             stationOffset: -1500000, blocks: blocks)
    let failures = Mutex(0)
    try await player.start(stream, deemphasis: .off, status: { _ in },
                           failed: { _ in failures.withLock { $0 += 1 } })
    func push(_ count: Int) async throws -> Bool {
        try await player.schedule(Array(repeating: 2, count: count))
    }
    #expect(try await push(9999))
    #expect(output.state.withLock { $0.actions } == ["start"])
    #expect(try await push(1))
    #expect(try await push(1))
    #expect(output.state.withLock { $0.actions } == ["start","play"])
    #expect(try await push(14998))
    #expect(try await push(1))
    #expect(try await !push(1))
    #expect(output.state.withLock { $0.samples } == Array(repeating: 1, count: 25000))
    let callbacks = output.state.withLock { $0.callbacks }
    for callback in callbacks { await callback() }
    #expect(output.state.withLock { $0.actions.last } == "pause")
    #expect(try await player.schedule([-2]))
    #expect(output.state.withLock { $0.samples.last } == -1)
    #expect(try await push(9998))
    #expect(output.state.withLock { $0.actions.last } == "pause")
    #expect(try await push(2))
    #expect(output.state.withLock { $0.actions.last } == "play")
    let late = try #require(output.state.withLock { $0.callbacks.last })
    let change = try #require(output.state.withLock { $0.change })
    await change()
    #expect(output.state.withLock { Array($0.actions.suffix(2)) } == ["stop","start"])
    #expect(try await push(9999))
    await late()
    #expect(output.state.withLock { $0.actions.last } == "start")
    #expect(try await push(1))
    #expect(output.state.withLock { $0.actions.last } == "play")
    output.state.withLock { $0.refuse = true }
    let restart = try #require(output.state.withLock { $0.change })
    await restart()
    #expect(failures.withLock { $0 } == 1)
    await player.stop()
    let actions = output.state.withLock { $0.actions }
    await late()
    await restart()
    sender.finish()
    #expect(output.state.withLock { $0.actions } == actions)
    #expect(actions.last == "stop")
}

@Test(.timeLimit(.minutes(1))) func A18_stopDiscardsQueuedAudioAndReportsOutputLoss() async throws {
    let output = Output()
    let player = Playback(output: output)
    let (blocks, sender) = AsyncThrowingStream<RadioBlock, any Error>.makeStream()
    let stream = RadioStream(encoding: .signed16ImaginaryFirst, sampleRate: 768000,
                             stationOffset: 200000, blocks: blocks)
    let (statuses, reports) = AsyncStream<SignalStatus>.makeStream()
    let block = RadioBlock(bytes: Array(repeating: 0, count: 19968), lostBefore: 0)
    for _ in 0..<300 { sender.yield(block) }
    try await player.start(stream, deemphasis: .off, status: { reports.yield($0) },
                           failed: { _ in Issue.record("Unexpected playback failure") })
    var iterator = statuses.makeAsyncIterator()
    #expect(try #require(await iterator.next()).lost)
    let late = try #require(output.state.withLock { $0.callbacks.first })
    await player.stop()
    let actions = output.state.withLock { $0.actions }
    #expect(actions == ["start","play","stop"])
    await late()
    sender.yield(block)
    sender.finish()
    #expect(output.state.withLock { $0.actions } == actions)
    #expect(output.state.withLock { $0.samples.count } <= 25600)
}
