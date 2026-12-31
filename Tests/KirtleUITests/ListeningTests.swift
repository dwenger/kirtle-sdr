// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import KirtleDSP
import KirtleReceiver
import KirtleUSB
import Synchronization
import Testing
@testable import KirtleUI

private actor TestRadio: Radio {
    nonisolated let gainRange: ClosedRange<Int>? = 0...21
    var needsReopen = false
    var stations: [Int] = []
    var gains: [Int] = []
    var active = false
    var pending: CheckedContinuation<Void, Never>?
    var suspend = false
    func holdStart() { suspend = true }
    func release() { pending?.resume(); pending = nil; suspend = false }
    func breakLink() { needsReopen = true }
    func start(station: Int, gain: Int?) async throws(USBFailure) -> RadioStream {
        #expect(!active)
        active = true
        stations.append(station)
        if let gain { gains.append(gain) }
        if suspend { await withCheckedContinuation { pending = $0 } }
        return RadioStream(encoding: .unsigned12Real, sampleRate: 6000000, stationOffset: -1500000,
                           blocks: AsyncThrowingStream { _ in })
    }
    var stopFailure: USBFailure?
    func failStop() { stopFailure = USBFailure(step: .command, detail: "Stop") }
    func stop() throws(USBFailure) {
        active = false
        if let stopFailure { throw stopFailure }
    }
    func setGain(_ gain: Int) { gains.append(gain) }
}

@MainActor private final class TestPlayer: Listening {
    var statuses: [StatusHandler] = []
    var failures: [FailureHandler] = []
    var settings: [Deemphasis] = []
    var playing = false
    func start(_ stream: RadioStream, deemphasis: Deemphasis, status: @escaping StatusHandler,
               failed: @escaping FailureHandler) async {
        #expect(!playing)
        playing = true
        settings.append(deemphasis)
        statuses.append(status)
        failures.append(failed)
    }
    func stop() async { playing = false }
}

private final class Source: DongleSource, Sendable {
    let radio = TestRadio()
    let opens = Mutex(0)
    let (closed, release) = AsyncStream<Void>.makeStream()
    let closing = Mutex(false)
    func events() -> AsyncThrowingStream<DongleEvent, any Error> {
        let number = opens.withLock { $0 += 1; return $0 }
        return AsyncThrowingStream { events in
            events.yield(.attached(id: 1))
            events.yield(.ready(Dongle(id: 1, name: "Airspy", radio: number == 1 ? radio : TestRadio())))
        }
    }
    func waitUntilClosed() async {
        closing.withLock { $0 = true }
        for await _ in closed { break }
    }
}

@MainActor struct ListeningTests {
    let failure = USBFailure(step: .command, detail: "Transfer")
    let signal = SignalStatus(power: -32, saturation: 0.002, lost: true)

