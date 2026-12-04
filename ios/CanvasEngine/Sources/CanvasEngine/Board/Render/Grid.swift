// SPDX-License-Identifier: AGPL-3.0-or-later

/// The board's paper (spec §13): the pattern of the background, fixed in
/// board space so it pans and zooms with the content.
/// Mirrors web/src/app/_lib/board/render/grid.ts.
///
/// Every pattern is drawn in levels (fine lines, then bolder ones over them).
/// A level is hidden when its lines would be closer than 8 px on screen (dots:
/// 12 px), and at most 900 lines (or rows and columns of dots) are drawn per
/// level and direction. Lines are white on a dark background and black on a
/// light one.
///
/// Drawn in screen points (the context is scaled by the pixel ratio only),
/// with horizontal and vertical lines snapped to half pixels so 1 px lines
/// stay crisp.

private let MIN_SCREEN_SPACING = 8.0
private let MIN_DOT_SPACING = 12.0
private let MAX_LINES = 900.0
private let SQRT3 = (3.0).squareRoot()
/// Slope of the isometric diagonals: tan 30°.
private let ISO_SLOPE = 1 / SQRT3
/// The margin of lined paper sits this many line spacings from x = 0.
public let MARGIN_SPACINGS = 3.0
private let MINOR_DOT_RADIUS = 1.0
private let MAJOR_DOT_RADIUS = 1.5

@inline(__always)
private func snap(_ value: Double) -> Double { jsRound(value - 0.5) + 0.5 }

/// One level of a pattern: its spacing in board units, alpha and line width.
public struct GridLevel: Equatable, Sendable {
    public var alpha: Double
    public var spacing: Double
    public var width: Double
}

/// The levels of a background's pattern, finest first (see grid.ts).
public func gridLevels(_ background: BoardBackground) -> [GridLevel] {
    let a = background.lineOpacity
    let s = patternSpacing(background)
    var levels = [GridLevel(alpha: a, spacing: s, width: 1)]
    if !background.major || background.pattern == .lined { return levels }
    if background.pattern == .graph {
        levels.append(GridLevel(alpha: jsMin(1, 2 * a), spacing: 5 * s, width: 1))
        levels.append(GridLevel(alpha: jsMin(1, 3 * a), spacing: 10 * s, width: 1.25))
    } else {
        levels.append(GridLevel(alpha: jsMin(1, 2 * a), spacing: 5 * s, width: 1.25))
    }
    return levels
}

/// First line index and count of lines `step` apart, offset `offset`, across `size`.
private func lineRange(_ offset: Double, _ step: Double, _ size: Double) -> (first: Double, count: Double) {
    let first = (-offset / step).rounded(.up)
    let count = jsMin(MAX_LINES, ((size - (first * step + offset)) / step).rounded(.down) + 1)
    return (first, count)
}

private func axisLines<C: Canvas2D>(_ ctx: C, _ camera: Camera, _ width: Double, _ height: Double, _ step: Double, _ vertical: Bool) {
    if vertical {
        let (firstX, countX) = lineRange(camera.x, step, width)
        var i = 0.0
        while i < countX {
            let x = snap((firstX + i) * step + camera.x)
            ctx.moveTo(x, 0)
            ctx.lineTo(x, height)
            i += 1
        }
    }
    let (firstY, countY) = lineRange(camera.y, step, height)
    var i = 0.0
    while i < countY {
        let y = snap((firstY + i) * step + camera.y)
        ctx.moveTo(0, y)
        ctx.lineTo(width, y)
        i += 1
    }
}

/// The two families of isometric diagonals, y = ±x·tan 30° + k·spacing.
private func isoDiagonals<C: Canvas2D>(_ ctx: C, _ camera: Camera, _ width: Double, _ height: Double, _ step: Double) {
    for sign in [1.0, -1.0] {
        let slope = sign * ISO_SLOPE
        let left = camera.y - slope * camera.x
        let right = left + slope * width
        let low = jsMin(left, right)
        let high = jsMax(left, right)
        let first = (-high / step).rounded(.up)
        let count = jsMin(MAX_LINES, ((height - low) / step).rounded(.down) - first + 1)
        var i = 0.0
        while i < count {
            let offset = (first + i) * step
            ctx.moveTo(0, left + offset)
            ctx.lineTo(width, right + offset)
            i += 1
        }
    }
}

private func dots<C: Canvas2D>(_ ctx: C, _ camera: Camera, _ width: Double, _ height: Double, _ step: Double, _ radius: Double) {
    let (firstX, countX) = lineRange(camera.x, step, width)
    let (firstY, countY) = lineRange(camera.y, step, height)
    var j = 0.0
    while j < countY {
        let y = (firstY + j) * step + camera.y
        var i = 0.0
        while i < countX {
            let x = (firstX + i) * step + camera.x
            ctx.moveTo(x + radius, y)
            ctx.arc(x, y, radius, 0, Double.pi * 2)
            i += 1
        }
        j += 1
    }
}

/// The pattern of `background` (default: the square grid on black) over a
/// `width` × `height` screen-point view. Draws nothing for a blank
/// background; the colour itself is the caller's (`paintBoardLayer`).
public func drawGrid<C: Canvas2D>(
    _ ctx: C, _ camera: Camera, _ width: Double, _ height: Double, _ background: BoardBackground = DEFAULT_BACKGROUND
) {
    if !background.grid { return }
    let light = isLightColor(background.color)
    let pattern = background.pattern
    for (index, level) in gridLevels(background).enumerated() {
        if pattern == .dot {
            let step = level.spacing * camera.zoom
            if step < MIN_DOT_SPACING { continue }
            ctx.beginPath()
            dots(ctx, camera, width, height, step, index == 0 ? MINOR_DOT_RADIUS : MAJOR_DOT_RADIUS)
            ctx.fillStyle = lineColor(light, jsMin(1, 4 * level.alpha))
            ctx.fill(.nonzero)
            continue
        }
        if pattern == .isometric {
            // Vertical lines h = s·√3/2 apart; the diagonals are as far apart.
            let h = (level.spacing * SQRT3) / 2
            if h * camera.zoom < MIN_SCREEN_SPACING { continue }
            ctx.beginPath()
            let (firstX, countX) = lineRange(camera.x, h * camera.zoom, width)
            var i = 0.0
            while i < countX {
                let x = snap((firstX + i) * h * camera.zoom + camera.x)
                ctx.moveTo(x, 0)
                ctx.lineTo(x, height)
                i += 1
            }
            isoDiagonals(ctx, camera, width, height, level.spacing * camera.zoom)
        } else {
            let step = level.spacing * camera.zoom
            if step < MIN_SCREEN_SPACING { continue }
            ctx.beginPath()
            axisLines(ctx, camera, width, height, step, pattern != .lined)
        }
        ctx.strokeStyle = lineColor(light, level.alpha)
        ctx.lineWidth = level.width
        ctx.stroke()
    }

    if pattern == .lined && background.margin {
        let x = snap(MARGIN_SPACINGS * patternSpacing(background) * camera.zoom + camera.x)
        if x >= 0 && x <= width {
            ctx.beginPath()
            ctx.moveTo(x, 0)
            ctx.lineTo(x, height)
            ctx.strokeStyle = Tokens.BoardBackground.margin
            ctx.lineWidth = 1.25
            ctx.stroke()
        }
    }
}
