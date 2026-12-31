// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
@testable import KirtleUSB

private func fields(_ request: Control) -> [Int] {
    [Int(request.number), Int(request.direction), Int(request.value), Int(request.index), request.length]
}

@Test func A1_allowlist() {
    #expect(fields(MiniRequest.rates.control()) == [25,192,0,0,0])
    #expect(fields(HFRequest.rates.control()) == [3,192,0,0,0])
    #expect(MiniRequest.allCases.map { fields($0.control(index: 2)) } == [
        [1,64,0,0,0],[1,64,1,0,0],[12,192,0,2,1],[13,64,0,0,4],
        [14,192,0,2,1],[15,192,0,2,1],[16,192,0,2,1],[17,192,0,0,1],
        [18,192,0,0,1],[21,64,0,45,0],[25,192,0,0,4],[25,192,0,2,8],[26,192,0,0,1]
    ])
    #expect(HFRequest.allCases.map { fields($0.control(index: 2)) } == [
        [1,64,0,0,0],[1,64,1,0,0],[2,64,0,0,4],[3,192,0,0,4],[3,192,0,2,8],
        [4,64,0,2,0],[7,192,0,0,20],[10,64,1,0,0],[12,64,0,0,0],[13,64,0,0,0],[16,192,0,0,4]
    ])
}

private func little(_ value: UInt32) -> [UInt8] {
    withUnsafeBytes(of: value.littleEndian, Array.init)
}

actor Script: RadioLink {
    nonisolated let family: Family
    let transfers = Transfers()
    var history: [String] = []
    var requests: [Control] = []
    var pending: Set<Int> = []
    var rates: [UInt32]
    var board: UInt32
    var count: UInt32?
    var tuning: [UInt8]
    var failures = Set<Int>()
    var truncate = 0
    var shortAt = -1
    var drain = true
    var gone = false
    var timer: (@Sendable () async -> Void)?
    var bytes: [UInt8] = []

    init(_ family: Family, rates: [UInt32] = [3000000,768000], board: UInt32 = 2,
         count: UInt32? = nil, tuning: [UInt8] = [0,0,0,0]) {
        self.family = family
        self.rates = rates
        self.board = board
        self.count = count
        self.tuning = tuning
    }

    func reset(fail: Set<Int> = [], short: Int = -1, by: Int = 0, drain: Bool = true, gone: Bool = false) {
        history = []
        requests = []
        failures = fail
        shortAt = short
        truncate = by
        self.drain = drain
        self.gone = gone
    }

    func record(_ step: String) throws {
        history.append(step)
        if failures.contains(history.count - 1) {
            throw NSError(domain: "test", code: gone ? Int(Int32(bitPattern: 0xe00002c0)) : history.count)
        }
    }

    func control(_ request: Control) throws -> [UInt8] {
        requests.append(request)
        try record("\(request.number)/\(request.value)/\(request.index)")
        var answer: [UInt8]
        switch request.number {
        case 7: answer = little(board) + Array(repeating: 0, count: 16)
        case 25,3: answer = request.index == 0 ? little(count ?? UInt32(rates.count)) : rates.flatMap(little)
        case 16 where family == .hf: answer = tuning
        default: answer = Array(repeating: 0, count: request.direction == 192 ? request.length : 0)
        }
        if history.count-1 == shortAt { return Array(answer.prefix(max(0,answer.count-truncate))) }
        return answer
    }

    func clearHalt() throws { try record("clear") }
    func submit(_ slot: Int, size: Int) throws {
        try record("submit\(slot)")
        #expect(size == (family == .hf ? 19968 : 262144))
        let inserted = pending.insert(slot).inserted
        #expect(inserted)
    }
    func copyBytes(_ slot: Int, count: Int) -> [UInt8] {
        bytes.isEmpty ? Array(repeating: 0, count: count) : bytes
    }
    func abort() throws {
        try record("abort")
        if drain { for slot in pending { complete(slot, error: 1) } }
    }
    func destroy() { history.append("destroy"); pending.removeAll() }
    func complete(_ slot: Int, short: Bool = false, error: Int32 = 0, data: [UInt8] = []) {
        let removed = pending.remove(slot)
        #expect(removed != nil)
        bytes = data
        completed(slot, status: error, count: short ? 1 : (family == .hf ? 19968 : 262144))
    }
    private var remaining = Duration.zero
    func arm(after delay: Duration, _ action: @escaping @Sendable () async -> Void) {
        remaining = delay
        timer = action
    }
    func advance(by duration: Duration) async {
        remaining -= duration
        if remaining <= .zero { await timer?() }
    }
    func disarm() { timer = nil }
    func advanceTwoSeconds() async { await advance(by: .seconds(2)) }
    func idle() -> Bool { pending.isEmpty && timer == nil }
}

