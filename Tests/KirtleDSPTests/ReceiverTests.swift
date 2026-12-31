// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
@testable import KirtleDSP
import KirtleTestSignals

private let sampleRate = 2_400_000
private let settings: [Deemphasis] = [.off, .microseconds50, .microseconds75]

func fmBytes(count: Int = 1_200_000, offset: Int = 300_000, amplitude: Double = 0.5,
             neighbor: Bool = false, noise: Double = 0,
             modulation: (Int, Double) -> Double = { _, time in 0.9 * sin(2 * .pi * 1000 * time) }) -> [UInt8] {
    var signal = TestSignal(offset: offset)
    var other = TestSignal(offset: offset + 200_000)
    var random = SignalRandom(seed: 231)
    var bytes: [UInt8] = []
    bytes.reserveCapacity(2 * count)
    for index in 0..<count {
        let time = Double(index) / Double(sampleRate)
        var sample = signal.fm(amplitude: amplitude, modulation: modulation(index, time))
        if neighbor {
            let added = other.fm(amplitude: 0.5, modulation: 0.9 * sin(2 * .pi * 2500 * time))
            sample.i += added.i
            sample.q += added.q
        }
        if noise != 0 {
            let added = random.gaussianPair(deviation: noise)
            sample.i += added.i
            sample.q += added.q
        }
        bytes.append(TestSignal.byte(sample.i))
        bytes.append(TestSignal.byte(sample.q))
    }
    return bytes
}

func convert(_ bytes: [UInt8]) throws -> IQBlock {
    var converter = SampleConverter()
    return try converter.convert(bytes.span)
}

private func decode(_ bytes: [UInt8], offset: Int = 300_000, setting: Deemphasis = .off)
    throws -> ([Float], FMMeasurements) {
    var receiver = try FMReceiver(stationOffset: offset, deemphasis: setting)
    let output = receiver.process(try convert(bytes))
    return (output, receiver.measurements)
}

func fit(_ audio: [Float], frequency: Double, rate: Double = 48_000) -> (level: Double, sinad: Double) {
    let samples = audio.dropFirst(2400)
    let count = Double(samples.count)
    let angularStep = 2 * Double.pi * frequency / rate
    let sine = samples.indices.map { sin(angularStep * Double($0)) }
    let cosine = samples.indices.map { cos(angularStep * Double($0)) }
    let meanSine = sine.reduce(0, +) / count
    let meanCosine = cosine.reduce(0, +) / count
    let mean = samples.reduce(0.0) { $0 + Double($1) } / count
    var ss = 0.0, cc = 0.0, sc = 0.0, sy = 0.0, cy = 0.0
    for (index, sample) in samples.enumerated() {
        let s = sine[index] - meanSine
        let c = cosine[index] - meanCosine
        let y = Double(sample) - mean
        ss += s * s
        cc += c * c
        sc += s * c
        sy += s * y
        cy += c * y
    }
    let determinant = ss * cc - sc * sc
    let a = (cc * sy - sc * cy) / determinant
    let b = (ss * cy - sc * sy) / determinant
    var tone = 0.0, residual = 0.0
    for (index, sample) in samples.enumerated() {
        let fittedTone = a * (sine[index] - meanSine) + b * (cosine[index] - meanCosine)
        let error = Double(sample) - mean - fittedTone
        tone += fittedTone * fittedTone
        residual += error * error
    }
    return (hypot(a, b), 10 * log10(tone / residual))
}

private func checkTone(_ audio: [Float], frequency: Double, level: Double, minimumSINAD: Double, label: String) {
    let measured = fit(audio, frequency: frequency)
    let error = 20 * log10(measured.level / level)
    print("\(label): level \(measured.level), error \(error) dB, SINAD \(measured.sinad) dB")
    #expect(abs(error) <= 0.1)
    #expect(measured.sinad >= minimumSINAD)
}

@Test(arguments: [0, 300_000, -250_000, 1_000_000], [1000.0, 10_000, 15_000])
func T3_toneLevelAndSINAD(offset: Int, frequency: Double) throws {
    let bytes = fmBytes(offset: offset) { _, t in 0.9 * sin(2 * .pi * frequency * t) }
    let (audio, _) = try decode(bytes, offset: offset)
    checkTone(audio, frequency: frequency, level: 0.9, minimumSINAD: 70, label: "T3 \(offset) Hz / \(frequency) Hz")
}

