// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
@testable import KirtleTestSignals

@Test func fmFormulaByHand() {
    var signal = TestSignal(offset: 300_000)
    let first = signal.fm(amplitude: 0.5, modulation: 8)
    let second = signal.fm(amplitude: 0.5, modulation: 4)
    #expect(abs(first.i) < 1e-12)
    #expect(abs(first.q - 0.5) < 1e-12)
    #expect(abs(second.i + 0.5) < 1e-12)
    #expect(abs(second.q) < 1e-12)
    #expect(TestSignal.byte(first.i) == 128)
    #expect(TestSignal.byte(first.q) == 191)
    #expect(TestSignal.byte(second.i) == 64)
}
