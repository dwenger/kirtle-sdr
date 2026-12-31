// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

/// The license notices shipped with the app.
public struct Acknowledgements: View {
    public static var title: LocalizedStringResource { .acknowledgements }
    private let text: String?

    public init() { text = try? Self.load() }

    nonisolated static func load() throws -> String {
        guard let url = Bundle.module.url(forResource: "Acknowledgements", withExtension: "txt") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try String(contentsOf: url, encoding: .utf8)
    }

    public var body: some View {
        ScrollView {
            if let text {
                Text(verbatim: text).textSelection(.enabled).padding()
            } else {
                Text(.missingNotices).padding()
            }
        }
        .frame(minWidth: 480, minHeight: 320)
    }
}
