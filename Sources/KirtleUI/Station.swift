// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import KirtleDSP

enum Region: Sendable {
    case americas, elsewhere

    init(locale: Locale) {
        self = ["US", "CA", "MX", "KR"].contains(locale.region?.identifier ?? "") ? .americas : .elsewhere
    }

    var deemphasis: Deemphasis { self == .americas ? .microseconds75 : .microseconds50 }
}

struct Station {
    static let range = 76_000_000...108_000_000
    let hz: Int

    init?(_ text: String, locale: Locale) {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: locale.decimalSeparator ?? ".")
        guard (1...2).contains(parts.count),
              parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }),
              let mhz = Int(parts[0]), (76...108).contains(mhz) else { return nil }
        let fraction = parts.count == 2 ? parts[1] : ""
        guard fraction.dropFirst(2).allSatisfy({ $0 == "0" }),
              let hundredths = Int((fraction + "00").prefix(2)), hundredths.isMultiple(of: 5) else { return nil }
        hz = mhz * 1_000_000 + hundredths * 10_000
        guard Self.range.contains(hz) else { return nil }
    }

    static func text(_ hz: Int, locale: Locale) -> String {
        let hundredths = hz % 1_000_000 / 10_000
        let fraction = String(hundredths / 10) + (hundredths % 10 == 0 ? "" : "5")
        return String(hz / 1_000_000) + (locale.decimalSeparator ?? ".") + fraction
    }
}
