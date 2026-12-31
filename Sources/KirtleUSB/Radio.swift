// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Synchronization

public enum SampleEncoding: Sendable { case unsigned12Real, signed16ImaginaryFirst }

public struct RadioBlock: Sendable {
    public let bytes: [UInt8]
    public let lostBefore: Int

    public init(bytes: [UInt8], lostBefore: Int) {
        self.bytes = bytes
        self.lostBefore = lostBefore
    }
}

public struct RadioStream: Sendable {
    public let encoding: SampleEncoding
    public let sampleRate: Int, stationOffset: Int
    public let blocks: AsyncThrowingStream<RadioBlock, any Error>
    private let losses: @Sendable () -> Int
    /// Includes losses after the last block delivered.
    public var lostBlocks: Int { losses() }

    public init(encoding: SampleEncoding, sampleRate: Int, stationOffset: Int,
                blocks: AsyncThrowingStream<RadioBlock, any Error>, losses: @escaping @Sendable () -> Int = { 0 }) {
        self.encoding = encoding
        self.sampleRate = sampleRate
        self.stationOffset = stationOffset
        self.blocks = blocks
        self.losses = losses
    }
}

/// An identified, open radio. Frequencies are whole Hz.
public protocol Radio: AnyObject, Sendable {
    var gainRange: ClosedRange<Int>? { get }
    var needsReopen: Bool { get async }
    func start(station: Int, gain: Int?) async throws(USBFailure) -> RadioStream
    func setGain(_ gain: Int) async throws(USBFailure)
    func stop() async throws(USBFailure)
}

enum Family: Sendable, CaseIterable {
    case mini, hf, v4

    var identity: (vendor: Int, product: Int) {
        switch self {
        case .mini: (0x1d50, 0x60a1)
        case .hf: (0x03eb, 0x800c)
        case .v4: (0x0bda, 0x2838)
        }
    }

    init?(vendor: Int, product: Int) {
        guard let match = Self.allCases.first(where: { $0.identity == (vendor, product) }) else { return nil }
        self = match
    }

    var size: Int { self == .hf ? 19_968 : 262_144 }
    var alternateSettingToSelect: Int? { self == .hf ? 1 : nil }
}

protocol RadioLink: Actor, Radio {
    nonisolated var family: Family { get }
    var transfers: Transfers { get }
    func control(_ request: Control) throws -> [UInt8]
    func clearHalt() throws
    func submit(_ slot: Int, size: Int) throws
    func copyBytes(_ slot: Int, count: Int) -> [UInt8]
    func abort() throws
    func destroy()
    func arm(after delay: Duration, _ action: @escaping @Sendable () async -> Void)
    func disarm()
}

extension RadioLink {
    nonisolated var gainRange: ClosedRange<Int>? { family == .mini ? 0...21 : nil }
    var needsReopen: Bool { transfers.destroyed }

    func prepare(id: UInt64, name: String?) throws(USBFailure) -> Dongle {
        let fallback = switch family {
        case .mini: "Airspy"
        case .hf: "Airspy HF+"
        case .v4: "RTL-SDR"
        }
        if family != .v4 { try identify() }
        return Dongle(id: id, name: name?.isEmpty == false ? name ?? fallback : fallback,
                      radio: family == .v4 ? nil : self)
    }

    @discardableResult
    func send(_ command: Control) throws(USBFailure) -> [UInt8] {
        do {
            let data = try control(command)
            guard data.count == (command.direction == 0xc0 ? command.length : 0) else {
                throw USBFailure(.shortTransfer)
            }
            return data
        } catch { throw USBFailure(command.name, error) }
    }

