// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import KirtleDSP
import KirtleUSB

/// Measurements for one half-second of incoming samples.
public struct SignalStatus: Sendable {
    public let power: Float?
    public let saturation: Double
    public let lost: Bool

    public init(power: Float?, saturation: Double, lost: Bool) {
        self.power = power
        self.saturation = saturation
        self.lost = lost
    }
}

public enum PlaybackFailure: Error { case format, samples }

public typealias StatusHandler = @MainActor @Sendable (SignalStatus) -> Void
public typealias FailureHandler = @MainActor @Sendable (any Error) -> Void

/// One cancellable path from a radio stream to the audio output.
public protocol Listening: Sendable {
    func start(_ stream: RadioStream, deemphasis: Deemphasis, status: @escaping StatusHandler,
               failed: @escaping FailureHandler) async throws
    func stop() async
}

/// Serializes the processing task and audio callbacks away from the main actor.
public actor Playback: Listening {
    private var destination: (any AudioOutput)?
    private var output: any AudioOutput {
        if let destination { return destination }
        let speakers = Speakers()
        destination = speakers
        return speakers
    }
    private var worker: Task<Void, Never>?
    private var activity: (any NSObjectProtocol)?
    private var failure: FailureHandler?
    private var generation = 0
    private var rate = 0
    private var waiting = 0
    private var playing = false

    public init() {}
    init(output: sending any AudioOutput) { destination = output }

    public func start(_ stream: RadioStream, deemphasis: Deemphasis, status: @escaping StatusHandler,
                      failed: @escaping FailureHandler) throws {
        guard worker == nil, let input = FMRate(rawValue: stream.sampleRate) else {
            throw PlaybackFailure.format
        }
        rate = input.audioRate
        failure = failed
        do { try configure() } catch { silence(); throw error }
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled], reason: "FM")
        worker = Task {
            do {
                try await process(stream, input: input, deemphasis: deemphasis, status: status)
            } catch {
                if !Task.isCancelled { await fail(error) }
            }
        }
    }

    private func process(_ stream: RadioStream, input: FMRate, deemphasis: Deemphasis,
                         status: @escaping StatusHandler) async throws {
        var converter = RadioConverter(stream.encoding == .unsigned12Real ? .real : .imaginaryFirst)
        var receiver = try FMReceiver(stationOffset: stream.stationOffset, deemphasis: deemphasis, sampleRate: input)
        var samples = 0, clipped = 0, reportedLosses = 0
        var dropped = false
        var untilReport = input.rawValue / 2
        for try await block in stream.blocks {
            try Task.checkCancellation()
            let iq: IQBlock
            do { iq = try converter.convert(block.bytes) } catch { throw PlaybackFailure.samples }
            let audio = receiver.process(iq)
            if try !schedule(audio) { dropped = true }
            samples += iq.i.count
            if block.lostBefore > 0 { dropped = true }
            untilReport -= iq.i.count
            if untilReport <= 0 {
                untilReport += input.rawValue / 2
                let measurements = receiver.takeMeasurements()
                let total = stream.lostBlocks
                let saturation = Double(converter.saturatedCount - clipped) / Double(samples)
                let report = SignalStatus(power: measurements.channelPower, saturation: saturation,
                                          lost: dropped || total > reportedLosses)
                // Don't wait: a busy window must not interrupt the sound.
                Task { @MainActor in status(report) }
                samples = 0
                clipped = converter.saturatedCount
                reportedLosses = total
                dropped = false
            }
            await Task.yield()
        }
        if !Task.isCancelled { throw PlaybackFailure.samples }
    }

    private func configure() throws {
        let current = generation
        try output.start(rate: rate) { [weak self] in await self?.restart(current) }
    }

    private func restart(_ current: Int) async {
        guard current == generation else { return }
        resetOutput()
        do { try configure() } catch { await fail(error) }
    }

    func schedule(_ audio: [Float]) throws -> Bool {
        guard !audio.isEmpty else { return true }
        guard audio.count <= rate / 2 - waiting else { return false }
        let current = generation, count = audio.count
        try output.schedule(audio.map { min(1, max(-1, $0)) }) { [weak self] in
            await self?.rendered(count, current)
        }
        waiting += count
        if !playing && waiting >= rate / 5 {
            try output.play()
            playing = true
        }
        return true
    }

    private func rendered(_ count: Int, _ current: Int) {
        guard current == generation else { return }
        waiting -= count
        if waiting == 0 && playing {
            output.pause()
            playing = false
        }
    }

    private func resetOutput() {
        generation &+= 1
        output.stop()
        waiting = 0
        playing = false
    }

    private func silence() {
        guard failure != nil else { return }
        failure = nil
        worker?.cancel()
        resetOutput()
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    private func fail(_ error: any Error) async {
        let handler = failure
        silence()
        await handler?(error)
    }

    public func stop() async {
        silence()
        await worker?.value
        worker = nil
    }
}
