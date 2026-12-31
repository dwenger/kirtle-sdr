// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AVFAudio
import Foundation

protocol AudioOutput: AnyObject {
    func start(rate: Int, changed: @escaping @Sendable () async -> Void) throws
    func schedule(_ audio: [Float], rendered: @escaping @Sendable () async -> Void) throws
    func play() throws
    func pause()
    func stop()
}

final class Speakers: AudioOutput {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var observer: (any NSObjectProtocol)?
    private var format: AVAudioFormat?

    init() { engine.attach(player) }

    func start(rate: Int, changed: @escaping @Sendable () async -> Void) throws {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 1) else {
            throw PlaybackFailure.format
        }
        self.format = format
        try engine.connectNode(player, to: engine.mainMixerNode, format: format)
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { _ in Task { await changed() } }
        try engine.start()
    }

    func schedule(_ audio: [Float], rendered: @escaping @Sendable () async -> Void) throws {
        guard let format, let count = AVAudioFrameCount(exactly: audio.count),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count),
              let channel = buffer.floatChannelData?[0] else { throw PlaybackFailure.format }
        buffer.frameLength = count
        channel.update(from: audio, count: audio.count)
        player.scheduleBuffer(buffer, completionCallbackType: .dataRendered) { _ in
            Task { await rendered() }
        }
    }

    func play() throws { try player.playAudio() }
    func pause() { player.pause() }
    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        player.stop()
        engine.stop()
    }
}
