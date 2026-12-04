// SPDX-License-Identifier: AGPL-3.0-or-later

/// Tool vocabulary and the numbers behind the toolbar (spec §9, §20).
/// Mirrors web/src/app/_lib/board/tools.ts.

public enum ToolMode: String, Equatable, Sendable, CaseIterable {
    case draw, select, fill, text
}

/// The Draw tool's brush choice; the eraser is a brush you pick, not ink.
public enum BrushChoice: String, Equatable, Sendable, CaseIterable {
    case pen, highlighter, eraser
}

public enum ShapeChoice: String, Equatable, Sendable, CaseIterable {
    case freehand, line, square, circle, triangle, rightTriangle
}

// Colours and brush ranges come from spec/tokens.json (`pnpm codegen`), so
// the web app offers exactly the same ones.
public let QUICK_COLOURS = Tokens.Ink.quickColours
public let PALETTE = Tokens.Ink.palette
public let SIZE = Tokens.Ink.size
public let OPACITY = Tokens.Ink.opacity
public let DEFAULT_COLOUR = Tokens.Ink.defaultColour
/// The highlighter slot's starting colour, size and opacity (spec §9.4).
public let HIGHLIGHTER_STYLE = InkStyle(
    color: Tokens.Ink.Highlighter.colour, opacity: Tokens.Ink.Highlighter.opacity, size: Tokens.Ink.Highlighter.size
)

public func clampSize(_ size: Double) -> Double { jsMin(SIZE.max, jsMax(SIZE.min, size)) }
public func clampOpacity(_ opacity: Double) -> Double { jsMin(OPACITY.max, jsMax(OPACITY.min, opacity)) }

/// One Alt + wheel step at the current size (spec §2.4); Shift doubles it.
public func sizeStep(_ size: Double, _ shift: Bool) -> Double {
    let step = size < 4 ? 0.5 : size < 20 ? 1 : size < 60 ? 2 : size < 200 ? 4 : 8.0
    return shift ? step * 2 : step
}

/// The size after one Alt + wheel event: wheel down grows the brush.
public func sizeAfterWheel(_ size: Double, _ deltaY: Double, _ shift: Bool) -> Double {
    if deltaY == 0 { return size }
    let step = sizeStep(size, shift)
    return clampSize(size + (deltaY > 0 ? step : -step))
}

/// Stroke eraser reach on screen (spec §6.7).
public func eraserRadiusPx(_ size: Double, _ zoom: Double) -> Double { jsMax((size * zoom) / 2, 6) }

public let SHAPE_KEYS: [ShapeChoice: String] = [
    .circle: "C", .freehand: "F", .line: "L", .rightTriangle: "R", .square: "S", .triangle: "G",
]

public let SHAPE_LABELS: [ShapeChoice: String] = [
    .circle: "Circle", .freehand: "Freehand", .line: "Line", .rightTriangle: "Right Triangle", .square: "Square", .triangle: "Triangle",
]

public let SHAPE_ORDER: [ShapeChoice] = [.freehand, .line, .square, .circle, .triangle, .rightTriangle]
