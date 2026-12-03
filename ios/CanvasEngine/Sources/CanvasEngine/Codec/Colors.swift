// SPDX-License-Identifier: AGPL-3.0-or-later

/// Colours (spec/board-format.md §5): one byte for a palette colour, or the
/// escape byte and four bytes of RGBA. Mirrors web/src/app/_lib/codec/colors.ts.
///
/// The table is frozen for format version 1. It is the ink palette of
/// spec/tokens.json at the time the format was defined, in that order and
/// spelling; a colour added to the app's palette later is written as RGBA.
public let FORMAT_PALETTE: [String] = [
    "#ffffff",
    "#333B61",
    "#FFDE59",
    "#F7B5A6",
    "#00a6a6",
    "#66bfbf",
    "#e4572e",
    "#ff8a4c",
    "#f5c542",
    "#2e7d32",
    "#7ac943",
    "#7b2cbf",
    "#d946ef",
    "#2563eb",
    "#64748b",
]

public let COLOUR_ESCAPE: UInt8 = 0xff

public typealias Rgba = (r: UInt8, g: UInt8, b: UInt8, a: UInt8)

/// `#rgb`, `#rgba`, `#rrggbb` or `#rrggbbaa` (any case) → RGBA, else nil.
public func parseColor(_ color: String) -> Rgba? {
    let utf8 = Array(color.utf8)
    guard utf8.first == 35 else { return nil }
    var digits: [UInt8] = []
    for c in utf8.dropFirst() {
        switch c {
        case 48...57: digits.append(c - 48)
        case 97...102: digits.append(c - 87)
        case 65...70: digits.append(c - 55)
        default: return nil
        }
    }
    switch digits.count {
    case 3, 4: digits = digits.flatMap { [$0, $0] }
    case 6, 8: break
    default: return nil
    }
    func channel(_ i: Int) -> UInt8 { digits[2 * i] << 4 | digits[2 * i + 1] }
    return (channel(0), channel(1), channel(2), digits.count == 8 ? channel(3) : 255)
}

private let PALETTE_INDEX: [UInt32: Int] = {
    var map: [UInt32: Int] = [:]
    for (index, color) in FORMAT_PALETTE.enumerated() {
        let c = parseColor(color)!
        map[UInt32(c.r) << 16 | UInt32(c.g) << 8 | UInt32(c.b)] = index
    }
    return map
}()

private func paletteIndex(_ c: Rgba) -> Int? {
    c.a == 255 ? PALETTE_INDEX[UInt32(c.r) << 16 | UInt32(c.g) << 8 | UInt32(c.b)] : nil
}

private func formatRgba(_ c: Rgba) -> String {
    "#" + toHex(c.a == 255 ? [c.r, c.g, c.b] : [c.r, c.g, c.b, c.a])
}

/// The spelling a colour has after a round trip: the palette's own spelling
/// for a palette colour, otherwise lower-case `#rrggbb` (or `#rrggbbaa` when
/// not opaque). Throws for anything that is not a hex colour.
public func canonicalColor(_ color: String) throws -> String {
    guard let rgba = parseColor(color) else { throw fail(.model, "not a hex colour: \(color)") }
    if let index = paletteIndex(rgba) { return FORMAT_PALETTE[index] }
    return formatRgba(rgba)
}

public func writeColor(_ writer: inout Writer, _ color: String) throws {
    guard let rgba = parseColor(color) else { throw fail(.model, "not a hex colour: \(color)") }
    if let index = paletteIndex(rgba) {
        writer.u8(UInt8(index))
        return
    }
    writer.u8(COLOUR_ESCAPE)
    writer.bytes([rgba.r, rgba.g, rgba.b, rgba.a])
}

public func readColor(_ reader: inout Reader) throws -> String {
    let first = try reader.u8()
    if Int(first) < FORMAT_PALETTE.count { return FORMAT_PALETTE[Int(first)] }
    if first != COLOUR_ESCAPE { throw fail(.value, "unknown palette index \(first)") }
    let rgba: Rgba = (try reader.u8(), try reader.u8(), try reader.u8(), try reader.u8())
    if paletteIndex(rgba) != nil { throw fail(.canonical, "a palette colour written as RGBA") }
    return formatRgba(rgba)
}
