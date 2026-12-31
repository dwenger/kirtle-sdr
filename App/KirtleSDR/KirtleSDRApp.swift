// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import KirtleUI
import SwiftUI

@main
struct KirtleSDRApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("Kirtle SDR", id: "receiver") { ReceiverView(model: delegate.model) }
            .commands {
                CommandGroup(after: .help) {
                    Button(Acknowledgements.title) { openWindow(id: "acknowledgements") }
                }
            }
        Window(Text(Acknowledgements.title), id: "acknowledgements") { Acknowledgements() }
            .defaultLaunchBehavior(.suppressed)
    }
}

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = ReceiverModel()

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            await model.closeForTermination()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
