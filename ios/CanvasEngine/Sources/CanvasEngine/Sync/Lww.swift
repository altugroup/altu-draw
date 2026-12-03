// SPDX-License-Identifier: AGPL-3.0-or-later

/// Last writer wins (spec/board-format.md §9.1): a write is stamped with a
/// Lamport clock and the device that made it, and the higher stamp wins (the
/// device id breaks ties so every device picks the same winner).
/// Mirrors web/src/app/_lib/sync/lww.ts.

public struct Stamp: Equatable, Sendable {
    public var c: Int
    public var p: String

    public init(c: Int, p: String) {
        self.c = c
        self.p = p
    }
}

/// Device ids compare as JavaScript strings do (by UTF-16 code unit).
public func isNewer(_ a: Stamp, _ b: Stamp) -> Bool {
    a.c > b.c || (a.c == b.c && utf16Less(b.p, a.p))
}

@inline(__always)
func isNewer(c: Int, p: String, thanC: Int, p other: String) -> Bool {
    c > thanC || (c == thanC && utf16Less(other, p))
}