    @Test(.timeLimit(.minutes(1))) func A19_orderAndDetach() async throws {
        let player = TestPlayer()
        let radio = TestRadio()
        let dongle = Dongle(id: 1, name: "Airspy", radio: radio)
        let model = ReceiverModel(player: player, locale: Locale(identifier: "en_US"))
        func attach() {
            model.handle(.attached(id: 1))
            model.handle(.ready(dongle))
        }
        attach()
        #expect(model.station == "98.5")
        model.listen()
        await model.settled()
        #expect(model.phase == .playing)
        #expect(player.settings == [.microseconds75])
        model.setGain(15)
        await model.settled()
        #expect(await radio.gains == [10,15])
        model.station = "99.55"
        model.tune()
        await model.settled()
        #expect(await radio.stations == [98500000,99550000])
        player.statuses[0](signal)
        player.failures[0](failure)
        #expect(model.signal == nil)
        #expect(model.phase == .playing)
        model.changeRegion(.elsewhere)
        await model.settled()
        #expect(player.settings.last == .microseconds50)
        player.statuses[2](signal)
        #expect(model.signal?.power == -32)
        #expect(model.lost)
        player.failures[2](failure)
        await model.settled()
        #expect(model.state == .failed(failure))
        #expect(!player.playing)
        model.tryAgain()
        #expect(model.state == .ready(dongle))
        model.listen()
        model.stop()
        model.listen()
        await model.settled()
        #expect(model.phase == .playing)
        model.stop()
        await model.settled()
        #expect(await !radio.active)
        await radio.holdStart()
        model.listen()
        while await radio.pending == nil { await Task.yield() }
        model.stop()
        model.station = "101.1"
        model.listen()
        await radio.release()
        await model.settled()
        #expect(await radio.stations.last == 101100000)
        #expect(model.phase == .playing)
        model.handle(.detached(id: 1))
        await model.settled()
        #expect(model.state == .waitingForDongle)
        #expect(await !radio.active)
        attach()
        await radio.holdStart()
        model.listen()
        while await radio.pending == nil { await Task.yield() }
        model.handle(.detached(id: 1))
        await radio.release()
        await model.settled()
        #expect(model.state == .waitingForDongle)
        #expect(!player.playing)
        attach()
        model.listen()
        await model.settled()
        let fail = try #require(player.failures.last)
        fail(failure)
        model.handle(.detached(id: 1))
        await model.settled()
        #expect(model.state == .waitingForDongle)
    }

    @Test(arguments: [false, true]) func A19_stopThatFails(detached: Bool) async {
        let radio = TestRadio()
        let model = ReceiverModel(player: TestPlayer())
        model.handle(.attached(id: 1))
        model.handle(.ready(Dongle(id: 1, name: "Airspy", radio: radio)))
        model.listen()
        await model.settled()
        await radio.failStop()
        if detached { model.handle(.detached(id: 1)) } else { model.stop() }
        await model.settled()
        #expect(model.state == (detached ? .waitingForDongle : .failed(USBFailure(step: .command, detail: "Stop"))))
    }

    @Test(arguments: [false, true]) func A19_stopAfterBrokenLink(detached: Bool) async {
        let radio = TestRadio()
        let model = ReceiverModel(player: TestPlayer())
        model.handle(.attached(id: 1))
        model.handle(.ready(Dongle(id: 1, name: "Airspy", radio: radio)))
        model.listen()
        await model.settled()
        await radio.breakLink()
        if detached { model.handle(.detached(id: 1)) } else { model.stop() }
        await model.settled()
        if detached {
            #expect(model.state == .waitingForDongle)
            return
        }
        guard case .failed = model.state else { Issue.record("Broken radio still ready"); return }
        model.tryAgain()
        #expect(model.state == .opening)
    }

    @Test(.timeLimit(.minutes(1))) func A19_waitForCloseBeforeReopening() async {
        let source = Source(), player = TestPlayer()
        let model = ReceiverModel(source: source, player: player)
        let listener = Task { await model.run() }
        while model.state != .ready(Dongle(id: 1, name: "Airspy", radio: source.radio)) { await Task.yield() }
        model.listen()
        await model.settled()
        await source.radio.breakLink()
        player.failures[0](failure)
        await model.settled()
        #expect(model.state == .failed(failure))
        model.tryAgain()
        while !source.closing.withLock({ $0 }) { await Task.yield() }
        #expect(source.opens.withLock { $0 } == 1)
        source.release.finish()
        while source.opens.withLock({ $0 }) == 1 { await Task.yield() }
        while model.state == .opening || model.state == .waitingForDongle { await Task.yield() }
        guard case .ready(let next) = model.state else { Issue.record("No replacement"); return }
        #expect(next.radio !== source.radio)
        listener.cancel()
        await listener.value
    }

