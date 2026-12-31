// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// A failed USB step, with enough detail for someone to report the problem.
public struct USBFailure: Error, Equatable, Sendable {
    public enum Step: String, Sendable {
        case listen
        case openDevice
        case configure
        case findInterface
        case openInterface
        case findSampleEndpoint
        case command, unsupported, start, silence
    }

    public let step: Step
    var disconnected = false
    /// The system's own description and code. Never contains a serial number.
    public let detail: String

    public init(step: Step, detail: String) {
        self.step = step
        self.detail = detail
    }

    init(step: Step, error: any Error) {
        let error = error as NSError
        let code = String(UInt32(truncatingIfNeeded: error.code), radix: 16)
        let reason = error.localizedFailureReason.map { " \($0)" } ?? ""
        self.init(step: step, detail: "\(error.localizedDescription)\(reason) (\(error.domain) 0x\(code))")
        disconnected = [0xe00002c0, 0xe00002d9].contains(UInt32(truncatingIfNeeded: error.code))
    }
}
