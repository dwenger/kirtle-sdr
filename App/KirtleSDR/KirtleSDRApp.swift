// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import KirtleUI
import SwiftUI

@main
struct KirtleSDRApp: App {
    var body: some Scene {
        // One window, because one app instance has exclusive use of the dongle.
        Window("Kirtle SDR", id: "receiver") { ReceiverView() }
    }
}
