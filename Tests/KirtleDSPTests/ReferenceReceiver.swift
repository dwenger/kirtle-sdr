// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

func referenceTaps(rate: Double, cutoff: Double) -> [Double] {
    func i0(_ value: Double) -> Double {
        var term = 1.0, sum = 1.0, n = 1.0
        while term >= 1e-17 * sum {
            term *= value * value / (4 * n * n)
            sum += term
            n += 1
        }
        return sum
    }
    let beta = 7.85726
    let denominator = i0(beta)
    let weights = (0..<321).map { n -> Double in
        let distance = Double(n - 160)
        let angle = Double.pi * 2 * cutoff * distance / rate
        let sinc = angle == 0 ? 1 : sin(angle) / angle
        let position = distance / 160
        return sinc * i0(beta * sqrt(1 - position * position)) / denominator
    }
    let total = weights.reduce(0, +)
    return weights.map { $0 / total }
}

func referenceReceiver(i: [Double], q: [Double], offset: Int, timeConstant: Double)
    -> (audio: [Double], carrier: Double, nonzeroCarrier: Double) {
    func decimate(_ samples: [Double], _ taps: [Double], factor: Int) -> [Double] {
        (0..<(samples.count / factor)).map { m in
            let end = factor * m + factor - 1
            var value = 0.0
            for k in 0...min(end, taps.count - 1) { value += taps[k] * samples[end - k] }
            return value
        }
    }

    var shiftedI = i, shiftedQ = q
    for n in i.indices {
        let k = (n * offset) % 2_400_000
        let angle = -2 * Double.pi * Double(k) / 2_400_000
        shiftedI[n] = i[n] * cos(angle) - q[n] * sin(angle)
        shiftedQ[n] = i[n] * sin(angle) + q[n] * cos(angle)
    }
    let channel = referenceTaps(rate: 2_400_000, cutoff: 120_000)
    let real = decimate(shiftedI, channel, factor: 10)
    let imaginary = decimate(shiftedQ, channel, factor: 10)
    var demodulated = Array(repeating: 0.0, count: real.count)
    var nonzero = 0
    for m in real.indices.dropFirst(33) {
        let x = real[m] * real[m - 1] + imaginary[m] * imaginary[m - 1]
        let y = imaginary[m] * real[m - 1] - real[m] * imaginary[m - 1]
        if x != 0 || y != 0 {
            let angle = x < 0 && y == 0 ? Double.pi : atan2(y, x)
            demodulated[m] = angle * 240_000 / (2 * Double.pi * 75_000)
            nonzero += 1
        }
    }
    let deviation = demodulated.reduce(0, +) * 75_000
    let k = 2 * 240_000 * timeConstant
    var filtered = demodulated
    if timeConstant != 0 {
        for m in filtered.indices.dropFirst() {
            filtered[m] = (demodulated[m] + demodulated[m - 1] + (k - 1) * filtered[m - 1]) / (1 + k)
        }
    }
    return (decimate(filtered, referenceTaps(rate: 240_000, cutoff: 17_000), factor: 5),
            deviation / Double(real.count - 33), deviation / Double(nonzero))
}
