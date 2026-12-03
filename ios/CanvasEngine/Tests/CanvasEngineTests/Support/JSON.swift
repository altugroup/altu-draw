// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// A JSON value, for reading the shared fixture files. Numbers are parsed
/// with Swift's correctly rounded `Double(String)`, so every double in a
/// vector file is the double the TypeScript side wrote.
indirect enum JSON: Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSON])
    case object([String: JSON])

    struct ParseError: Error, CustomStringConvertible {
        let description: String
    }

    struct AccessError: Error, CustomStringConvertible {
        let description: String
    }

    // ── Parsing ────────────────────────────────────────────────────────

    static func parse(_ data: Data) throws -> JSON {
        try data.withUnsafeBytes { raw -> JSON in
            var parser = Parser(bytes: raw.bindMemory(to: UInt8.self))
            parser.skipSpace()
            let value = try parser.value()
            parser.skipSpace()
            if parser.i != parser.bytes.count { throw ParseError(description: "trailing characters at \(parser.i)") }
            return value
        }
    }

    static func parse(_ text: String) throws -> JSON { try parse(Data(text.utf8)) }

    private struct Parser {
        let bytes: UnsafeBufferPointer<UInt8>
        var i = 0

        mutating func skipSpace() {
            while i < bytes.count, bytes[i] == 0x20 || bytes[i] == 0x0a || bytes[i] == 0x0d || bytes[i] == 0x09 { i += 1 }
        }

        mutating func expect(_ literal: StaticString) throws {
            let n = literal.utf8CodeUnitCount
            guard i + n <= bytes.count, memcmp(bytes.baseAddress! + i, literal.utf8Start, n) == 0 else {
                throw ParseError(description: "unexpected token at \(i)")
            }
            i += n
        }

        mutating func value() throws -> JSON {
            guard i < bytes.count else { throw ParseError(description: "unexpected end") }
            switch bytes[i] {
            case UInt8(ascii: "{"):
                i += 1
                var object: [String: JSON] = [:]
                skipSpace()
                if i < bytes.count, bytes[i] == UInt8(ascii: "}") {
                    i += 1
                    return .object(object)
                }
                while true {
                    skipSpace()
                    let key = try string()
                    skipSpace()
                    try expect(":")
                    skipSpace()
                    object[key] = try value()
                    skipSpace()
                    guard i < bytes.count else { throw ParseError(description: "unexpected end") }
                    if bytes[i] == UInt8(ascii: ",") {
                        i += 1
                        continue
                    }
                    try expect("}")
                    return .object(object)
                }
            case UInt8(ascii: "["):
                i += 1
                var array: [JSON] = []
                skipSpace()
                if i < bytes.count, bytes[i] == UInt8(ascii: "]") {
                    i += 1
                    return .array(array)
                }
                while true {
                    skipSpace()
                    array.append(try value())
                    skipSpace()
                    guard i < bytes.count else { throw ParseError(description: "unexpected end") }
                    if bytes[i] == UInt8(ascii: ",") {
                        i += 1
                        continue
                    }
                    try expect("]")
                    return .array(array)
                }
            case UInt8(ascii: "\""):
                return .string(try string())
            case UInt8(ascii: "t"):
                try expect("true")
                return .bool(true)
            case UInt8(ascii: "f"):
                try expect("false")
                return .bool(false)
            case UInt8(ascii: "n"):
                try expect("null")
                return .null
            default:
                let start = i
                while i < bytes.count {
                    let c = bytes[i]
                    if (c >= 0x30 && c <= 0x39) || c == 0x2d || c == 0x2b || c == 0x2e || c == 0x65 || c == 0x45 { i += 1 } else { break }
                }
                let text = String(decoding: UnsafeBufferPointer(rebasing: bytes[start..<i]), as: UTF8.self)
                guard let number = Double(text) else { throw ParseError(description: "bad number '\(text)' at \(start)") }
                return .number(number)
            }
        }

        mutating func hex4() throws -> UInt16 {
            guard i + 4 <= bytes.count,
                  let unit = UInt16(String(decoding: UnsafeBufferPointer(rebasing: bytes[i..<i + 4]), as: UTF8.self), radix: 16)
            else { throw ParseError(description: "bad \\u escape at \(i)") }
            i += 4
            return unit
        }

        mutating func string() throws -> String {
            try expect("\"")
            var units: [UInt8] = []
            while true {
                guard i < bytes.count else { throw ParseError(description: "unterminated string") }
                let c = bytes[i]
                i += 1
                if c == UInt8(ascii: "\"") { break }
                if c != UInt8(ascii: "\\") {
                    units.append(c)
                    continue
                }
                guard i < bytes.count else { throw ParseError(description: "unterminated escape") }
                let e = bytes[i]
                i += 1
                switch e {
                case UInt8(ascii: "n"): units.append(0x0a)
                case UInt8(ascii: "t"): units.append(0x09)
                case UInt8(ascii: "r"): units.append(0x0d)
                case UInt8(ascii: "b"): units.append(0x08)
                case UInt8(ascii: "f"): units.append(0x0c)
                case UInt8(ascii: "u"):
                    var utf16: [UInt16] = [try hex4()]
                    // A high surrogate followed by an escaped low surrogate is one scalar.
                    if utf16[0] >= 0xd800, utf16[0] < 0xdc00, i + 1 < bytes.count, bytes[i] == UInt8(ascii: "\\"), bytes[i + 1] == UInt8(ascii: "u") {
                        let save = i
                        i += 2
                        let low = try hex4()
                        if low >= 0xdc00, low < 0xe000 { utf16.append(low) } else { i = save }
                    }
                    // A lone surrogate becomes U+FFFD, as TextEncoder would write it.
                    units.append(contentsOf: Array(String(decoding: utf16, as: UTF16.self).utf8))
                default: units.append(e)
                }
            }
            return String(decoding: units, as: UTF8.self)
        }
    }

    // ── Access ─────────────────────────────────────────────────────────

    subscript(key: String) -> JSON? {
        if case .object(let object) = self { return object[key] }
        return nil
    }

    func get(_ key: String) throws -> JSON {
        guard let value = self[key] else { throw AccessError(description: "missing key '\(key)'") }
        return value
    }

    /// A number; `{"$num": "NaN" | "Infinity" | "-Infinity"}` is one too.
    func double() throws -> Double {
        switch self {
        case .number(let value): return value
        case .object(let object):
            if object.count == 1, case .string(let name)? = object["$num"] {
                return name == "NaN" ? .nan : name == "Infinity" ? .infinity : -.infinity
            }
        default: break
        }
        throw AccessError(description: "not a number: \(self.text)")
    }

    func int() throws -> Int {
        let value = try double()
        guard value == value.rounded(.towardZero), abs(value) < 9.3e18 else { throw AccessError(description: "not an integer: \(value)") }
        return Int(value)
    }

    func string() throws -> String {
        guard case .string(let value) = self else { throw AccessError(description: "not a string: \(self.text)") }
        return value
    }

    func bool() throws -> Bool {
        guard case .bool(let value) = self else { throw AccessError(description: "not a boolean: \(self.text)") }
        return value
    }

    func array() throws -> [JSON] {
        guard case .array(let value) = self else { throw AccessError(description: "not an array: \(self.text)") }
        return value
    }

    func object() throws -> [String: JSON] {
        guard case .object(let value) = self else { throw AccessError(description: "not an object: \(self.text)") }
        return value
    }

    var isNull: Bool { self == .null }

    func num(_ key: String) throws -> Double { try get(key).double() }
    func str(_ key: String) throws -> String { try get(key).string() }
    func flag(_ key: String) throws -> Bool { try get(key).bool() }
    func list(_ key: String) throws -> [JSON] { try get(key).array() }

    // ── Building (the vectors' JSON form, harness.ts `toJson`) ─────────

    /// A number as the vector files write it: non-finite as `{"$num": …}`,
    /// −0 as 0.
    static func out(_ value: Double) -> JSON {
        if value.isNaN { return .object(["$num": .string("NaN")]) }
        if value == .infinity { return .object(["$num": .string("Infinity")]) }
        if value == -.infinity { return .object(["$num": .string("-Infinity")]) }
        return .number(value == 0 ? 0 : value)
    }

    static func out(_ value: Int) -> JSON { .number(Double(value)) }
    static func out(_ value: String) -> JSON { .string(value) }
    static func out(_ value: Bool) -> JSON { .bool(value) }

    /// Compact text, keys sorted (for messages).
    var text: String {
        switch self {
        case .null: return "null"
        case .bool(let value): return value ? "true" : "false"
        case .number(let value): return value == value.rounded() && abs(value) < 1e15 ? String(Int64(value)) : "\(value)"
        case .string(let value): return "\"\(value)\""
        case .array(let value): return "[" + value.map(\.text).joined(separator: ",") + "]"
        case .object(let value): return "{" + value.keys.sorted().map { "\"\($0)\":\(value[$0]!.text)" }.joined(separator: ",") + "}"
        }
    }

    var shortText: String {
        let full = text
        return full.count > 300 ? String(full.prefix(300)) + "…" : full
    }
}

