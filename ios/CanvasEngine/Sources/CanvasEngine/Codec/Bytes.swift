// SPDX-License-Identifier: AGPL-3.0-or-later

/// The primitives of the binary format (spec/board-format.md §2): bytes,
/// varints, zigzag integers and 64-bit floats.
/// Mirrors web/src/app/_lib/codec/bytes.ts. Where TypeScript holds every
/// integer in a double below 2^53, Swift uses Int64/UInt64 and checks the
/// same limits explicitly.

/// Largest value a varint may hold: 2^53 − 1.
public let MAX_VARINT: UInt64 = 9_007_199_254_740_991
/// Zigzag integers lie in −2^52 … 2^52 − 1.
public let MIN_ZIGZAG: Int64 = -4_503_599_627_370_496
public let MAX_ZIGZAG: Int64 = 4_503_599_627_370_495

private let HEX_DIGITS: [UInt8] = Array("0123456789abcdef".utf8)

public func toHex<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 {
    var out: [UInt8] = []
    out.reserveCapacity(bytes.underestimatedCount * 2)
    for byte in bytes {
        out.append(HEX_DIGITS[Int(byte >> 4)])
        out.append(HEX_DIGITS[Int(byte & 15)])
    }
    return String(decoding: out, as: UTF8.self)
}

/// Lower-case hex of even length → bytes; nil when it is not that.
public func fromHex(_ hex: String) -> [UInt8]? {
    let digits = Array(hex.utf8)
    if digits.count % 2 != 0 { return nil }
    func nibble(_ c: UInt8) -> UInt8? {
        switch c {
        case 48...57: return c - 48
        case 97...102: return c - 87
        default: return nil
        }
    }
    var out = [UInt8](repeating: 0, count: digits.count / 2)
    for i in 0..<out.count {
        guard let hi = nibble(digits[2 * i]), let lo = nibble(digits[2 * i + 1]) else { return nil }
        out[i] = hi << 4 | lo
    }
    return out
}

public func bytesEqual(_ a: [UInt8], _ b: [UInt8]) -> Bool { a == b }

public struct Writer {
    public private(set) var buffer: [UInt8] = []

    public init() { buffer.reserveCapacity(256) }

    public var length: Int { buffer.count }

    public mutating func u8(_ value: UInt8) { buffer.append(value) }

    public mutating func bytes<S: Sequence>(_ value: S) where S.Element == UInt8 {
        buffer.append(contentsOf: value)
    }

    /// Unsigned LEB128, shortest form. `value` is an integer in 0 … 2^53 − 1.
    public mutating func varint(_ value: UInt64) throws {
        if value > MAX_VARINT { throw fail(.model, "varint out of range: \(value)") }
        var rest = value
        while rest >= 128 {
            buffer.append(UInt8(rest & 127) | 128)
            rest >>= 7
        }
        buffer.append(UInt8(rest))
    }

    public mutating func varint(_ value: Int) throws {
        if value < 0 { throw fail(.model, "varint out of range: \(value)") }
        try varint(UInt64(value))
    }

    public mutating func varint(_ value: Int64) throws {
        if value < 0 { throw fail(.model, "varint out of range: \(value)") }
        try varint(UInt64(value))
    }

    /// A signed integer in −2^52 … 2^52 − 1 as varint(2n) or varint(−2n − 1).
    public mutating func zigzag(_ value: Int64) throws {
        if value < MIN_ZIGZAG || value > MAX_ZIGZAG { throw fail(.model, "zigzag out of range: \(value)") }
        try varint(value >= 0 ? UInt64(2 * value) : UInt64(-2 * value - 1))
    }

    public mutating func u32(_ value: UInt32) {
        buffer.append(UInt8(truncatingIfNeeded: value))
        buffer.append(UInt8(truncatingIfNeeded: value >> 8))
        buffer.append(UInt8(truncatingIfNeeded: value >> 16))
        buffer.append(UInt8(truncatingIfNeeded: value >> 24))
    }

    /// IEEE-754 binary64, little-endian. Finite only; −0 is written as +0.
    public mutating func f64(_ value: Double) throws {
        if !value.isFinite { throw fail(.model, "not a finite number: \(value)") }
        var bits = (value == 0 ? 0.0 : value).bitPattern
        for _ in 0..<8 {
            buffer.append(UInt8(truncatingIfNeeded: bits))
            bits >>= 8
        }
    }

    public func finish() -> [UInt8] { buffer }
}

public struct Reader {
    private let data: [UInt8]
    private let end: Int
    public private(set) var pos: Int

    public init(_ data: [UInt8], start: Int = 0, end: Int? = nil) {
        self.data = data
        self.pos = start
        self.end = end ?? data.count
    }

    public var remaining: Int { end - pos }

    private func need(_ count: Int) throws {
        if count > end - pos { throw fail(.truncated, "need \(count) bytes, \(end - pos) left") }
    }

    public mutating func u8() throws -> UInt8 {
        try need(1)
        let value = data[pos]
        pos += 1
        return value
    }

    /// A copy of the next `count` bytes.
    public mutating func bytes(_ count: Int) throws -> [UInt8] {
        try need(count)
        let value = Array(data[pos..<pos + count])
        pos += count
        return value
    }

    /// A reader over the next `count` bytes; this reader skips past them.
    public mutating func sub(_ count: Int) throws -> Reader {
        try need(count)
        let reader = Reader(data, start: pos, end: pos + count)
        pos += count
        return reader
    }

    public mutating func varint() throws -> UInt64 {
        var value: UInt64 = 0
        var shift: UInt64 = 0
        for i in 0..<8 {
            let byte = try u8()
            // At most 8 × 7 = 56 bits: cannot overflow a UInt64.
            value += UInt64(byte & 127) << shift
            if byte < 128 {
                if byte == 0 && i > 0 { throw fail(.canonical, "varint is not in its shortest form") }
                if value > MAX_VARINT { throw fail(.value, "varint over 2^53 - 1") }
                return value
            }
            shift += 7
        }
        throw fail(.value, "varint longer than 8 bytes")
    }

    /// A varint as an `Int` (always fits: at most 2^53 − 1).
    public mutating func varintInt() throws -> Int { Int(try varint()) }

    public mutating func zigzag() throws -> Int64 {
        let value = try varint()
        return value % 2 == 0 ? Int64(value / 2) : -Int64((value + 1) / 2)
    }

    public mutating func u32() throws -> UInt32 {
        try need(4)
        let value = UInt32(data[pos]) | UInt32(data[pos + 1]) << 8 | UInt32(data[pos + 2]) << 16 | UInt32(data[pos + 3]) << 24
        pos += 4
        return value
    }

    public mutating func f64() throws -> Double {
        try need(8)
        var bits: UInt64 = 0
        for i in (0..<8).reversed() { bits = bits << 8 | UInt64(data[pos + i]) }
        pos += 8
        let value = Double(bitPattern: bits)
        if !value.isFinite { throw fail(.value, "float is not finite") }
        if value == 0 && value.sign == .minus { throw fail(.canonical, "float is negative zero") }
        return value
    }
}

/// `a < b` as JavaScript compares strings: by UTF-16 code unit. Swift's own
/// `<` compares by Unicode canonical ordering, which differs outside ASCII.
public func utf16Less(_ a: String, _ b: String) -> Bool {
    a.utf16.lexicographicallyPrecedes(b.utf16)
}

/// −1, 0 or 1 by UTF-16 code unit (the `compare` helper of the TypeScript).
public func utf16Compare(_ a: String, _ b: String) -> Int {
    utf16Less(a, b) ? -1 : utf16Less(b, a) ? 1 : 0
}
