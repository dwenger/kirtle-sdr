// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
@testable import KirtleDSP
import KirtleTestSignals

private let frameSize = 81_920
private let transformSize = 4096

private func tone(_ frequency: Double, count: Int = frameSize) -> IQBlock {
    var i: [Float] = [], q: [Float] = []
    for index in 0..<count {
        let phase = 2 * Double.pi * frequency * Double(index) / 2_400_000
        i.append(Float(0.5 * cos(phase)))
        q.append(Float(0.5 * sin(phase)))
    }
    return IQBlock(i: i, q: q)
}

private func silence(_ count: Int) -> IQBlock {
    let zero = Array(repeating: Float.zero, count: count)
    return IQBlock(i: zero, q: zero)
}

private func noiseFrame() -> IQBlock {
    var random = SignalRandom(seed: 401)
    var i: [Float] = [], q: [Float] = []
    for _ in 0..<frameSize {
        let sample = random.gaussianPair(deviation: 0.1)
        i.append(Float(sample.i))
        q.append(Float(sample.q))
    }
    return IQBlock(i: i, q: q)
}

private func peak(_ frame: SpectrumFrame, bin: Int, level: Float) throws {
    let index = try #require(frame.levels.indices.max { frame.levels[$0] < frame.levels[$1] })
    #expect(frame.levels.count == 4096)
    #expect(index == bin)
    #expect(abs(frame.levels[index] - level) <= 0.05)
    print("T14 sample \(frame.firstSample): bin \(index), peak \(frame.levels[index]) dBFS")
}

