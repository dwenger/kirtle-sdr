// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Synchronization

final class Losses: Sendable {
    let total = Mutex(0)
}

/// Confined to the link actor, including callbacks and timer expiry.
final class Transfers {
    var rate: (UInt16, Int)?
    var stream: AsyncThrowingStream<RadioBlock, any Error>.Continuation?
    var running: Bool { stream != nil && !stopping }
    var stopping = false
    var destroyed = false
    var disconnected = false
    var pending = Set<Int>()
    var losses = Losses()
    var dropped = 0
    var deadline = 0
    var streamFailure: USBFailure?
    var stopFailure: USBFailure?
    var waiters: [CheckedContinuation<USBFailure?, Never>] = []

    func begin(_ stream: AsyncThrowingStream<RadioBlock, any Error>.Continuation, losses: Losses) {
        self.stream = stream
        self.losses = losses
        dropped = 0
        streamFailure = nil
        stopFailure = nil
        disconnected = false
    }
}

extension USBFailure {
    init(_ reason: LocalizedStringResource) {
        self.init(step: .command, detail: String(localized: reason))
    }

    init(_ command: String, _ cause: any Error) {
        let failure = cause as? USBFailure ?? USBFailure(step: .command, error: cause)
        self.init(step: .command, detail: command + " — " + failure.detail)
        disconnected = failure.disconnected
    }
}

extension RadioLink {
    func enqueue(_ slot: Int) throws(USBFailure) {
        do { try submit(slot, size: family.size) }
        catch { throw USBFailure(String(localized: .submit), error) }
        transfers.pending.insert(slot)
    }

    func watch() {
        transfers.deadline &+= 1
        let deadline = transfers.deadline
        arm(after: .seconds(2)) { [weak self] in await self?.expired(deadline) }
    }

    private func expired(_ deadline: Int) {
        guard deadline == transfers.deadline, transfers.stream != nil else { return }
        if transfers.stopping {
            destroyAfterFailure(USBFailure(step: .command, detail: String(localized: .timeout)))
        } else {
            beginStop(USBFailure(step: .silence, detail: String(localized: .silence)))
        }
    }

    func completed(_ slot: Int, status: Int32, count: Int) {
        guard transfers.pending.remove(slot) != nil else { return }
        guard transfers.running else {
            if transfers.pending.isEmpty { finish() }
            return
        }
        let name = String(localized: .receive)
        guard status == 0 else {
            beginStop(USBFailure(name, NSError(domain: "IOUSBHostErrorDomain", code: Int(status))))
            return
        }
        guard count == family.size else {
            beginStop(USBFailure(step: .command, detail: name))
            return
        }
        let bytes = copyBytes(slot, count: count)
        guard bytes.count == count else {
            beginStop(USBFailure(step: .command, detail: name))
            return
        }
        do { try enqueue(slot) } catch { beginStop(error); return }
        watch()
        let block = RadioBlock(bytes: bytes, lostBefore: transfers.dropped)
        switch transfers.stream?.yield(block) {
        case .enqueued: transfers.dropped = 0
        case .dropped:
            transfers.dropped += 1
            transfers.losses.total.withLock { $0 += 1 }
        default: beginStop(nil)
        }
    }

    func stop() async throws(USBFailure) {
        guard transfers.stream != nil else { return }
        if !transfers.stopping { beginStop(nil) }
        let failure = if transfers.stream == nil {
            transfers.stopFailure
        } else {
            await withCheckedContinuation { transfers.waiters.append($0) }
        }
        if let failure { throw failure }
    }

    private func beginStop(_ failure: USBFailure?) {
        transfers.stopping = true
        transfers.streamFailure = failure
        transfers.disconnected = failure?.disconnected == true
        disarm()
        do { try send(family == .hf ? HFRequest.off.control() : MiniRequest.off.control()) }
        catch {
            if error.disconnected { transfers.disconnected = true }
            else if !transfers.disconnected { transfers.stopFailure = error }
        }
        do { try abort() }
        catch {
            destroyAfterFailure(USBFailure(String(localized: .abort), error))
            return
        }
        if transfers.pending.isEmpty { finish() } else { watch() }
    }

    private func destroyAfterFailure(_ failure: USBFailure) {
        if !transfers.disconnected && !failure.disconnected && transfers.stopFailure == nil {
            transfers.stopFailure = failure
        }
        transfers.destroyed = true
        destroy()
        transfers.pending.removeAll()
        finish()
    }

    private func finish() {
        disarm()
        transfers.deadline &+= 1
        transfers.stream?.finish(throwing: transfers.streamFailure ?? transfers.stopFailure)
        transfers.stream = nil
        transfers.stopping = false
        for waiter in transfers.waiters { waiter.resume(returning: transfers.stopFailure) }
        transfers.waiters.removeAll()
    }
}
