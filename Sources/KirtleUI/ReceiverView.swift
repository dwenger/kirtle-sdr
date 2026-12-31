// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import KirtleUSB
import SwiftUI

public struct ReceiverView: View {
    @State private var model: ReceiverModel

    public init(model: ReceiverModel = ReceiverModel()) { _model = State(initialValue: model) }

    public var body: some View {
        Group {
            switch model.state {
            case .waitingForDongle:
                ContentUnavailableView {
                    Label(.attachTitle, systemImage: "cable.connector")
                } description: {
                    Text(.attachSteps)
                }
            case .opening:
                ProgressView { Text(.opening) }
            case .ready(let dongle):
                if model.canListen {
                    Controls(model: model, device: dongle)
                } else {
                    ContentUnavailableView {
                        Label(.readyTitle(dongle.name), systemImage: "checkmark.circle")
                    } description: {
                        Text(.readyDetail)
                    }
                }
            case .failed(let failure):
                ContentUnavailableView {
                    Label(.failedTitle, systemImage: "exclamationmark.triangle")
                } description: {
                    Text(failure.step.explanation)
                    if failure.detail != String(localized: failure.step.explanation) {
                        Text(verbatim: failure.detail).font(.caption).textSelection(.enabled)
                    }
                } actions: {
                    Button(.tryAgain, action: model.tryAgain)
                }
            }
        }
        .frame(minWidth: 480, minHeight: 320)
        .task(id: model.attempt) { await model.run() }
    }
}

private struct Controls: View {
    @Bindable var model: ReceiverModel
    let device: Dongle
    @FocusState private var editing: Bool

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    HStack {
                        TextField(.station, text: $model.station)
                            .labelsHidden()
                            .focused($editing)
                            .onSubmit(model.tune)
                            .onChange(of: editing) { if !editing { model.tune() } }
                            .frame(minWidth: 70, maxWidth: 100)
                        Text(.mhz)
                        Button { model.step(-100_000) } label: { Label(.lower, systemImage: "minus").frame(height: 12) }
                        Button { model.step(100_000) } label: { Label(.higher, systemImage: "plus").frame(height: 12) }
                    }
                    .labelStyle(.iconOnly)
                } label: { Text(.station) }
                if model.invalidStation {
                    Text(model.usesComma ? .stationComma : .stationHelp)
                        .foregroundStyle(.red)
                }
                Picker(.region, selection: Binding(get: { model.region }, set: model.changeRegion)) {
                    Text(.americas).tag(Region.americas)
                    Text(.elsewhere).tag(Region.elsewhere)
                }
                .pickerStyle(.radioGroup)
                if let range = device.radio?.gainRange {
                    HStack {
                        Slider(value: Binding(get: { Double(model.gain) }, set: { model.setGain(Int($0)) }),
                               in: Double(range.lowerBound)...Double(range.upperBound), step: 1) {
                            Text(.gain)
                        }
                        .accessibilityValue(Text(verbatim: model.gain.formatted()))
                        Text(verbatim: model.gain.formatted()).monospacedDigit()
                    }
                }
                HStack {
                    if model.phase == .starting {
                        ProgressView { Text(.starting) }.controlSize(.small)
                    }
                    Button(model.phase == .idle ? .listen : .stop) {
                        if model.phase == .idle { model.listen() } else { model.stop() }
                    }
                    .buttonStyle(.borderedProminent)
                }
            } header: { Text(verbatim: device.name).font(.headline) }
            if let status = model.signal {
                Section {
                    if let power = status.power {
                        LabeledContent {
                            Text(.power(power.formatted(.number.precision(.fractionLength(0)))))
                                .monospacedDigit()
                        } label: { Text(.signal) }
                    }
                    if status.saturation > 0.001 {
                        Text(device.radio?.gainRange == nil ? .strong : .lowerGain)
                    }
                    if model.lost { Text(.lost) }
                }
            }
        }
        .formStyle(.grouped)
    }
}

extension USBFailure.Step {
    var explanation: LocalizedStringResource {
        switch self {
        case .listen: .failedListen
        case .openDevice, .openInterface: .failedOpen
        case .configure, .findInterface, .findSampleEndpoint: .failedSetup
        case .command: .failedCommand
        case .unsupported: .unsupportedRadio
        case .start: .failedStart
        case .silence: .stoppedSending
        }
    }
}
