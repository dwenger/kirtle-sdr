// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import KirtleUSB
import SwiftUI

public struct ReceiverView: View {
    @State private var model = ReceiverModel()
    /// Changing this restarts the listening task.
    @State private var attempt = 0

    public init() {}

    public var body: some View {
        DongleStatusView(state: model.state) { attempt += 1 }
            .frame(minWidth: 480, minHeight: 320)
            .task(id: attempt) { await model.run() }
    }
}

struct DongleStatusView: View {
    let state: ReceiverModel.State
    let retry: () -> Void

    var body: some View {
        switch state {
        case .waitingForDongle:
            ContentUnavailableView {
                Label(.attachTitle, systemImage: "cable.connector")
            } description: {
                Text(.attachSteps)
            }
        case .opening:
            ProgressView { Text(.opening) }
        case .ready(let dongle):
            ContentUnavailableView {
                Label(.readyTitle(dongle.name), systemImage: "checkmark.circle")
            } description: {
                Text(.readyDetail)
            }
        case .failed(let failure):
            ContentUnavailableView {
                Label(.failedTitle, systemImage: "exclamationmark.triangle")
            } description: {
                Text(failure.step.explanation)
                Text(verbatim: failure.detail).font(.caption).textSelection(.enabled)
            } actions: {
                Button(.tryAgain, action: retry)
            }
        }
    }
}

extension USBFailure.Step {
    var explanation: LocalizedStringResource {
        switch self {
        case .listen: .failedListen
        case .openDevice, .openInterface: .failedOpen
        case .command, .unsupported, .start, .silence, .configure, .findInterface, .findSampleEndpoint: .failedSetup
        }
    }
}

#Preview("Waiting") { DongleStatusView(state: .waitingForDongle) {} }
#Preview("Ready") { DongleStatusView(state: .ready(Dongle(id: 1, name: "Blog V4"))) {} }
#Preview("Failed") {
    DongleStatusView(state: .failed(USBFailure(step: .openInterface, detail: "Example (0xe00002c9)"))) {}
}
