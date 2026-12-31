// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AccessoryAccess
import Foundation
import Synchronization

/// Finds dongles through Accessory Access: the person attaches one to the app from the menu bar.
public final class AccessoryDongleSource: DongleSource {
    private let listenerTask = Mutex<Task<Void, Never>?>(nil)

    public func waitUntilClosed() async {
        let task = listenerTask.withLock { $0 }
        task?.cancel()
        await task?.value
    }

    public init() {}

    public func events() -> AsyncThrowingStream<DongleEvent, any Error> {
        AsyncThrowingStream { continuation in
            let listener = AccessoryListener(continuation: continuation)
            let task = Task { await listener.run() }
            listenerTask.withLock { $0 = task }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static var matchingCriteria: [AAUSBAccessoryMatchingCriteria] {
        Family.allCases.map { family in
            let id = family.identity
            return AAUSBAccessoryMatchingCriteria(deviceMatchingCriteria: .init(vendorID: id.vendor, productID: id.product))
        }
    }
}

/// Bridges the framework's callbacks into one ordered queue of changes.
private final class AccessoryListener: NSObject, AAUSBAccessoryListener {
    private enum Change: Sendable {
        case connected(AAUSBAccessory)
        case disconnected(UInt64)
    }

    private let events: AsyncThrowingStream<DongleEvent, any Error>.Continuation
    private let changes: AsyncStream<Change>
    private let queue: AsyncStream<Change>.Continuation

    init(continuation: AsyncThrowingStream<DongleEvent, any Error>.Continuation) {
        events = continuation
        (changes, queue) = AsyncStream.makeStream()
    }

    func usbAccessoryDidConnect(_ usbAccessory: AAUSBAccessory) {
        queue.yield(.connected(usbAccessory))
    }

    func usbAccessoryDidDisconnect(_ usbAccessory: AAUSBAccessory) {
        queue.yield(.disconnected(usbAccessory.registryID))
    }

    /// Runs until the task is cancelled, then unregisters and closes every open dongle.
    func run() async {
        let manager = AAUSBAccessoryManager.shared
        do {
            for accessory in try await manager.registerListener(self, matchingCriteria: AccessoryDongleSource.matchingCriteria) {
                queue.yield(.connected(accessory))
            }
        } catch {
            events.finish(throwing: USBFailure(step: .listen, error: error))
            return
        }

        var open: [UInt64: DongleConnection] = [:]
        for await change in changes {
            switch change {
            case .connected(let accessory):
                let id = accessory.registryID
                // Registration can report a dongle that the listener also reports.
                guard open[id] == nil else { continue }
                events.yield(.attached(id: id))
                guard let connection = DongleConnection(accessory: accessory) else {
                    events.yield(.failed(id: id, USBFailure(step: .unsupported, detail: String(localized: .identity))))
                    continue
                }
                do throws(USBFailure) {
                    let dongle = try await connection.open()
                    open[id] = connection
                    events.yield(.ready(dongle))
                } catch {
                    await connection.close()
                    events.yield(.failed(id: id, error))
                }
            case .disconnected(let id):
                events.yield(.detached(id: id))
                await open.removeValue(forKey: id)?.close()
            }
        }

        await manager.unregisterListener(self)
        for connection in open.values { await connection.close() }
        events.finish()
    }
}
