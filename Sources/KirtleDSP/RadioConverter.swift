// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Accelerate

/// Converts little-endian radio samples and counts overloaded inputs once per sample.
public struct RadioConverter: Sendable {
    public enum Format: Sendable { case real, imaginaryFirst }
    private let format: Format
    public private(set) var saturatedCount = 0

    public init(_ format: Format) { self.format = format }

    public mutating func convert(_ bytes: [UInt8]) throws(SignalFailure) -> IQBlock {
        let stride = format == .real ? 2 : 4
        guard bytes.count.isMultiple(of: stride) else { throw .incompleteSample(byteCount: bytes.count) }
        let count = bytes.count / stride
        guard count > 0 else { return IQBlock(i: [], q: []) }
        var i = Array(repeating: Float.zero, count: count)
        var q = i
        bytes.withUnsafeBytes { raw in
            raw.withMemoryRebound(to: Int16.self) { words in
                guard let first = words.baseAddress else { return }
                if format == .real {
                    vDSP_vflt16(first, 1, &i, 1, vDSP_Length(count))
                } else {
                    vDSP_vflt16(first, 2, &q, 1, vDSP_Length(count))
                    vDSP_vflt16(first + 1, 2, &i, 1, vDSP_Length(count))
                }
            }
        }
        var clipped = 0
        switch format {
        case .real:
            for n in i.indices {
                guard i[n] >= 0 && i[n] <= 4095 else { throw .unexpectedSample }
                if i[n] == 0 || i[n] == 4095 { clipped += 1 }
                i[n] = (i[n] - 2048) / 1024
            }
        case .imaginaryFirst:
            for n in i.indices {
                if i[n] == -32768 || i[n] == 32767 || q[n] == -32768 || q[n] == 32767 { clipped += 1 }
                i[n] /= 32768
                q[n] /= 32768
            }
        }
        saturatedCount += clipped
        return IQBlock(i: i, q: q)
    }
}