    private func word(_ request: Control) throws(USBFailure) -> UInt32 {
        try send(request).withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) }
    }

    func identify() throws(USBFailure) {
        let hf = family == .hf
        switch family {
        case .v4: return
        case .mini:
            try send(MiniRequest.off.control())
            try send(MiniRequest.biasOff.control())
            try send(MiniRequest.packingOff.control())
        case .hf:
            guard try word(HFRequest.board.control()) == 2 else {
                throw USBFailure(step: .unsupported, detail: String(localized: .board))
            }
            try send(HFRequest.off.control())
        }
        let count = try word(hf ? HFRequest.count.control() : MiniRequest.count.control())
        guard (1...32).contains(count) else {
            throw USBFailure(step: .command, detail: String(localized: .rateCount))
        }
        let n = UInt16(count)
        let bytes = try send(hf ? HFRequest.rates.control(index: n) : MiniRequest.rates.control(index: n))
        let rates = bytes.withUnsafeBytes { data in
            (0..<Int(count)).map { UInt32(littleEndian: data.loadUnaligned(fromByteOffset: 4 * $0, as: UInt32.self)) }
        }
        let choices: [UInt32] = hf ? [768000] : [3000000,2500000]
        guard let rate = choices.first(where: rates.contains), let position = rates.firstIndex(of: rate) else {
            throw USBFailure(step: .unsupported, detail: String(localized: .rates))
        }
        transfers.rate = (UInt16(position), Int(rate) * (hf ? 1 : 2))
    }

    private func clear() throws(USBFailure) {
        do { try clearHalt() } catch { throw USBFailure(String(localized: .clearHalt), error) }
    }

    func setGain(_ gain: Int) throws(USBFailure) {
        guard gainRange?.contains(gain) == true else {
            throw USBFailure(step: .command, detail: String(localized: .gain))
        }
        guard transfers.running else { return }
        let vga: [UInt16] = [13,12,11,11,11,11,11,10,10,10,10,10,10,10,10,10,9,8,7,6,5,4]
        let mixer: [UInt16] = [12,12,11,9,8,7,6,6,5,0,0,1,0,0,2,2,1,1,1,1,0,0]
        let lna: [UInt16] = [14,14,14,13,12,10,9,9,8,9,8,6,5,3,1,0,0,0,0,0,0,0]
        let index = 21 - gain
        try send(MiniRequest.mixerOff.control())
        try send(MiniRequest.lnaOff.control())
        try send(MiniRequest.vga.control(index: vga[index]))
        try send(MiniRequest.mixer.control(index: mixer[index]))
        try send(MiniRequest.lna.control(index: lna[index]))
    }

    private func tune(_ station: Int, position: UInt16, rate: Int, gain: Int?) throws(USBFailure) -> Int {
        if family == .mini {
            try send(MiniRequest.off.control())
            try clear()
            try send(MiniRequest.rate.control(index: position))
            try setGain(gain ?? 10)
            try send(MiniRequest.frequency.control(hz: UInt32(station)))
            try clear()
            try send(MiniRequest.on.control())
            return -rate / 4
        }
        try send(HFRequest.off.control())
        try send(HFRequest.automatic.control())
        try send(HFRequest.attenuation.control())
        try send(HFRequest.preamp.control())
        let center = station / 1000 - 200
        let frequency = HFRequest.frequency.control(khz: UInt32(center))
        try send(frequency)
        try clear()
        try send(HFRequest.rate.control(index: position))
        try send(frequency)
        let tuning = try word(HFRequest.tuning.control())
        let shift = tuning & 255
        let failure = USBFailure(step: .start, detail: String(localized: .tuning))
        guard shift <= 30 else { throw failure }
        let d = Int32(bitPattern: tuning) >> 8
        let error = Double(d) * 1000 / Double(1 << shift)
        let offset = Int((Double(station - 1000 * center) + error).rounded())
        guard abs(offset) <= rate / 2 - 100000 else { throw failure }
        try clear()
        return offset
    }

    func start(station: Int, gain: Int?) async throws(USBFailure) -> RadioStream {
        guard let (position, rate) = transfers.rate, !transfers.destroyed, transfers.stream == nil,
              (76000000...108000000).contains(station), station.isMultiple(of: 50000) else {
            throw USBFailure(step: .start, detail: String(localized: .start))
        }
        let hf = family == .hf
        let (blocks, stream) = AsyncThrowingStream<RadioBlock, any Error>.makeStream(
            bufferingPolicy: .bufferingOldest(hf ? 64 : 32))
        let losses = Losses()
        transfers.begin(stream, losses: losses)
        do throws(USBFailure) {
            let offset = try tune(station, position: position, rate: rate, gain: gain)
            for slot in 0..<16 { try enqueue(slot) }
            if hf { try send(HFRequest.on.control()) }
            watch()
            return RadioStream(encoding: hf ? .signed16ImaginaryFirst : .unsigned12Real,
                               sampleRate: rate, stationOffset: offset, blocks: blocks,
                               losses: { losses.total.withLock { $0 } })
        } catch {
            do { try await stop() } catch { /* The first failure wins. */ }
            throw error
        }
    }
}
