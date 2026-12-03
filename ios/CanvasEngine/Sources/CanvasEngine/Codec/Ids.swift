// SPDX-License-Identifier: AGPL-3.0-or-later

#if canImport(Security)
import Security
#endif

/// Item and device ids (spec/board-format.md §3): 8 bytes, written in the
/// model as 16 lower-case hex characters. Comparing the strings compares the
/// bytes. Mirrors web/src/app/_lib/codec/ids.ts.

private func isLowerHex(_ c: UInt8) -> Bool { (48...57).contains(c) || (97...102).contains(c) }
private func isHex(_ c: UInt8) -> Bool { isLowerHex(c) || (65...70).contains(c) }

public func isId(_ value: String) -> Bool {
    let utf8 = value.utf8
    return utf8.count == 16 && utf8.allSatisfy(isLowerHex)
}

public func idBytes(_ id: String) throws -> [UInt8] {
    guard isId(id), let bytes = fromHex(id) else { throw fail(.model, "not an 8-byte hex id: \(id)") }
    return bytes
}

/// 8 random bytes as hex: a new item id or device id.
public func randomId() -> String {
    var bytes = [UInt8](repeating: 0, count: 8)
    #if canImport(Security)
    if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess { return toHex(bytes) }
    #endif
    var generator = SystemRandomNumberGenerator()
    for i in 0..<bytes.count { bytes[i] = UInt8.random(in: 0...255, using: &generator) }
    return toHex(bytes)
}

private func isUuid(_ utf8: [UInt8]) -> Bool {
    guard utf8.count == 36 else { return false }
    for (i, c) in utf8.enumerated() {
        if i == 8 || i == 13 || i == 18 || i == 23 {
            if c != 45 { return false }
        } else if !isHex(c) {
            return false
        }
    }
    return true
}

/// The 8-byte id of an id from before the binary format.
/// - Already 16 lower-case hex characters: unchanged.
/// - A UUID (any version, any case): its 16 bytes folded in half,
///   out[i] = uuid[i] XOR uuid[i + 8].
/// - Anything else: FNV-1a 64 of its UTF-8 bytes, big-endian.
/// The same old id always gives the same new id, on every device.
public func idFromLegacy(_ id: String) -> String {
    if isId(id) { return id }
    let utf8 = Array(id.utf8)
    if isUuid(utf8) {
        let lower = utf8.filter { $0 != 45 }.map { (65...70).contains($0) ? $0 + 32 : $0 }
        let bytes = fromHex(String(decoding: lower, as: UTF8.self))!
        return toHex((0..<8).map { bytes[$0] ^ bytes[$0 + 8] })
    }
    var hash: UInt64 = 0xcbf2_9ce4_8422_2325
    for byte in utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
    return toHex((0..<8).map { UInt8(truncatingIfNeeded: hash >> UInt64(56 - 8 * $0)) })
}