    @Test(.timeLimit(.minutes(1))) func A19_quitWaitsForRadioAndListener() async throws {
        let source = Source(), player = TestPlayer()
        let model = ReceiverModel(source: source, player: player)
        let listener = Task { await model.run() }
        while !model.canListen { try Task.checkCancellation(); await Task.yield() }
        model.listen()
        await model.settled()
        #expect(player.playing)
        let closing = Task { await model.close() }
        while !source.closing.withLock({ $0 }) { try Task.checkCancellation(); await Task.yield() }
        #expect(!player.playing)
        #expect(await !source.radio.active)
        source.release.finish()
        await closing.value
        await listener.value
        #expect(source.opens.withLock { $0 } == 1)
    }

    @Test(.timeLimit(.minutes(1))) func A19_quitAfterCloseSkipsTimeout() async {
        let model = ReceiverModel(player: TestPlayer())
        await model.closeForTermination(limit: .seconds(120))
    }

    @Test(.timeLimit(.minutes(1))) func A19_quitWhileCloseIsStuck() async throws {
        let source = Source()
        let model = ReceiverModel(source: source, player: TestPlayer())
        let listener = Task { await model.run() }
        while !model.canListen { try Task.checkCancellation(); await Task.yield() }
        await source.radio.holdStart()
        model.listen()
        while await source.radio.pending == nil { try Task.checkCancellation(); await Task.yield() }
        var replies = 0
        let quit = Task {
            await model.closeForTermination(limit: .milliseconds(10))
            replies += 1
        }
        try await Task.sleep(for: .milliseconds(200))
        #expect(replies == 1)
        #expect(await source.radio.pending != nil)
        await source.radio.release()
        source.release.finish()
        await listener.value
        await quit.value
        #expect(replies == 1)
    }

    @Test func A20_stationEntry() async {
        for (text, region, expected) in [("98.5","US",98500000),("98,5","DE",98500000),
                                         ("98.55","CA",98550000),("76","KR",76000000),("108","MX",108000000),
                                         ("98.52","US",0),("75.95","US",0),("108.05","US",0),
                                         ("","US",0),("abc","US",0),("98,5","US",0)] {
            let radio = TestRadio()
            let model = ReceiverModel(player: TestPlayer(), locale: Locale(identifier: region == "DE" ? "de_DE" : "en_"+region))
            model.handle(.attached(id: 1))
            model.handle(.ready(Dongle(id: 1, name: "Airspy", radio: radio)))
            #expect(model.region == (region == "DE" ? .elsewhere : .americas))
            model.station = text
            model.listen()
            await model.settled()
            #expect(model.invalidStation == (expected == 0))
            #expect(await radio.stations == (expected == 0 ? [] : [expected]))
            model.stop()
            await model.settled()
        }
    }

    @Test func A21_noListeningForV4() {
        let model = ReceiverModel(player: TestPlayer())
        model.handle(.attached(id: 1))
        model.handle(.ready(Dongle(id: 1, name: "Blog V4")))
        #expect(!model.canListen)
        model.listen()
        #expect(model.phase == .idle)
    }

    @Test func A19_failuresHaveSpecificMessages() {
        let steps: [USBFailure.Step] = [.command, .unsupported, .start, .silence, .configure]
        let messages = steps.map { String(localized: $0.explanation) }
        #expect(Set(messages).count == steps.count)
        #expect(messages[3] == "The radio stopped sending.")
    }
}

@Test func A23_bundledNotices() throws {
    let text = try Acknowledgements.load()
    let sections = text.components(separatedBy: "\nlibairspy").dropFirst()
    let files = ["airspy.c", "airspy.h", "airspy_commands.h", "airspyhf.c", "airspyhf.h", "airspyhf_commands.h"]
    #expect(sections.count == files.count)
    for (index, section) in sections.prefix(6).enumerated() {
        let lines = section.split(separator: "\n")
        #expect(lines.first?.hasSuffix("/" + files[index]) == true)
        #expect(lines.filter { $0.hasPrefix("Copyright") }.count == [5,4,1,5,5,3][index])
        #expect(section.contains("THIS SOFTWARE IS PROVIDED"))
        #expect(section.contains("EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE."))
    }
}
