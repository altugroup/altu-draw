// SPDX-License-Identifier: AGPL-3.0-or-later

/// CRC-32 as in zlib, PNG and gzip (polynomial 0xEDB88320, reflected).
/// Mirrors web/src/app/_lib/codec/crc32.ts.

private let TABLE: [UInt32] = (0..<256).map { n -> UInt32 in
    var c = UInt32(n)
    for _ in 0..<8 { c = c & 1 != 0 ? 0xedb8_8320 ^ (c >> 1) : c >> 1 }
    return c
}

public func crc32(_ bytes: [UInt8], start: Int = 0, end: Int? = nil) -> UInt32 {
    var c: UInt32 = 0xffff_ffff
    let stop = end ?? bytes.count
    bytes.withUnsafeBufferPointer { buffer in
        TABLE.withUnsafeBufferPointer { table in
            var i = start
            while i < stop {
                c = table[Int((c ^ UInt32(buffer[i])) & 0xff)] ^ (c >> 8)
                i += 1
            }
        }
    }
    return c ^ 0xffff_ffff
}
