// SPDX-License-Identifier: AGPL-3.0-or-later

/// The board grid (spec §13): fixed in board space, minor lines every 40
/// units and major lines every 200, each level hidden when its lines would be
/// closer than 8 px on screen, at most 900 lines per level.
/// Mirrors web/src/app/_lib/board/render/grid.ts.
///
/// Drawn in screen points (the context is scaled by the pixel ratio only),
/// with line positions snapped to half pixels so 1 px lines stay crisp.

private let LEVELS: [(color: String, spacing: Double, width: Double)] = [
    ("rgba(255, 255, 255, 0.08)", 40, 1),
    ("rgba(255, 255, 255, 0.16)", 200, 1.25),
]
private let MIN_SCREEN_SPACING = 8.0
private let MAX_LINES = 900.0

@inline(__always)
private func snap(_ value: Double) -> Double { jsRound(value - 0.5) + 0.5 }

public func drawGrid<C: Canvas2D>(_ ctx: C, _ camera: Camera, _ width: Double, _ height: Double) {
    for level in LEVELS {
        let step = level.spacing * camera.zoom
        if step < MIN_SCREEN_SPACING { continue }
        let firstX = (-camera.x / step).rounded(.up)
        let firstY = (-camera.y / step).rounded(.up)
        let countX = jsMin(MAX_LINES, ((width - (firstX * step + camera.x)) / step).rounded(.down) + 1)
        let countY = jsMin(MAX_LINES, ((height - (firstY * step + camera.y)) / step).rounded(.down) + 1)

        ctx.beginPath()
        var i = 0.0
        while i < countX {
            let x = snap((firstX + i) * step + camera.x)
            ctx.moveTo(x, 0)
            ctx.lineTo(x, height)
            i += 1
        }
        i = 0
        while i < countY {
            let y = snap((firstY + i) * step + camera.y)
            ctx.moveTo(0, y)
            ctx.lineTo(width, y)
            i += 1
        }
        ctx.strokeStyle = level.color
        ctx.lineWidth = level.width
        ctx.stroke()
    }
}
