// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// The board's background (spec §13, §16; spec/board-format.md §6.4): its
/// colour and the paper drawn on it. Stored in the board as one record with a
/// fixed id, so it syncs and is merged like any item (last writer wins). A
/// board without it has the default: black with the square grid.
/// Mirrors web/src/app/_lib/board/background.ts.

/// The kinds of paper. "Blank" is `grid: false` (the pattern is kept for the Grid tile).
public enum BackgroundPattern: String, Equatable, Sendable, CaseIterable, Codable {
    case square, dot, lined, graph, isometric
}

public enum BackgroundSpacing: String, Equatable, Sendable, CaseIterable, Codable {
    case small, medium, large
}

public struct BoardBackground: Equatable, Sendable, Codable {
    /// Opaque hex colour (`#rrggbb`, or a palette colour's spelling, board-format §5.1).
    public var color: String
    /// Whether the pattern is drawn. Off = "Blank"; the Grid tile toggles it.
    public var grid: Bool
    /// Opacity of the finest lines, 0 … 1 in steps of 1/200.
    public var lineOpacity: Double
    /// Bolder lines every 5 (and 10 on graph paper); not used by lined paper.
    public var major: Bool
    /// The vertical margin line of lined paper; not used by the other patterns.
    public var margin: Bool
    public var pattern: BackgroundPattern
    public var spacing: BackgroundSpacing

    public init(
        color: String, grid: Bool = true, lineOpacity: Double = 0.08, major: Bool = true, margin: Bool = false,
        pattern: BackgroundPattern = .square, spacing: BackgroundSpacing = .medium
    ) {
        self.color = color
        self.grid = grid
        self.lineOpacity = lineOpacity
        self.major = major
        self.margin = margin
        self.pattern = pattern
        self.spacing = spacing
    }
}

/// The fixed id of the background record (ASCII "backgrou").
public let BACKGROUND_ID = "6261636b67726f75"

/// The three steps of the Lines control: faint, normal, strong.
public let LINE_OPACITY_STEPS: [Double] = [0.04, 0.08, 0.16]

public let DEFAULT_BACKGROUND = BoardBackground(color: Tokens.BoardBackground.defaultColour)

/// The preset colours of the panel, in order: black, navy, white, cream.
public let BACKGROUND_PRESETS: [String] = Tokens.BoardBackground.presets

/// Default white ink as it is shown on a light background.
public let LIGHT_BOARD_INK = Tokens.BoardBackground.lightInk

/// The colour that default ink becomes on a light background.
private let DEFAULT_INK = "#ffffff"

/// The finest line spacing of each pattern, in board units, for small,
/// medium and large. Major lines are every 5 (graph: every 5 and 10).
public func patternSpacings(_ pattern: BackgroundPattern) -> [Double] {
    switch pattern {
    case .dot, .square, .isometric: return [20, 40, 80]
    case .graph: return [5, 8, 10]
    case .lined: return [24, 32, 48]
    }
}

public func patternSpacing(_ background: BoardBackground) -> Double {
    patternSpacings(background.pattern)[BackgroundSpacing.allCases.firstIndex(of: background.spacing) ?? 1]
}

public func backgroundOf(_ board: Board) -> BoardBackground { board.background ?? DEFAULT_BACKGROUND }

public func sameBackground(_ a: BoardBackground, _ b: BoardBackground) -> Bool {
    a.color.lowercased() == b.color.lowercased() && a.grid == b.grid && a.lineOpacity == b.lineOpacity && a.major == b.major
        && a.margin == b.margin && a.pattern == b.pattern && a.spacing == b.spacing
}

/// `#rrggbb` (any case, or `#rgb`) → [r, g, b], else nil. Alpha is not allowed.
public func backgroundRgb(_ color: String) -> [Int]? {
    let utf8 = Array(color.utf8)
    guard utf8.first == 35, utf8.count == 4 || utf8.count == 7 else { return nil }
    var digits: [Int] = []
    for c in utf8.dropFirst() {
        switch c {
        case 48...57: digits.append(Int(c) - 48)
        case 97...102: digits.append(Int(c) - 87)
        case 65...70: digits.append(Int(c) - 55)
        default: return nil
        }
    }
    if digits.count == 3 { return digits.map { $0 * 17 } }
    return [digits[0] * 16 + digits[1], digits[2] * 16 + digits[3], digits[4] * 16 + digits[5]]
}

/// Whether a colour is light: black text on it contrasts more than white
/// (WCAG relative luminance L, light when (L + 0.05)² > 0.0525).
public func isLightColor(_ color: String) -> Bool {
    guard let rgb = backgroundRgb(color) else { return false }
    func linear(_ channel: Int) -> Double {
        let c = Double(channel) / 255
        return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }
    let luminance = 0.2126 * linear(rgb[0]) + 0.7152 * linear(rgb[1]) + 0.0722 * linear(rgb[2])
    return (luminance + 0.05) * (luminance + 0.05) > 0.0525
}

/// The colour of the pattern's lines at `alpha`: white on dark, black on light.
public func lineColor(_ light: Bool, _ alpha: Double) -> String {
    light ? "rgba(0, 0, 0, \(jsNumberString(alpha)))" : "rgba(255, 255, 255, \(jsNumberString(alpha)))"
}

/// The colour ink is shown in on this background. Stored colours never
/// change; on a light background the default white ink (`#ffffff`, any case)
/// is shown as near-black so it stays readable. Everything else is as stored.
public func shownInk(_ color: String, _ light: Bool) -> String {
    light && color.lowercased() == DEFAULT_INK ? LIGHT_BOARD_INK : color
}

/// A stroke as it is painted on this background.
public func shownStroke(_ stroke: Stroke, _ light: Bool) -> Stroke {
    if !light { return stroke }
    var shown = stroke
    shown.color = shownInk(stroke.color, light)
    if let fill = stroke.fill { shown.fill = shownInk(fill, light) }
    return shown
}

/// A background from stored JSON (this device's last choice), or nil when it is not one.
public func parseBackground(_ data: Data) -> BoardBackground? {
    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
    return parseBackground(object)
}

public func parseBackground(_ value: [String: Any]) -> BoardBackground? {
    guard let color = value["color"] as? String, backgroundRgb(color) != nil,
        let pattern = (value["pattern"] as? String).flatMap(BackgroundPattern.init(rawValue:)),
        let spacing = (value["spacing"] as? String).flatMap(BackgroundSpacing.init(rawValue:)),
        let grid = value["grid"] as? Bool, let major = value["major"] as? Bool, let margin = value["margin"] as? Bool,
        let opacityNumber = value["lineOpacity"] as? NSNumber, CFGetTypeID(opacityNumber) != CFBooleanGetTypeID()
    else { return nil }
    let opacity = opacityNumber.doubleValue
    guard opacity >= 0, opacity <= 1 else { return nil }
    return BoardBackground(color: color, grid: grid, lineOpacity: opacity, major: major, margin: margin, pattern: pattern, spacing: spacing)
}

/// The background as JSON, in the web's shape (keys sorted).
public func backgroundJSON(_ background: BoardBackground) -> Data {
    let object: [String: Any] = [
        "color": background.color, "grid": background.grid, "lineOpacity": background.lineOpacity, "major": background.major,
        "margin": background.margin, "pattern": background.pattern.rawValue, "spacing": background.spacing.rawValue,
    ]
    return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
}
