// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
@testable import KirtleDSP
import KirtleTestSignals

@Test func A11_conversion() throws {
    var real = RadioConverter(.real)
    let bytes = (0..<4096).flatMap { [UInt8($0 & 255), UInt8($0 >> 8)] }
    let block = try real.convert(bytes)
    #expect(block.i == (0..<4096).map { Float($0 - 2048) / 1024 })
    #expect(block.q == Array(repeating: 0, count: 4096))
    #expect(real.saturatedCount == 2)
    #expect(throws: SignalFailure.unexpectedSample) { try real.convert([0, 16]) }
    var hf = RadioConverter(.imaginaryFirst)
    let iq = try hf.convert([0,128,255,127, 0,0,0,0, 0,64,0,192, 255,127,0,0, 0,0,0,128])
    #expect(iq.i == [32767 / 32768, 0, -0.5, 0, -1])
    #expect(iq.q == [-1, 0, 0.5, 32767 / 32768, 0])
    #expect(hf.saturatedCount == 3)
    #expect(throws: SignalFailure.incompleteSample(byteCount: 2)) { try hf.convert([0,0]) }
}

private let rates = [5_000_000, 6_000_000, 768_000]

@Test(arguments: [2_400_000] + rates)
func A12_filters(hz: Int) throws {
    let rate = try #require(FMRate(rawValue: hz))
    let (c, taps, center): (Int, Int, Double) = switch hz {
    case 2_400_000: (240000,321,0.1000027)
    case 5_000_000: (250000,641,0.0500014)
    case 6_000_000: (250000,641,0.0416651)
    default: (256000,101,0.3333304)
    }
    for channel in [true, false] {
        let h = (channel ? rate.channel : rate.audio).taps.map(Double.init)
        let mid = h.count / 2
        #expect(h.count == (channel ? taps : 321))
        #expect(h.elementsEqual(h.reversed()))
        #expect(abs(h.reduce(0,+) - 1) <= 1e-6)
        if channel { #expect(abs(h[mid] - center) <= 1e-7) }
        let fs = channel ? hz : c
        let stop = channel ? c - 100000 : 19000
        let pass = channel ? 100000 : 15000
        var frequencies = Array(stride(from: 0, through: fs/2, by: channel ? 100 : 10))
        if channel {
            for edge in [pass, stop] {
                frequencies += stride(from: edge-5000, through: edge+5000, by: 10)
            }
        }
        var ripple = 0.0, peak = -Double.infinity
        for f in frequencies {
            let step = 2 * Double.pi * Double(f) / Double(fs)
            var response = h[mid]
            for n in 1...mid { response += 2 * h[mid+n] * cos(Double(n) * step) }
            let db = 20 * log10(abs(response))
            if f <= pass { ripple = max(ripple, abs(db)) }
            if f >= stop { peak = max(peak, db) }
        }
        #expect(ripple <= 0.002)
        #expect(peak <= (!channel && c == 256000 ? -78 : -79))
    }
}

private func decodeRadio(_ hz: Int, frequency: Double = 1000, spike: Double = 0,
                         setting: Deemphasis = .off) throws -> (Double, Double, Float) {
    let rate = try #require(FMRate(rawValue: hz))
    let hf = hz == 768000
    var receiver = try FMReceiver(stationOffset: hf ? 200000 : -hz/4, deemphasis: setting, sampleRate: rate)
    #expect(receiver.audioRate == (hf ? 51200 : 50000))
    var converter = RadioConverter(hf ? .imaginaryFirst : .real)
    let bytes = radioTone(rate: hz, frequency: frequency, spike: spike, depth: setting == .off ? 0.9 : 0.3)
    let audio = receiver.process(try converter.convert(bytes))
    #expect(audio.count == receiver.audioRate / 2)
    let result = fit(audio, frequency: frequency, rate: Double(receiver.audioRate))
    return (result.level, result.sinad, try #require(receiver.measurements.channelPower))
}

@Test(arguments: rates)
func A13_tone(hz: Int) throws {
    let (level, sinad, power) = try decodeRadio(hz)
    #expect(abs(20 * log10(level / 0.9)) <= 0.1)
    #expect(sinad >= 60)
    #expect(abs(power + 6.02) <= 0.1)
}

@Test func A16_centerSpike() throws {
    let (level, sinad, _) = try decodeRadio(768000, spike: 0.3)
    #expect(abs(20 * log10(level / 0.9)) <= 0.1)
    #expect(sinad >= 60)
}

@Test(arguments: rates)
func A14_deemphasis(hz: Int) throws {
    for f in [1000.0,10000] {
        for tau in [50e-6,75e-6] {
            let setting: Deemphasis = tau == 50e-6 ? .microseconds50 : .microseconds75
            let level = try decodeRadio(hz, frequency: f, setting: setting).0
            let expected = -10 * log10(1 + pow(2 * Double.pi * f * tau, 2))
            #expect(abs(20 * log10(level / 0.3) - expected) <= 0.25)
        }
    }
}

@Test(arguments: rates)
func A13_A15_intervals(hz: Int) throws {
    let rate = try #require(FMRate(rawValue: hz))
    let hf = hz == 768000
    let offset = hf ? 200000 : -hz/4
    var receiver = try FMReceiver(stationOffset: offset, deemphasis: .off, sampleRate: rate)
    var reference = try FMReceiver(stationOffset: offset, deemphasis: .off, sampleRate: rate)
    var converter = RadioConverter(hf ? .imaginaryFirst : .real)
    for (a, deviation) in [(0.5,10000.0),(0.25,-4000.0)] {
        let bytes = radioTone(rate: hz, amplitude: a, deviation: deviation, depth: 0)
        let expected = reference.process(try converter.convert(bytes))
        var audio: [Float] = []
        let size = hf ? 19964 : 9998
        for start in stride(from: 0, to: bytes.count, by: size) {
            audio += receiver.process(try converter.convert(Array(bytes[start..<min(start+size,bytes.count)])))
        }
        #expect(audio.count == expected.count)
        #expect(zip(audio,expected).allSatisfy { abs($0 - $1) <= 1e-5 })
        let values = receiver.takeMeasurements()
        #expect(abs(Double(try #require(values.channelPower)) - 20 * log10(a)) <= 0.05)
        #expect(abs(Double(try #require(values.carrierOffset)) - deviation) <= 20)
    }
    let empty = receiver.takeMeasurements()
    #expect(empty.channelPower == nil && empty.carrierOffset == nil)
    let one = try converter.convert(Array(repeating: 0, count: 100))
    _ = receiver.process(one)
    #expect(receiver.measurements.channelPower != nil)
}

@Test(arguments: rates)
func A15_measurementsBetweenUnevenBlocks(hz: Int) throws {
    let rate = try #require(FMRate(rawValue: hz))
    let offset = hz == 768000 ? 200000 : -hz/4
    var converter = RadioConverter(hz == 768000 ? .imaginaryFirst : .real)
    let bytes = radioTone(rate: hz)
    var reference = try FMReceiver(stationOffset: offset, deemphasis: .microseconds75, sampleRate: rate)
    let expected = reference.process(try converter.convert(bytes))
    for sizes in [[1, 7, 101, 4093], [19968, 262144]] {
        var receiver = try FMReceiver(stationOffset: offset, deemphasis: .microseconds75, sampleRate: rate)
        var audio: [Float] = []
        var start = 0, index = 0
        while start < bytes.count {
            let end = min(bytes.count, start + sizes[index % sizes.count] * 4)
            audio += receiver.process(try converter.convert(Array(bytes[start..<end])))
            _ = receiver.takeMeasurements()
            start = end
            index += 1
        }
        #expect(audio.count == expected.count)
        #expect(zip(audio, expected).allSatisfy { abs($0 - $1) <= 1e-5 })
    }
}
