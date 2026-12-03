// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CryptoKit
import Foundation

/// Bytes on the wire, content hashes and times.
/// Mirrors web/src/app/_lib/store/bytes.ts.
///
/// Board bodies travel as base64 through the `*_b64` SQL functions
/// (supabase/README.md "Over the wire"); sticker bodies go through the table
/// API, where PostgREST writes bytea as "\x" + hex.

public func toBase64(_ bytes: [UInt8]) -> String { Data(bytes).base64EncodedString() }

public func fromBase64(_ text: String) -> [UInt8] {
    [UInt8](Data(base64Encoded: text, options: .ignoreUnknownCharacters) ?? Data())
}

private let HEX = Array("0123456789abcdef".utf8)

public func toHexString<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 {
    var out: [UInt8] = []
    for byte in bytes {
        out.append(HEX[Int(byte >> 4)])
        out.append(HEX[Int(byte & 15)])
    }
    return String(decoding: out, as: UTF8.self)
}

/// bytea as PostgREST writes it.
public func toBytea(_ bytes: Data) -> String { "\\x" + toHexString(bytes) }

public func fromBytea(_ text: String) -> Data {
    let hex = Array((text.hasPrefix("\\x") ? String(text.dropFirst(2)) : text).utf8)
    func nibble(_ c: UInt8) -> UInt8 {
        switch c {
        case 48...57: return c - 48
        case 97...102: return c - 87
        case 65...70: return c - 55
        default: return 0
        }
    }
    var bytes = Data(capacity: hex.count / 2)
    var index = 0
    while index + 1 < hex.count {
        bytes.append(nibble(hex[index]) << 4 | nibble(hex[index + 1]))
        index += 2
    }
    return bytes
}

/// SHA-256 as lower-case hex.
public func sha256Hex(_ data: Data) -> String { toHexString(SHA256.hash(data: data)) }

/// A new uuid for a library row or a patch (web: `createId`).
public func createId() -> String { createUuid() }

// ── Times ───────────────────────────────────────────────────────────────

/// Now, as JavaScript's `toISOString()` writes it.
public func isoString(_ ms: Double = nowMs()) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter.string(from: Date(timeIntervalSince1970: ms / 1000))
}

public func nowMs() -> Double { (Date().timeIntervalSince1970 * 1000).rounded(.down) }

/// `Date.parse`: milliseconds, or 0 for something that is not a time.
/// Postgres writes "2026-12-02T10:11:12.123456+00:00".
public func parseTime(_ text: String?) -> Double {
    guard let text, !text.isEmpty else { return 0 }
    let fractional = ISO8601DateFormatter()
    fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = fractional.date(from: text) { return (date.timeIntervalSince1970 * 1000).rounded(.down) }
    let plain = ISO8601DateFormatter()
    plain.formatOptions = [.withInternetDateTime]
    if let date = plain.date(from: text) { return (date.timeIntervalSince1970 * 1000).rounded(.down) }
    return 0
}