@Test(arguments: [-10_000.0, 10_000])
func T4_steadyDeviation(frequency: Double) throws {
    let (audio, measurements) = try decode(fmBytes { _, _ in frequency / 75_000 })
    let expected = frequency > 0 ? 0.13333 : -0.13333
    let maximum = audio.dropFirst(2400).reduce(0.0) { max($0, abs(Double($1) - expected)) }
    let carrier = try #require(measurements.carrierOffset)
    let power = try #require(measurements.channelPower)
    print("T4 \(frequency) Hz: maximum audio error \(maximum), carrier \(carrier) Hz, power \(power) dBFS")
    #expect(maximum <= 0.0005)
    #expect(abs(Double(carrier) - frequency) <= 10)
    #expect(abs(power + 6.02) <= 0.05)
}

@Test(arguments: [50.0, 75], [400.0, 1000, 5000, 10_000, 15_000])
func T5_deemphasisResponse(microseconds: Double, frequency: Double) throws {
    let bytes = fmBytes { _, t in 0.3 * sin(2 * .pi * frequency * t) }
    let (audio, _) = try decode(bytes, setting: microseconds == 50 ? .microseconds50 : .microseconds75)
    let measured = 20 * log10(fit(audio, frequency: frequency).level / 0.3)
    let argument = 2 * Double.pi * frequency * microseconds * 1e-6
    let expected = -10 * log10(1 + argument * argument)
    print("T5 \(microseconds) us / \(frequency) Hz: \(measured) dB, expected \(expected) dB")
    #expect(abs(measured - expected) <= 0.25)
}

@Test func T6_leftOnlyStereo() throws {
    let (audio, _) = try decode(fmBytes { _, t in
        TestSignal.multiplex(left: 0.9 * sin(2 * .pi * 1000 * t), right: 0, time: t)
    })
    checkTone(audio, frequency: 1000, level: 0.405, minimumSINAD: 60, label: "T6")
}

