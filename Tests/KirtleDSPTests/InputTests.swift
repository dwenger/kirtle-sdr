// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
@testable import KirtleDSP

@Test func T1_byteConversionAndSaturation() throws {
    var bytes = (0...255).flatMap { (value: Int) -> [UInt8] in [UInt8(value), UInt8(255 - value)] }
    bytes += [0, 127, 127, 255, 127, 128]
    var converter = SampleConverter()
    let block = try converter.convert(bytes.span)
    let error = (0..<259).reduce(0.0) { error, index in
        let i = (Double(bytes[2 * index]) - 127.5) / 127.5
        let q = (Double(bytes[2 * index + 1]) - 127.5) / 127.5
        return max(error, abs(Double(block.i[index]) - i), abs(Double(block.q[index]) - q))
    }
    print("T1 maximum error: \(error)")
    #expect(error <= 1e-6)
    #expect(converter.sampleCount == 259)
    #expect(converter.saturatedCount == 4)
}

@Test func T2_filterResponse() {
    for channel in [true, false] {
        let taps = (channel ? FIR.channel : FIR.audio).taps
        let sum = taps.reduce(0.0) { $0 + Double($1) }
        #expect(taps.count == 321)
        #expect(taps.elementsEqual(taps.reversed()))
        #expect(abs(sum - 1) <= 1e-6)
        #expect(abs(Double(taps[160]) - (channel ? 0.1000027 : 0.1416658)) <= 1e-7)
        let rate = channel ? 2_400_000.0 : 240_000.0
        let frequencies = channel
            ? Array(stride(from: 0, through: 1_200_000, by: 100))
                + stride(from: 95_000, through: 105_000, by: 10)
                + stride(from: 135_000, through: 145_000, by: 10)
            : Array(stride(from: 0, through: 120_000, by: 10))
        var pass = 0.0
        var stop = -Double.infinity
        for frequency in frequencies {
            let angle = 2 * Double.pi * Double(frequency) / rate
            var response = Double(taps[160])
            for index in 0..<160 {
                response += 2 * Double(taps[index]) * cos(Double(160 - index) * angle)
            }
            let db = 20 * log10(abs(response))
            if frequency <= (channel ? 100_000 : 15_000) { pass = max(pass, abs(db)) }
            if frequency >= (channel ? 140_000 : 19_000) { stop = max(stop, db) }
        }
        print("T2 channel=\(channel): sum \(sum), center \(taps[160]), pass \(pass) dB, stop \(stop) dB")
        #expect(pass <= 0.002)
        #expect(stop <= -79)
    }
}

@Test func T33_integerPhase() {
    var shifter = FrequencyShift(offset: 1_099_999)
    var error = 0.0
    for start in stride(from: 0, to: 5_000_000, by: 99_991) {
        let count = min(99_991, 5_000_000 - start)
        let output = shifter.process(IQBlock(i: Array(repeating: 1, count: count),
                                             q: Array(repeating: 0, count: count)))
        #expect(output.i.count == count)
        for index in 0..<count {
            let k = ((start + index) * 1_099_999) % 2_400_000
            let angle = -2 * Double.pi * Double(k) / 2_400_000
            error = max(error, abs(Double(output.i[index]) - cos(angle)), abs(Double(output.q[index]) - sin(angle)))
        }
    }
    print("T33 maximum error: \(error)")
    #expect(error <= 1e-6)
}

@Test func T36_filterImpulse() {
    let input: [Float] = [1] + Array(repeating: 0, count: 999)
    for channel in [true, false] {
        for size in [1000, 7] {
            var filter = channel ? FIR.channel : FIR.audio
            let factor = channel ? 10 : 5
            let output = stride(from: 0, to: input.count, by: size).flatMap { start in
                filter.process(Array(input[start..<min(start + size, input.count)]))
            }
            #expect(output.count == 1000 / factor)
            let error = output.enumerated().reduce(Float.zero) { error, sample in
                let index = factor * (sample.offset + 1) - 1
                let expected = index < 321 ? filter.taps[index] : 0
                return max(error, abs(sample.element - expected))
            }
            print("T36 factor \(factor), block \(size): maximum error \(error)")
            #expect(error <= 1e-6)
        }
    }
}
