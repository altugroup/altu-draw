// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// The account's own colours (spec §9.3): the toolbar's quick colours, which
/// the user arranges by dragging, and "My colours" in the palette.
/// Mirrors web/src/app/_lib/board/quickColours.ts (logic vectors `quickColours.*`).
///
/// Every function returns a new list, or the list unchanged when the change
/// is refused (a cap, the last quick colour, a colour that is not "#rrggbb").
/// Colours are compared without regard to case, so a list never holds the
/// same colour twice. Colours the user types are stored in lower case; the
/// built-in ones keep their spelling.

/// At most this many quick colours on the toolbar.
public let QUICK_COLOURS_MAX = 8
/// At least this many: the last one cannot be removed.
public let QUICK_COLOURS_MIN = 1
/// At most this many colours under "My colours".
public let CUSTOM_COLOURS_MAX = 16

public struct ColourPrefs: Codable, Equatable, Sendable {
    /// "My colours" in the palette, in the order they were added.
    public var custom: [String]
    /// The toolbar's quick colours, left to right.
    public var quick: [String]

    public init(custom: [String], quick: [String]) {
        self.custom = custom
        self.quick = quick
    }
}

/// The quick colours an account starts with, and gets back on reset.
public let DEFAULT_COLOUR_PREFS = ColourPrefs(custom: [], quick: QUICK_COLOURS)

private func allHex(_ text: Substring) -> Bool { !text.isEmpty && text.allSatisfy(\.isHexDigit) && text.allSatisfy(\.isASCII) }

/// Whether `value` is a colour as stored: "#" and six hex digits.
public func isHexColour(_ value: Any?) -> Bool {
    guard let text = value as? String, text.count == 7, text.first == "#" else { return false }
    return allHex(text.dropFirst())
}

/// A colour the user typed, as stored ("#rrggbb", lower case), or nil.
/// Takes "#rgb", "rgb", "#rrggbb" or "rrggbb", with spaces around.
public func parseHexColour(_ text: String) -> String? {
    var raw = Substring(text.trimmingCharacters(in: .whitespacesAndNewlines))
    if raw.first == "#" { raw = raw.dropFirst() }
    guard allHex(raw) else { return nil }
    if raw.count == 3 { return "#" + raw.map { "\($0)\($0)" }.joined().lowercased() }
    if raw.count == 6 { return "#" + raw.lowercased() }
    return nil
}

public func sameColour(_ a: String, _ b: String) -> Bool { a.lowercased() == b.lowercased() }

/// Where `colour` is in `list`, or −1.
public func colourIndex(_ list: [String], _ colour: String) -> Int { list.firstIndex { sameColour($0, colour) } ?? -1 }

/// Whether dropping `colour` on the quick colours would need a free place that is not there.
public func quickColoursFull(_ quick: [String], _ colour: String) -> Bool {
    quick.count >= QUICK_COLOURS_MAX && colourIndex(quick, colour) < 0
}

/// Where a colour dropped on the quick-colour group lands.
public struct QuickDropTarget: Equatable, Sendable {
    public enum Kind: String, Sendable { case insert, replace }
    public var index: Int
    public var kind: Kind

    public init(index: Int, kind: Kind) {
        self.index = index
        self.kind = kind
    }
}

/// The drop target for a pointer at `x` over the quick-colour group, from
/// the swatch centres as they were when the drag began. Not full: insert
/// before the first swatch whose centre is right of `x`. Full: replace the
/// swatch whose centre is nearest (the left one on a tie).
public func quickDropTarget(_ centres: [Double], _ x: Double, _ full: Bool) -> QuickDropTarget {
    if full, !centres.isEmpty {
        var nearest = 0
        for (index, centre) in centres.enumerated() where abs(centre - x) < abs(centres[nearest] - x) { nearest = index }
        return QuickDropTarget(index: nearest, kind: .replace)
    }
    return QuickDropTarget(index: centres.filter { $0 <= x }.count, kind: .insert)
}

/// The quick colours after `colour` is dropped on `target` (web `dropQuickColour`).
public func dropQuickColour(_ quick: [String], _ colour: String, _ target: QuickDropTarget) -> [String] {
    guard isHexColour(colour) else { return quick }
    let index = max(0, min(target.index, target.kind == .replace ? quick.count - 1 : quick.count))
    let existing = colourIndex(quick, colour)
    if target.kind == .replace, !quick.isEmpty {
        if existing == index { return quick }
        if existing >= 0 { return moveQuickColour(quick, existing, index > existing ? index + 1 : index) }
        var next = quick
        next[index] = colour
        return next
    }
    if existing >= 0 { return moveQuickColour(quick, existing, index) }
    if quick.count >= QUICK_COLOURS_MAX { return quick }
    var next = quick
    next.insert(colour, at: index)
    return next
}

/// Move the quick colour at `from` into the gap `to` (0 = before the first,
/// count = after the last).
public func moveQuickColour(_ quick: [String], _ from: Int, _ to: Int) -> [String] {
    guard from >= 0, from < quick.count else { return quick }
    let gap = max(0, min(to, quick.count))
    let at = gap > from ? gap - 1 : gap
    if at == from { return quick }
    var rest = quick
    let item = rest.remove(at: from)
    rest.insert(item, at: at)
    return rest
}

/// Remove the quick colour at `index`; the last one stays.
public func removeQuickColour(_ quick: [String], _ index: Int) -> [String] {
    guard index >= 0, index < quick.count, quick.count > QUICK_COLOURS_MIN else { return quick }
    var next = quick
    next.remove(at: index)
    return next
}

/// Add a colour under "My colours": at the end; refused when it is there already or the row is full.
public func addCustomColour(_ custom: [String], _ colour: String) -> [String] {
    guard isHexColour(colour), colourIndex(custom, colour) < 0, custom.count < CUSTOM_COLOURS_MAX else { return custom }
    return custom + [colour]
}

/// Change the custom colour at `index`. When the new colour is another one
/// of the row already, the edited one goes (the row keeps no doubles).
public func editCustomColour(_ custom: [String], _ index: Int, _ colour: String) -> [String] {
    guard index >= 0, index < custom.count, isHexColour(colour) else { return custom }
    let existing = colourIndex(custom, colour)
    if existing >= 0, existing != index { return removeCustomColour(custom, index) }
    var next = custom
    next[index] = colour
    return next
}

public func removeCustomColour(_ custom: [String], _ index: Int) -> [String] {
    guard index >= 0, index < custom.count else { return custom }
    var next = custom
    next.remove(at: index)
    return next
}

private func cleanList(_ value: Any?, _ max: Int) -> [String] {
    guard let items = value as? [Any] else { return [] }
    var out: [String] = []
    for item in items {
        if out.count >= max { break }
        if let text = item as? String, isHexColour(text), colourIndex(out, text) < 0 { out.append(text) }
    }
    return out
}

/// Colour preferences from storage or the server (a JSON object with
/// `custom` and `quick` lists), made safe: only "#rrggbb" colours, no
/// doubles, at most the caps; no quick colours at all gives the defaults.
public func normalizeColourPrefs(_ value: Any?) -> ColourPrefs {
    let raw = value as? [String: Any] ?? [:]
    let quick = cleanList(raw["quick"], QUICK_COLOURS_MAX)
    return ColourPrefs(
        custom: cleanList(raw["custom"], CUSTOM_COLOURS_MAX), quick: quick.count >= QUICK_COLOURS_MIN ? quick : DEFAULT_COLOUR_PREFS.quick
    )
}
