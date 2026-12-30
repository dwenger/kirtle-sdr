// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import KirtleUSB
import Observation

/// What the app knows about the dongle, for the views to show.
@MainActor @Observable
public final class ReceiverModel {
    public enum State: Equatable {
        case waitingForDongle
        case opening
        case ready(Dongle)
        case failed(USBFailure)
    }

    public private(set) var state = State.waitingForDongle
    private let source: any DongleSource
    /// The dongle that `state` describes. The first one attached wins.
    private var currentID: UInt64?

    public init(source: any DongleSource = AccessoryDongleSource()) {
        self.source = source
    }

    /// Follows dongle events until the calling task is cancelled.
    public func run() async {
        currentID = nil
        state = .waitingForDongle
        do {
            for try await event in source.events() { handle(event) }
        } catch let failure as USBFailure {
            state = .failed(failure)
        } catch {
            state = .failed(USBFailure(step: .listen, detail: error.localizedDescription))
        }
    }

    private func handle(_ event: DongleEvent) {
        switch event {
        case .attached(let id):
            guard currentID == nil else { return }
            currentID = id
            state = .opening
        case .ready(let dongle) where dongle.id == currentID:
            state = .ready(dongle)
        case .failed(let id, let failure) where id == currentID:
            state = .failed(failure)
        case .detached(let id) where id == currentID:
            currentID = nil
            state = .waitingForDongle
        case .ready, .failed, .detached:
            break
        }
    }
}