@Test(arguments: settings)
func T7_receiverBlockSplits(setting: Deemphasis) throws {
    let bytes = fmBytes()
    let (expected, measurements) = try decode(bytes, setting: setting)
    for blockSize in [2, 9998, 0] {
        var receiver = try FMReceiver(stationOffset: 300_000, deemphasis: setting)
        var converter = SampleConverter()
        var random = SignalRandom(seed: 113)
        var audio: [Float] = []
        var start = 0
        while start < bytes.count {
            let size = blockSize == 0 ? 2 * Int(random.next() % 5000 + 1) : blockSize
            let end = min(start + size, bytes.count)
            audio += receiver.process(try converter.convert(bytes[start..<end].span))
            start = end
        }
        #expect(audio.count == expected.count)
        let error = maximumError(audio, expected.map(Double.init))
        let power = abs(try #require(receiver.measurements.channelPower) - #require(measurements.channelPower))
        let carrier = abs(try #require(receiver.measurements.carrierOffset) - #require(measurements.carrierOffset))
        print("T7 \(setting) / \(blockSize) bytes: audio error \(error), power \(power) dB, carrier \(carrier) Hz")
        #expect(error <= 1e-5)
        #expect(power <= 0.001)
        #expect(carrier <= 0.1)
    }
}

@Test func T8_differenceChannelRejection() throws {
    let (audio, _) = try decode(fmBytes { _, t in
        let left = 0.9 * sin(2 * .pi * 3000 * t)
        return TestSignal.multiplex(left: left, right: -left, time: t)
    })
    let steady = audio.dropFirst(2400)
    let power = steady.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(steady.count)
    let db = 10 * log10(power)
    print("T8 RMS: \(db) dB")
    #expect(db <= -70)
}

@Test func T9_strongerAdjacentStation() throws {
    let (audio, _) = try decode(fmBytes(amplitude: 0.05, neighbor: true))
    checkTone(audio, frequency: 1000, level: 0.9, minimumSINAD: 50, label: "T9")
}

@Test(arguments: [20.0, 30])
func T10_noiseAndSINAD(carrierToNoise: Double) throws {
    let ratio = pow(10, carrierToNoise / 10)
    let (audio, _) = try decode(fmBytes(amplitude: 0.25, noise: 0.25 * sqrt(2_400_000 / (2 * 200_000 * ratio))))
    let taps = referenceTaps(rate: 240_000, cutoff: 17_000)
    var integral = 0.0
    for frequency in stride(from: 0.5, to: 24_000, by: 1) {
        let angle = 2 * Double.pi * frequency / 240_000
        var response = taps[160]
        for tap in 0..<160 { response += 2 * taps[tap] * cos(Double(tap - 160) * angle) }
        integral += frequency * frequency * response * response
    }
    let expected = 10 * log10(pow(0.9 * 75_000, 2) / 2 / (integral / (ratio * 200_000)))
    let measured = fit(audio, frequency: 1000).sinad
    print("T10 \(carrierToNoise) dB: SINAD \(measured) dB, theory \(expected) dB")
    #expect(abs(measured - expected) <= 1)
}

@Test func T11_unmodulatedStartup() throws {
    let (audio, _) = try decode(fmBytes { _, _ in 0 })
    let maximum = audio.reduce(Float.zero) { max($0, abs($1)) }
    print("T11 maximum absolute value: \(maximum)")
    #expect(maximum <= 0.001)
}

@Test func T12_silenceAndEmptyBlock() throws {
    let centered = try convert(Array(repeating: 127, count: 2_400_000))
    let zeros = Array(repeating: Float.zero, count: 1_200_000)
    for block in [centered, IQBlock(i: zeros, q: zeros)] {
        var receiver = try FMReceiver(stationOffset: 0, deemphasis: .off)
        #expect(receiver.process(IQBlock(i: [], q: [])).isEmpty)
        let audio = receiver.process(block)
        let maximum = audio.reduce(Float.zero) { max($0, abs($1)) }
        let power = try #require(receiver.measurements.channelPower)
        #expect(audio.allSatisfy { $0.isFinite })
        #expect(power.isFinite)
        #expect(maximum <= 1e-6)
        if block == centered {
            #expect(try #require(receiver.measurements.carrierOffset).isFinite)
        } else {
            #expect(power == -200)
            #expect(receiver.measurements.carrierOffset == nil)
        }
        let measurements = receiver.measurements
        #expect(receiver.process(IQBlock(i: [], q: [])).isEmpty)
        #expect(receiver.measurements == measurements)
        print("T12: maximum audio \(maximum), power \(power) dBFS, carrier \(String(describing: measurements.carrierOffset))")
    }
}

@Test(arguments: [0, 1, 49, 50, 51, 99, 339, 340])
func T13_audioCountsAndMeasurementThreshold(count: Int) throws {
    let bytes = fmBytes(count: count)
    let block = try convert(bytes)
    let (whole, expected) = try decode(bytes)
    #expect(whole.count == count / 50)
    var receiver = try FMReceiver(stationOffset: 300_000, deemphasis: .off)
    var audio: [Float] = []
    for index in 0..<count {
        #expect(receiver.process(IQBlock(i: [], q: [])).isEmpty)
        audio += receiver.process(IQBlock(i: [block.i[index]], q: [block.q[index]]))
        #expect(audio.count == (index + 1) / 50)
        if index < 339 {
            #expect(receiver.measurements.channelPower == nil)
            #expect(receiver.measurements.carrierOffset == nil)
        }
    }
    #expect(audio.count == count / 50)
    #expect(maximumError(audio, whole.map(Double.init)) <= 1e-5)
    for measurements in [expected, receiver.measurements] {
        #expect((measurements.channelPower != nil) == (count == 340))
        #expect((measurements.carrierOffset != nil) == (count == 340))
    }
    print("T13 \(count) inputs: \(audio.count) outputs, measured \(expected.channelPower != nil)")
}

@Test func T17_inputFailures() throws {
    for offset in [-1_100_001, 1_100_001] {
        do {
            _ = try FMReceiver(stationOffset: offset, deemphasis: .off)
            Issue.record("Out-of-range offset was accepted")
        } catch {
            #expect(error == .offsetOutOfRange(offset))
        }
    }
    for offset in [-1_100_000, 1_100_000] { _ = try FMReceiver(stationOffset: offset, deemphasis: .off) }
    var converter = SampleConverter()
    _ = try converter.convert([0, 127, 127, 127 as UInt8].span)
    let odd: [UInt8] = [255, 0, 255]
    do {
        _ = try converter.convert(odd.span)
        Issue.record("Odd byte count was accepted")
    } catch {
        #expect(error == .incompleteSample(byteCount: 3))
    }
    #expect(converter.sampleCount == 2)
    #expect(converter.saturatedCount == 1)
}

@Test func T28_runningMeasurements() throws {
    let change = 720_000
    var generator = TestSignal(offset: 300_000)
    var input: [UInt8] = []
    input.reserveCapacity(2_400_000)
    for n in 0..<1_200_000 {
        let sample = generator.fm(amplitude: n < change ? 0.5 : 0.25,
                                  modulation: (n < change ? 10_000 : -4000) / 75_000.0)
        input.append(TestSignal.byte(sample.i))
        input.append(TestSignal.byte(sample.q))
    }
    let block = try convert(input)
    for size in [1_200_000, 100_001] {
        var receiver = try FMReceiver(stationOffset: 300_000, deemphasis: .off)
        for (range, power, carrier) in [(0..<change, -6.02, 10_000.0), (change..<1_200_000, -7.57, 4400.0)] {
            for start in stride(from: range.lowerBound, to: range.upperBound, by: size) {
                let end = min(start + size, range.upperBound)
                _ = receiver.process(IQBlock(i: Array(block.i[start..<end]), q: Array(block.q[start..<end])))
            }
            let measuredPower = try #require(receiver.measurements.channelPower)
            let measuredCarrier = try #require(receiver.measurements.carrierOffset)
            print("T28 block \(size) through \(range.upperBound): \(measuredPower) dBFS, \(measuredCarrier) Hz")
            #expect(abs(Double(measuredPower) - power) <= 0.05)
            #expect(abs(Double(measuredCarrier) - carrier) <= 20)
        }
    }

    var steady = TestSignal(offset: 0)
    var i: [Float] = [], q: [Float] = []
    for _ in 0..<12_000 {
        let sample = steady.fm(amplitude: 0.5, modulation: 10_000 / 75_000.0)
        i.append(Float(sample.i))
        q.append(Float(sample.q))
    }
    let zeros = Array(repeating: Float.zero, count: 24_000)
    var receiver = try FMReceiver(stationOffset: 0, deemphasis: .off)
    _ = receiver.process(IQBlock(i: i, q: q))
    _ = receiver.process(IQBlock(i: zeros, q: zeros))
    let reference = referenceReceiver(i: (i + zeros).map(Double.init), q: (q + zeros).map(Double.init),
                                      offset: 0, timeConstant: 0)
    let expected = reference.carrier
    let measured = try #require(receiver.measurements.carrierOffset)
    print("T28 with silence: \(measured) Hz, reference \(expected) Hz, nonzero-only \(reference.nonzeroCarrier) Hz")
    #expect(abs(Double(measured) - expected) <= 20)
    #expect(abs(reference.nonzeroCarrier - expected) > 1000)
}

@Test func T35_demodulatorAngles() {
    let products: [(Float, Float, Float)] = [
        (1, 0, 0), (0, 1, 0.8), (0, -1, -0.8), (-1, 0, 1.6), (-1, -0.0, 1.6),
        (0, 0, 0), (-0.0, 0, 0), (0, -0.0, 0), (-0.0, -0.0, 0),
    ]
    let error = products.reduce(Float.zero) { error, product in
        max(error, abs(demodulatedAngle(real: product.0, imaginary: product.1) - product.2))
    }
    print("T35 maximum error: \(error)")
    #expect(error <= 1e-6)
}

@Test(arguments: [0.0, 50e-6, 75e-6])
func T37_receiverMatchesDoubleReference(timeConstant: Double) throws {
    let bytes = fmBytes(count: 120_000, offset: -250_000)
    let i = stride(from: 0, to: bytes.count, by: 2).map { (Double(bytes[$0]) - 127.5) / 127.5 }
    let q = stride(from: 1, to: bytes.count, by: 2).map { (Double(bytes[$0]) - 127.5) / 127.5 }
    let reference = referenceReceiver(i: i, q: q, offset: -250_000, timeConstant: timeConstant)
    let setting: Deemphasis = timeConstant == 0 ? .off : (timeConstant == 50e-6 ? .microseconds50 : .microseconds75)
    let (actual, _) = try decode(bytes, offset: -250_000, setting: setting)
    #expect(actual.count == 2400)
    #expect(reference.audio.count == 2400)
    let error = maximumError(actual, reference.audio)
    print("T37 \(setting): maximum audio error \(error)")
    #expect(error <= 1e-5)
}

func maximumError(_ actual: [Float], _ expected: [Double]) -> Double {
    zip(actual, expected).reduce(0.0) { max($0, abs(Double($1.0) - $1.1)) }
}
