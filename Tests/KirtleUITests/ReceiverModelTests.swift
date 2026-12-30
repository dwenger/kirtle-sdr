// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import KirtleUSB
import Testing

@testable import KirtleUI

private struct ScriptedSource: DongleSource {
    var script: [DongleEvent]
    var failure: USBFailure?

    func events() -> AsyncThrowingStream<DongleEvent, any Error> {
        AsyncThrowingStream { continuation in
            for event in script { continuation.yield(event) }
            continuation.finish(throwing: failure)
        }
    }
}

@MainActor
struct ReceiverModelTests {
    private let v4 = Dongle(id: 1, name: "Blog V4")
    private let refused = USBFailure(step: .openInterface, detail: "refused")

    private func state(after script: [DongleEvent], failure: USBFailure? = nil) async -> ReceiverModel.State {
        let model = ReceiverModel(source: ScriptedSource(script: script, failure: failure))
        await model.run()
        return model.state
    }

    @Test func waitsUntilADongleIsAttached() async {
        #expect(await state(after: []) == .waitingForDongle)
    }

    @Test func showsOpeningThenReady() async {
        #expect(await state(after: [.attached(id: 1)]) == .opening)
        #expect(await state(after: [.attached(id: 1), .ready(v4)]) == .ready(v4))
    }

    @Test func showsWhyADongleFailed() async {
        #expect(await state(after: [.attached(id: 1), .failed(id: 1, refused)]) == .failed(refused))
    }

    @Test func returnsToWaitingWhenDetached() async {
        #expect(await state(after: [.attached(id: 1), .ready(v4), .detached(id: 1)]) == .waitingForDongle)
        #expect(await state(after: [.attached(id: 1), .failed(id: 1, refused), .detached(id: 1)]) == .waitingForDongle)
    }

    @Test func aSecondDongleDoesNotReplaceTheFirst() async {
        let other = Dongle(id: 2, name: "Other")
        let script: [DongleEvent] = [.attached(id: 1), .ready(v4), .attached(id: 2), .ready(other), .detached(id: 2)]
        #expect(await state(after: script) == .ready(v4))
    }

    @Test func reportsAFailureToListen() async {
        let failure = USBFailure(step: .listen, detail: "no service")
        #expect(await state(after: [], failure: failure) == .failed(failure))
    }
}
