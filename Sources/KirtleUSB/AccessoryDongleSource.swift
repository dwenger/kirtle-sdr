// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AccessoryAccess
import Foundation
import IOUSBHost

/// Finds dongles through Accessory Access: the person attaches one to the app from the menu bar.
public struct AccessoryDongleSource: DongleSource {
    /// USB identity of the RTL-SDR Blog V4, read from the device's own descriptor.
    static let vendorID = 0x0BDA
    static let productID = 0x2838

    public init() {}

    public func events() -> AsyncThrowingStream<DongleEvent, any Error> {
        AsyncThrowingStream { continuation in
            let listener = AccessoryListener(continuation: continuation)
            let task = Task { await listener.run() }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static var matchingCriteria: AAUSBAccessoryMatchingCriteria {
        AAUSBAccessoryMatchingCriteria(deviceMatchingCriteria: .init(vendorID: vendorID, productID: productID))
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
            for accessory in try await manager.registerListener(self, matchingCriteria: [AccessoryDongleSource.matchingCriteria]) {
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
                let connection = DongleConnection(accessory: accessory)
                do throws(USBFailure) {
                    let dongle = try await connection.open()
                    open[id] = connection
                    events.yield(.ready(dongle))
                } catch {
                    await connection.close()
                    events.yield(.failed(id: id, error))
                }
            case .disconnected(let id):
                await open.removeValue(forKey: id)?.close()
                events.yield(.detached(id: id))
            }
        }

        await manager.unregisterListener(self)
        for connection in open.values { await connection.close() }
        events.finish()
    }
}
