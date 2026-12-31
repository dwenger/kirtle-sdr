// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

/// A dongle the person has attached to this app, open and ready for use.
public struct Dongle: Identifiable, Equatable, Sendable {
    /// The IORegistry ID, which changes every time the dongle is plugged in.
    public let id: UInt64
    /// The product name the dongle reports, such as "Blog V4".
    public let name: String

    public let radio: (any Radio)?

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.name == rhs.name && lhs.radio === rhs.radio
    }

    public init(id: UInt64, name: String, radio: (any Radio)? = nil) {
        self.radio = radio
        self.id = id
        self.name = name
    }
}

public enum DongleEvent: Equatable, Sendable {
    /// macOS handed the dongle to this app. Opening it has started.
    case attached(id: UInt64)
    case ready(Dongle)
    case failed(id: UInt64, USBFailure)
    case detached(id: UInt64)
}

/// Where dongle events come from. Tests supply their own source, so they need no hardware.
public protocol DongleSource: Sendable {
    /// Starts listening. The stream throws only when listening itself fails.
    /// Ending the iteration stops listening and closes any open dongle.
    func events() -> AsyncThrowingStream<DongleEvent, any Error>
    /// Waits for cancellation to finish closing the previous listener's devices.
    func waitUntilClosed() async
}

extension DongleSource {
    public func waitUntilClosed() async {}
}