@Test func T14_spectrumToneAndPowerAveraging() throws {
    for (frequency, bin) in [(-300_000.0, 1536), (0.0, 2048), (300_000.0, 2560)] {
        var analyzer = try SpectrumAnalyzer()
        let frames = analyzer.process(tone(frequency))
        #expect(frames.count == 1)
        let frame = try #require(frames.first)
        try peak(frame, bin: bin, level: -6.02)
        let neighbors = [frame.levels[bin] - frame.levels[bin - 1], frame.levels[bin] - frame.levels[bin + 1]]
        print("T14 neighbors at \(frequency) Hz: \(neighbors) dB below peak")
        #expect(neighbors.allSatisfy { abs($0 - 6.02) <= 0.05 })
        #expect(SpectrumFrame.frequency(ofBin: bin) == frequency)
    }
    #expect(SpectrumFrame.frequency(ofBin: 0) == -1_200_000)
    #expect(SpectrumFrame.frequency(ofBin: 2047) == -585.9375)
    #expect(SpectrumFrame.frequency(ofBin: 2049) == 585.9375)

    let burst = tone(300_000, count: transformSize)
    for transform in 0..<20 {
        var analyzer = try SpectrumAnalyzer()
        var i = silence(frameSize).i
        var q = i
        let range = transform * transformSize..<(transform + 1) * transformSize
        i.replaceSubrange(range, with: burst.i)
        q.replaceSubrange(range, with: burst.q)
        let frames = analyzer.process(IQBlock(i: i, q: q))
        #expect(frames.count == 1)
        try peak(try #require(frames.first), bin: 2560, level: -19.03)
    }

    let negative = tone(-300_000), zero = silence(frameSize), positive = tone(300_000)
    var analyzer = try SpectrumAnalyzer()
    let frames = analyzer.process(IQBlock(i: negative.i + zero.i + positive.i, q: negative.q + zero.q + positive.q))
    try #require(frames.count == 3)
    #expect(frames.map(\.firstSample) == [0, 81_920, 163_840])
    try peak(frames[0], bin: 1536, level: -6.02)
    #expect(frames[1].levels == Array(repeating: -200, count: 4096))
    try peak(frames[2], bin: 2560, level: -6.02)
}

@Test func T15_spectrumNoisePower() throws {
    var analyzer = try SpectrumAnalyzer()
    let frames = analyzer.process(noiseFrame())
    #expect(frames.count == 1)
    let frame = try #require(frames.first)
    let mean = frame.levels.reduce(0.0) { $0 + pow(10, Double($1) / 10) } / 4096
    let measured = 10 * log10(mean)
    print("T15 mean noise level: \(measured) dBFS")
    #expect(abs(measured + 51.35) <= 0.2)
}

@Test(arguments: [81_919, 81_920, 245_760])
func T16_spectrumSilenceAndFrameCount(count: Int) throws {
    var analyzer = try SpectrumAnalyzer()
    let frames = analyzer.process(silence(count))
    #expect(frames.count == count / 81_920)
    #expect(frames.map(\.firstSample) == (0..<(count / 81_920)).map { $0 * 81_920 })
    #expect(frames.allSatisfy { $0.levels == Array(repeating: -200, count: 4096) })
    print("T16 \(count) samples: \(frames.count) frames at \(frames.map(\.firstSample))")
}

@Test func T41_spectrumMatchesDoubleDFT() throws {
    let block = noiseFrame()
    var analyzer = try SpectrumAnalyzer()
    let frames = analyzer.process(block)
    #expect(frames.count == 1)
    let frame = try #require(frames.first)
    for bin in [0, 1, 700, 2047, 2048, 2049, 3000, 4095] {
        let expected = referenceSpectrum(i: block.i, q: block.q, bin: bin)
        let error = abs(Double(frame.levels[bin]) - expected)
        print("T41 bin \(bin): \(frame.levels[bin]) dBFS, reference \(expected), error \(error) dB")
        #expect(error <= 0.01)
    }
}

private func referenceSpectrum(i: [Float], q: [Float], bin: Int) -> Double {
    let window = (0..<4096).map { 0.5 - 0.5 * cos(2 * Double.pi * Double($0) / 4096) }
    let frequency = Double(bin - 2048) / 4096
    let cosine = window.indices.map { cos(-2 * Double.pi * frequency * Double($0)) }
    let sine = window.indices.map { sin(-2 * Double.pi * frequency * Double($0)) }
    var power = 0.0
    for frame in 0..<20 {
        var real = 0.0, imaginary = 0.0
        for n in window.indices {
            let index = frame * 4096 + n
            let x = Double(i[index]) * window[n]
            let y = Double(q[index]) * window[n]
            real += x * cosine[n] - y * sine[n]
            imaginary += x * sine[n] + y * cosine[n]
        }
        power += real * real + imaginary * imaginary
    }
    let windowSum = window.reduce(0, +)
    return 10 * log10(max(power / (20 * windowSum * windowSum), 1e-20))
}

@Test func T7_spectrumBlockSplits() throws {
    let bytes = fmBytes()
    var single = try SpectrumAnalyzer()
    let expected = single.process(try convert(bytes))
    for blockSize in [2, 9998, 0] {
        var analyzer = try SpectrumAnalyzer()
        var converter = SampleConverter()
        var random = SignalRandom(seed: 113)
        var actual: [SpectrumFrame] = []
        var start = 0
        while start < bytes.count {
            let size = blockSize == 0 ? 2 * Int(random.next() % 5000 + 1) : blockSize
            let end = min(start + size, bytes.count)
            actual += analyzer.process(try converter.convert(bytes[start..<end].span))
            start = end
        }
        #expect(actual.map(\.firstSample) == expected.map(\.firstSample))
        var maximum = Float.zero
        for (actualFrame, expectedFrame) in zip(actual, expected) {
            #expect(actualFrame.levels.count == 4096)
            for (a, e) in zip(actualFrame.levels, expectedFrame.levels) where max(a, e) > -100 {
                maximum = max(maximum, abs(a - e))
            }
        }
        print("T7 spectrum block \(blockSize): \(actual.count) frames, maximum error \(maximum) dB")
        #expect(maximum <= 0.01)
    }
}