private let miniOpen = ["1/0/0","21/0/45","26/0/0","25/0/0","25/0/2"]
private let hfOpen = ["7/0/0","1/0/0","3/0/0","3/0/2"]
private let submissions = (0..<16).map { "submit\($0)" }
private let miniStart = ["1/0/0","clear","12/0/0","18/0/0","17/0/0","16/0/10","15/0/1","14/0/6",
                         "13/0/0","clear","1/1/0"] + submissions
private let hfStart = ["1/0/0","10/1/0","12/0/0","13/0/0","2/0/0","clear","4/0/1","2/0/0",
                       "16/0/0","clear"] + submissions + ["1/1/0"]

private func opened(_ family: Family = .mini) async throws -> Script {
    let link = Script(family)
    try await link.identify()
    await link.reset()
    return link
}

private func start(_ link: Script, station: Int = 98500000) async throws -> RadioStream {
    try await link.start(station: station, gain: link.family == .mini ? 10 : nil)
}

@Test func A2_open() async throws {
    #expect(Family.mini.alternateSettingToSelect == nil)
    #expect(Family.v4.alternateSettingToSelect == nil)
    #expect(Family.hf.alternateSettingToSelect == 1)
    for family in [Family.mini,.hf] {
        let link = Script(family)
        try await link.identify()
        #expect(await link.history == (family == .mini ? miniOpen : hfOpen))
    }
}

