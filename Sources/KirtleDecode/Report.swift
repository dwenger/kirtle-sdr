// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.


import Foundation
import KirtleDSP

struct SpectrumPeak {
    let frequency: Double
    let level: Double
    let frames: Int
}

struct SpectrumAverage {
    private var sums = [Double](repeating: 0, count: 4096)
    private var count = 0

    mutating func add(_ levels: [Float]) {
        for bin in sums.indices {
            sums[bin] += pow(10, Double(levels[bin]) / 10)
        }
        count += 1
    }

    var peak: SpectrumPeak? {
        guard count > 0 else { return nil }
        var strongest = 0
        for bin in sums.indices.dropFirst() where sums[bin] > sums[strongest] {
            strongest = bin
        }
        return SpectrumPeak(frequency: SpectrumFrame.frequency(ofBin: strongest),
                            level: 10 * log10(sums[strongest] / Double(count)), frames: count)
    }
}

struct DecodeReport {
    let name: String
    let samples: Int
    let frames: Int
    let limited: Int
    var channel: Float?
    var carrier: Float?
    let saturated: Int
    let spectrum: SpectrumPeak?

    var seconds: Double { Double(samples) / 2_400_000 }
}

func displayFileName(_ url: URL) -> String {
    String(url.lastPathComponent.unicodeScalars.map {
        CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) ? "?" : Character($0)
    })
}

func decodeWarnings(samples: Int, saturated: Int, carrier: Float?, odd: Bool) -> [LocalizedStringResource] {
    var warnings: [LocalizedStringResource] = []
    if saturated > samples / 1000 { warnings.append(.overloaded) }
    if let carrier, abs(carrier) > 10_000 { warnings.append(.offsetWarning) }
    if odd { warnings.append(.oddByte) }
    return warnings
}

func recordingSpeed(seconds: Double, elapsed: Duration) -> Double {
    let (whole, fractional) = elapsed.components
    let time = Double(whole) + Double(fractional) / 1e18
    return time > 0 ? seconds / time : 0
}

private func integer(_ value: Int) -> String {
    value.formatted(.number.locale(Locale(identifier: "en_US")))
}

func decimal(_ value: Double, places: Int = 1) -> String {
    let factor = places == 1 ? 10.0 : 100.0
    let rounded = (value * factor).rounded() / factor
    return (rounded == 0 ? 0 : rounded).formatted(
        .number.precision(.fractionLength(places)).locale(Locale(identifier: "en_US"))
    )
}

private func signedFrequency(_ value: Double) -> String {
    let rounded = Int(value.rounded())
    return rounded < 0 ? integer(rounded) : "+" + integer(rounded)
}

func localized(_ resource: LocalizedStringResource, region: Locale) -> String {
    var resource = resource
    resource.locale = region
    return String(localized: resource)
}

func formatReport(_ report: DecodeReport, speed: Double, region: Locale) -> String {
    let spectrum: LocalizedStringResource
    if let peak = report.spectrum {
        spectrum = .spectrumValue(signedFrequency(peak.frequency), decimal(peak.level), integer(peak.frames))
    } else {
        spectrum = .spectrumMissing
    }
    let fields: [LocalizedStringResource] = [
        .readReport(decimal(report.seconds), integer(report.samples)),
        .wroteWAV(report.name, decimal(Double(report.frames) / 48_000), integer(report.limited)),
        report.channel.map { .channelValue(decimal(Double($0))) } ?? .channelMissing,
        report.carrier.map { .carrierValue(signedFrequency(Double($0))) } ?? .carrierMissing,
        .overloadValue(decimal(100 * Double(report.saturated) / Double(report.samples), places: 2)),
        spectrum,
        .speedValue(decimal(speed))
    ]
    return fields.map { localized($0, region: region) }.joined(separator: "\n")
}

func pcm16(_ samples: [Float], limited: inout Int) -> [Int16] {
    samples.map { sample in
        if sample < -1 || sample > 1 { limited += 1 }
        return Int16((min(max(sample, -1), 1) * 32767).rounded())
    }
}