extension JSON: ExpressibleByDictionaryLiteral, ExpressibleByArrayLiteral, ExpressibleByStringLiteral, ExpressibleByBooleanLiteral,
    ExpressibleByFloatLiteral, ExpressibleByIntegerLiteral, ExpressibleByNilLiteral {
    init(dictionaryLiteral elements: (String, JSON)...) {
        self = .object(Dictionary(elements, uniquingKeysWith: { $1 }))
    }

    init(arrayLiteral elements: JSON...) { self = .array(elements) }
    init(stringLiteral value: String) { self = .string(value) }
    init(booleanLiteral value: Bool) { self = .bool(value) }
    init(floatLiteral value: Double) { self = JSON.out(value) }
    init(integerLiteral value: Int) { self = .number(Double(value)) }
    init(nilLiteral: ()) { self = .null }
}

// ── Comparison (harness.ts `mismatch`) ─────────────────────────────────

struct Tolerance {
    var abs: Double
    var rel: Double

    static let exact = Tolerance(abs: 0, rel: 0)
    /// |actual − expected| ≤ abs + rel × |expected|.
    static let standard = Tolerance(abs: 1e-9, rel: 1e-9)
}

/// Compare two values in JSON form. Returns nil when they match, or a
/// description of the first difference. A tolerance only applies to a number
/// compared with a number; strings compare by code unit.
func mismatch(_ actual: JSON, _ expected: JSON, _ tolerance: Tolerance = .standard, path: String = "$") -> String? {
    switch (actual, expected) {
    case (.number(let a), .number(let e)):
        let limit = tolerance.abs + tolerance.rel * abs(e)
        return abs(a - e) <= limit ? nil : "\(path): \(a) ≠ \(e) (± \(limit))"
    case (.string(let a), .string(let e)):
        return a.utf16.elementsEqual(e.utf16) ? nil : "\(path): \"\(a)\" ≠ \"\(e)\""
    case (.array(let a), .array(let e)):
        if a.count != e.count { return "\(path): length \(a.count) ≠ \(e.count)" }
        for index in 0..<e.count {
            if let diff = mismatch(a[index], e[index], tolerance, path: "\(path)[\(index)]") { return diff }
        }
        return nil
    case (.object(let a), .object(let e)):
        let aKeys = a.keys.sorted()
        let eKeys = e.keys.sorted()
        if aKeys != eKeys { return "\(path): keys [\(aKeys.joined(separator: ", "))] ≠ [\(eKeys.joined(separator: ", "))]" }
        for key in eKeys {
            if let diff = mismatch(a[key]!, e[key]!, tolerance, path: "\(path).\(key)") { return diff }
        }
        return nil
    default:
        return actual == expected ? nil : "\(path): \(actual.shortText) ≠ \(expected.shortText)"
    }
}