@Test func A3_rates() async throws {
    let rows: [(Family,[UInt32],Int,Int)] = [
        (.mini,[6000000,3000000],1,6000000),(.mini,[10000000,2500000],1,5000000),
        (.mini,[2500000,3000000],1,6000000),(.hf,[912000,768000,384000],1,768000),
        (.mini,[6000000],0,0),(.hf,[384000],0,0)
    ]
    for (family,rates,index,hz) in rows {
        let link = Script(family,rates: rates)
        if hz == 0 {
            do { try await link.identify(); Issue.record("unsupported rate") }
            catch { #expect(error.step == .unsupported) }
        } else {
            try await link.identify()
            let stream = try await start(link)
            #expect(stream.sampleRate == hz)
            #expect(stream.stationOffset == (family == .hf ? 200000 : -hz/4))
            #expect(await link.history.contains(family == .hf ? "4/0/\(index)" : "12/0/\(index)"))
            try await link.stop()
        }
    }
}

@Test func A4_bufferLength() throws {
    let data = try #require(NSMutableData(length: 3))
    do {
        _ = try DongleConnection.fixedLength(data, 4)
        Issue.record("Accepted an undersized USB buffer")
    } catch {
        let failure = USBFailure("Transfer", error)
        #expect(failure.detail == "Transfer — The USB buffer has the wrong size.")
    }
    #expect(data.length == 3)
}

@Test func A4_lengths() async throws {
    for family in [Family.mini,.hf] {
        for count: UInt32 in [0,33,.max] {
            let link = Script(family,count: count)
            do { try await link.identify(); Issue.record("count accepted") }
            catch { #expect(error.detail.contains("rate")) }
            #expect(await link.requests.allSatisfy { $0.length <= 128 })
        }
        let probe = Script(family)
        try await probe.identify()
        let first = await probe.history.count
        _ = try await start(probe)
        for (index,step) in await probe.history.enumerated() {
            let reads = family == .hf ? ["7","3","16"] : ["12","14","15","16","17","18","25","26"]
            guard reads.contains(String(step.prefix { $0 != "/" })) else { continue }
            for by in [1,128] {
                let link = Script(family)
                await link.reset(short: index, by: by)
                do {
                    try await link.identify()
                    if index >= first { _ = try await link.start(station: 98500000,gain: 10) }
                    Issue.record("short reply")
                } catch {
                    let request = try #require(await link.requests.first { $0.number == UInt8(step.split(separator: "/")[0]) && $0.index == UInt16(step.split(separator: "/")[2]) })
                    #expect(error.detail.contains(request.name))
                    #expect(error.detail == request.name + " — The USB transfer was shorter than expected.")
                }
                #expect(await link.requests.allSatisfy { $0.length <= 128 })
            }
        }
        try await probe.stop()
    }
}

@Test(arguments: [0,1,2,3,255])
func A5_board(number: UInt32) async throws {
    let link = Script(.hf,board: number)
    do { try await link.identify(); #expect(number == 2) }
    catch {
        #expect(number != 2)
        #expect(error.step == .unsupported)
        #expect(await link.history == ["7/0/0"])
    }
}

@Test func A6_clearEndpointHalt() {
    let request = DongleConnection.clearHaltRequest
    #expect(request.bmRequestType == 0x02)
    #expect(request.bRequest == 1)
    #expect(request.wValue == 0)
    #expect(request.wIndex == 0x81)
    #expect(request.wLength == 0)
}

@Test func A6_A10_startFailures() async throws {
    for family in [Family.mini,.hf] {
        let steps = family == .mini ? miniStart : hfStart
        let success = try await opened(family)
        _ = try await start(success)
        #expect(await success.history == steps)
        try await success.stop()
        for index in steps.indices {
            let link = try await opened(family)
            await link.reset(fail: [index,index+1])
            do { _ = try await start(link); Issue.record("failed step ignored") }
            catch let error as USBFailure {
                #expect(error.detail.contains("0x" + String(index+1,radix:16) + ")"))
            }
            #expect(await link.history == Array(steps.prefix(index+1)) + ["1/0/0","abort"])
            #expect(await link.idle())
        }
    }
}

@Test(arguments: [76000000,98500000,107950000])
func A7_frequency(station: Int) async throws {
    for family in [Family.mini,.hf] {
        let link = try await opened(family)
        _ = try await start(link,station: station)
        let payloads = await link.requests.filter { $0.length == 4 && $0.direction == 64 }.map(\.payload)
        let expected = Array(little(UInt32(station/1000-200)).reversed())
        #expect(payloads == (family == .hf ? [expected,expected] : [little(UInt32(station))]))
        try await link.stop()
    }
}

@Test func A8_error() async throws {
    let rows: [([UInt8],Int?)] = [([0,0,0,0],200000),([3,1,0,0],200125),([2,255,255,255],199750),
                                 ([30,255,255,127],200008),([31,0,0,0],nil),([0,85,0,0],nil)]
    for (error,offset) in rows {
        let link = Script(.hf,tuning: error)
        try await link.identify()
        do {
            let stream = try await start(link)
            #expect(stream.stationOffset == offset)
            try await link.stop()
        } catch { #expect(offset == nil) }
    }
}

@Test func A9_gain() async throws {
    let link = try await opened()
    _ = try await start(link)
    for (gain,values) in [(0,[4,0,0]),(10,[10,1,6]),(21,[13,12,14]),(-1,[]),(22,[])] {
        await link.reset()
        do { try await link.setGain(gain); #expect(!values.isEmpty) }
        catch { #expect(values.isEmpty) }
        let expected = ["18/0/0","17/0/0"] + zip([16,15,14],values).map { "\($0)/0/\($1)" }
        #expect(await link.history == (values.isEmpty ? [] : expected))
    }
    try await link.stop()
}

@Test func A9_gainDuringAndAfterSilence() async throws {
    let link = try await opened()
    let stream = try await start(link)
    await link.reset(drain: false)
    await link.advanceTwoSeconds()
    try await link.setGain(15)
    await link.advanceTwoSeconds()
    try await link.setGain(21)
    await #expect(throws: USBFailure.self) { try await link.setGain(22) }
    #expect(await link.history == ["1/0/0", "abort", "destroy"])
    do { for try await _ in stream.blocks {}; Issue.record("Missing silence failure") }
    catch let error as USBFailure { #expect(error.step == .silence) }
}

@Test(.timeLimit(.minutes(1))) func A10_lossAndSilence() async throws {
    for family in [Family.hf,.mini] {
        let link = try await opened(family)
        let stream = try await start(link)
        let limit = family == .hf ? 64 : 32
        var iterator = stream.blocks.makeAsyncIterator()
        for n in 0..<(limit+3) {
            await link.advance(by: .milliseconds(100))
            let stale = await link.timer
            await link.complete(n%16)
            await stale?()
        }
        #expect(stream.lostBlocks == 3)
        for _ in 0..<limit { #expect(try await iterator.next()?.lostBefore == 0) }
        await link.complete(0)
        #expect(try await iterator.next()?.lostBefore == 3)
        for n in 0...limit { await link.complete(n%16) }
        try await link.stop()
        #expect(stream.lostBlocks == 4)
        #expect(await link.idle())
    }
    for kind in 0...2 {
        let link = try await opened()
        let stream = try await start(link)
        if kind == 0 {
            await link.advance(by: .milliseconds(1999))
            #expect(await link.pending.count == 16)
            await link.advance(by: .milliseconds(1))
        }
        else { await link.complete(0,short: kind == 1,error: kind == 2 ? 3 : 0) }
        do { for try await _ in stream.blocks {}; Issue.record("stream ended normally") }
        catch let failure as USBFailure {
            #expect(failure.step == (kind == 0 ? .silence : .command))
        }
        try await link.stop()
        #expect(await link.idle())
    }
}

@Test(.timeLimit(.minutes(1))) func A10_stop() async throws {
    for mode in 0...5 {
        let link = try await opened()
        _ = try await start(link)
        let failures: Set<Int> = switch mode {
        case 1,2: [0]
        case 3: [1]
        case 5: [0,1]
        default: []
        }
        await link.reset(fail: failures,drain: mode == 1 || mode == 2,gone: mode == 2)
        let first = Task { try await link.stop() }
        while await !link.history.contains("abort") { await Task.yield() }
        let second = Task { try await link.stop() }
        if mode == 0 {
            await Task.yield()
            for slot in 0..<16 { await link.complete(slot,error: 1) }
        }
        if mode == 4 { await link.advanceTwoSeconds() }
        do { try await first.value; #expect(mode == 0 || mode == 2) }
        catch let error as USBFailure {
            #expect(mode != 0 && mode != 2)
            if mode == 1 || mode == 5 { #expect(error.detail.contains("0x1)")) }
        }
        _ = await second.result
        try await link.stop()
        #expect(await link.idle())
        let expected = ["1/0/0","abort"] + (mode >= 3 ? ["destroy"] : [])
        #expect(await link.history == expected)
        #expect(await link.needsReopen == (mode >= 3))
    }
}

@Test func A21_identity() async throws {
    #expect(Family(vendor: 0x1d50, product: 0x60a1) == .mini)
    #expect(Family(vendor: 0x03eb, product: 0x800c) == .hf)
    #expect(Family(vendor: 0x03eb, product: 0x60a1) == nil)
    let family = try #require(Family(vendor: 0x0bda, product: 0x2838))
    let v4 = Script(family)
    let dongle = try await v4.prepare(id: 1, name: "Blog V4")
    #expect(dongle.radio == nil)
    #expect(await v4.history.isEmpty)
}

private extension Script {
    var stoppingCount: Int { transfers.waiters.count }
}

@Test(.timeLimit(.minutes(1))) func A10_bothStopsWaitForLastCompletionOrDeadline() async throws {
    for timeout in [false, true] {
        let link = try await opened()
        _ = try await start(link)
        await link.reset(fail: [0], drain: false)
        let first = Task { try await link.stop() }
        while await link.stoppingCount < 1 { await Task.yield() }
        let second = Task { try await link.stop() }
        while await link.stoppingCount < 2 { await Task.yield() }
        for slot in 0..<15 { await link.complete(slot) }
        #expect(await link.stoppingCount == 2)
        #expect(await link.history == ["1/0/0", "abort"])
        await link.advance(by: .milliseconds(1999))
        #expect(await link.stoppingCount == 2)
        if timeout { await link.advance(by: .milliseconds(1)) } else { await link.complete(15) }
        for task in [first, second] {
            do { try await task.value; Issue.record("Stop ignored the first error") }
            catch let failure as USBFailure { #expect(failure.detail.contains("0x1)")) }
        }
        #expect(await link.needsReopen == timeout)
        #expect(await link.idle())
    }
}

@Test func A10_unplugDuringAbort() async throws {
    let link = try await opened()
    _ = try await start(link)
    await link.reset(fail: [0, 1], drain: false, gone: true)
    try await link.stop()
    #expect(await link.needsReopen)
    #expect(await link.idle())
}

@Test(.timeLimit(.minutes(1))) func A10_unplugWithoutCompletions() async throws {
    let link = try await opened()
    _ = try await start(link)
    await link.reset(fail: [0], drain: false, gone: true)
    let stop = Task { try await link.stop() }
    while await link.stoppingCount == 0 { try Task.checkCancellation(); await Task.yield() }
    await link.advanceTwoSeconds()
    try await stop.value
    #expect(await link.needsReopen)
    #expect(await link.idle())
}

@Test func A21_matching() async throws {
    #expect(AccessoryDongleSource.matchingCriteria.count == 3)
}

@Test func A19_reopenedRadioHasFreshIdentity() async throws {
    let first = try await Script(.mini).prepare(id: 1, name: nil)
    let second = try await Script(.mini).prepare(id: 1, name: nil)
    #expect(first != second)
    #expect(first == first)
}
