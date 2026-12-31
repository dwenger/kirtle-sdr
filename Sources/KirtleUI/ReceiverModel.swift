// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import KirtleReceiver
import KirtleUSB
import Observation

/// Owns the first attached radio and serializes changes to its listening session.
@MainActor @Observable
public final class ReceiverModel {
    public enum State: Equatable {
        case waitingForDongle
        case opening
        case ready(Dongle)
        case failed(USBFailure)
    }

    enum Phase { case idle, starting, playing }

    public private(set) var state = State.waitingForDongle
    private(set) var phase = Phase.idle
    private(set) var region: Region
    private(set) var gain = 10
    private(set) var signal: SignalStatus?
    private(set) var lost = false
    private(set) var invalidStation = false
    var station: String
    var usesComma: Bool { locale.decimalSeparator == "," }
    var canListen: Bool {
        if case .ready(let device) = state { return device.radio != nil }
        return false
    }

    private let locale: Locale
    private let source: any DongleSource
    private let player: any Listening
    private var currentID: UInt64?
    private var device: Dongle?
    private var active: (any Radio)?
    private var reopen = false
    private var session = 0
    private var tuned: Int?
    @ObservationIgnored private var operation: Task<Void, Never>?
    @ObservationIgnored private var listener: Task<Void, Never>?
    @ObservationIgnored private var lossTimer: Task<Void, Never>?
    @ObservationIgnored private var lifetime: Task<Void, Never>?
    private var retry = false
    private(set) var attempt = 0

    public init(source: any DongleSource = AccessoryDongleSource(), player: any Listening = Playback(),
                locale: Locale = .current) {
        self.source = source
        self.player = player
        self.locale = locale
        region = Region(locale: locale)
        station = Station.text(98_500_000, locale: locale)
    }

    /// Follows attachments until the window closes, draining old connections before a retry.
    public func run() async {
        let previous = lifetime
        previous?.cancel()
        let task = Task {
            await previous?.value
            if !Task.isCancelled { await followAttachments() }
        }
        lifetime = task
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    /// Wait for sound, transfers and device ownership to end before the app quits.
    public func close() async {
        lifetime?.cancel()
        await lifetime?.value
    }

    /// Let the app quit even if the radio never finishes closing.
    public func closeForTermination(limit: Duration = .seconds(5)) async {
        let timeout = Task { try await Task.sleep(for: limit) }
        Task {
            await close()
            timeout.cancel()
        }
        _ = await timeout.result
    }

    private func followAttachments() async {
        repeat {
            retry = false
            currentID = nil
            device = nil
            state = .waitingForDongle
            let task = Task {
                do {
                    for try await event in source.events() {
                        if Task.isCancelled { break }
                        handle(event)
                    }
                } catch {
                    if !Task.isCancelled {
                        state = .failed(error as? USBFailure ?? USBFailure(step: .listen, detail: error.localizedDescription))
                    }
                }
            }
            listener = task
            await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
            listener = nil
            stop()
            await settled()
            await source.waitUntilClosed()
        } while retry && !Task.isCancelled
    }

    func handle(_ event: DongleEvent) {
        switch event {
        case .attached(let id) where currentID == nil:
            currentID = id
            state = .opening
        case .ready(let dongle) where dongle.id == currentID:
            if device != dongle { stop(reporting: false) }
            device = dongle
            reopen = false
            state = .ready(dongle)
        case .failed(let id, let failure) where id == currentID:
            stop(reporting: false)
            device = nil
            state = .failed(failure)
        case .detached(let id) where id == currentID:
            stop(reporting: false)
            currentID = nil
            device = nil
            state = .waitingForDongle
        default: break
        }
    }

    func tryAgain() {
        guard case .failed = state else { return }
        if let device, !reopen {
            state = .ready(device)
        } else {
            state = .opening
            if let listener {
                retry = true
                listener.cancel()
            } else {
                attempt += 1
            }
        }
    }

    private func enqueue(_ action: @escaping @MainActor () async -> Void) {
        let previous = operation
        operation = Task {
            await previous?.value
            await action()
        }
    }

    func settled() async { await operation?.value }

    private func invalidate() {
        session &+= 1
        phase = .idle
        tuned = nil
        signal = nil
        lost = false
        lossTimer?.cancel()
    }

    private func endPlayback() async -> USBFailure? {
        guard let radio = active else { return nil }
        active = nil
        await player.stop()
        do { try await radio.stop() } catch { return error }
        guard case .ready(let current) = state, current.radio === radio, await radio.needsReopen else { return nil }
        return USBFailure(step: .start, detail: String(localized: .reopenRadio))
    }

    /// A radio that is gone or already failed has nothing more to report.
    func stop(reporting: Bool = true) {
        invalidate()
        let token = session
        enqueue { [self] in
            if let error = await self.endPlayback(), reporting { await self.report(error, token) }
        }
    }

    func tune() {
        guard let value = Station(station, locale: locale) else {
            invalidStation = true
            if phase != .idle { stop() }
            return
        }
        invalidStation = false
        if phase != .idle, value.hz != tuned { listen() }
    }

    func step(_ delta: Int) {
        guard let value = Station(station, locale: locale) else { tune(); return }
        let hz = min(Station.range.upperBound, max(Station.range.lowerBound, value.hz + delta))
        station = Station.text(hz, locale: locale)
        tune()
    }

    func changeRegion(_ value: Region) {
        guard region != value else { return }
        region = value
        if phase != .idle { listen() }
    }

    func setGain(_ value: Int) {
        guard let radio = device?.radio, radio.gainRange?.contains(value) == true else { return }
        gain = value
        guard phase != .idle else { return }
        let token = session
        enqueue { [self] in
            guard token == self.session, self.gain == value else { return }
            do { try await radio.setGain(value) } catch { await self.report(error, token) }
        }
    }

    func listen() {
        guard canListen, let radio = device?.radio else { return }
        guard let value = Station(station, locale: locale) else { tune(); return }
        invalidStation = false
        invalidate()
        phase = .starting
        tuned = value.hz
        let token = session
        enqueue { [self] in
            if let error = await self.endPlayback() { await self.report(error, token); return }
            guard token == self.session else { return }
            self.active = radio
            do {
                let stream = try await radio.start(station: value.hz, gain: radio.gainRange == nil ? nil : self.gain)
                guard token == self.session else { return }
                try await self.player.start(stream, deemphasis: self.region.deemphasis) { [weak self] status in
                    self?.update(status, token)
                } failed: { [weak self] error in
                    self?.enqueue { [weak self] in await self?.report(error, token) }
                }
                if token == self.session { self.phase = .playing }
            } catch { await self.report(error, token) }
        }
    }

    private func report(_ error: any Error, _ token: Int) async {
        guard token == session else { return }
        invalidate()
        let ending = session
        _ = await endPlayback()
        let needsReopen = await device?.radio?.needsReopen ?? true
        guard ending == session else { return }
        reopen = needsReopen
        let detail = if let failure = error as? PlaybackFailure {
            String(localized: failure == .samples ? .badSamples : .badFormat)
        } else {
            String(localized: .audioError(error.localizedDescription))
        }
        state = .failed(error as? USBFailure ?? USBFailure(step: .start, detail: detail))
    }

    private func update(_ status: SignalStatus, _ token: Int) {
        guard token == session else { return }
        signal = status
        guard status.lost else { return }
        lost = true
        lossTimer?.cancel()
        lossTimer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            self?.lost = false
        }
    }
}
