// SPDX-License-Identifier: AGPL-3.0-or-later

/// Drawing strokes and fills (spec §9.1, §9.5).
/// Mirrors web/src/app/_lib/board/render/strokes.ts.
///
/// Every function here expects the context transform to already map board
/// units to device pixels (see `applyCamera`). `zoom` and `dpr` are passed
/// separately because shadow blur ignores the transform and minimum widths
/// are defined in screen pixels.

public struct InkScale: Equatable, Sendable {
    public var dpr: Double
    public var zoom: Double

    public init(dpr: Double, zoom: Double) {
        self.dpr = dpr
        self.zoom = zoom
    }
}

@inline(__always)
private func clamp(_ value: Double, _ min: Double, _ max: Double) -> Double { jsMin(max, jsMax(min, value)) }

/// Add the geometry's outline to the current path.
public func traceGeometry<C: Canvas2D>(_ ctx: C, _ geometry: StrokeGeometry) {
    if case .circle(let cx, let cy, let r) = geometry {
        ctx.moveTo(cx + r, cy)
        ctx.arc(cx, cy, r, 0, Double.pi * 2)
        ctx.closePath()
        return
    }
    let points = outlinePolyline(geometry)
    guard let first = points.first else { return }
    ctx.moveTo(first.x, first.y)
    for point in points.dropFirst() { ctx.lineTo(point.x, point.y) }
    if geometry.kind != .freehand && geometry.kind != .line { ctx.closePath() }
}

/// Stroke (or, for a dot, fill) the geometry at `width` board units.
private func paintPass<C: Canvas2D>(_ ctx: C, _ geometry: StrokeGeometry, _ width: Double, _ scale: InkScale) {
    // Never thinner than one screen pixel.
    let w = jsMax(width, 1 / scale.zoom)
    ctx.beginPath()
    // A one-point freehand stroke: drawn as a dot.
    if case .freehand(let points) = geometry, points.count == 1 {
        ctx.arc(points[0].x, points[0].y, w / 2, 0, Double.pi * 2)
        ctx.fill(.nonzero)
        return
    }
    traceGeometry(ctx, geometry)
    ctx.lineWidth = w
    ctx.stroke()
}

public func drawStroke<C: Canvas2D>(_ ctx: C, _ stroke: Stroke, _ scale: InkScale) {
    ctx.save()
    ctx.lineCap = .round
    ctx.lineJoin = .round
    if stroke.brush == .neon {
        drawNeon(ctx, stroke, scale)
    } else {
        ctx.globalAlpha = stroke.opacity
        ctx.strokeStyle = stroke.color
        ctx.fillStyle = stroke.color
        paintPass(ctx, stroke.geometry, stroke.width, scale)
    }
    ctx.restore()
}

/// Neon: an aura, a tube drawn three times so the glow builds, a white core.
private func drawNeon<C: Canvas2D>(_ ctx: C, _ stroke: Stroke, _ scale: InkScale) {
    let w = jsMax(1, stroke.width * scale.zoom)
    let color = stroke.color
    let geometry = stroke.geometry
    let opacity = stroke.opacity
    let width = stroke.width

    ctx.shadowColor = color
    ctx.strokeStyle = color
    ctx.fillStyle = color

    ctx.globalAlpha = 0.35 * opacity
    ctx.shadowBlur = clamp(6 * w, 24, 240) * scale.dpr
    paintPass(ctx, geometry, 2.2 * width, scale)

    ctx.globalAlpha = opacity
    ctx.shadowBlur = clamp(3.5 * w, 12, 160) * scale.dpr
    for _ in 0..<3 { paintPass(ctx, geometry, width, scale) }

    ctx.shadowColor = "#ffffff"
    ctx.strokeStyle = "#ffffff"
    ctx.fillStyle = "#ffffff"
    ctx.shadowBlur = clamp(1.2 * w, 4, 60) * scale.dpr
    paintPass(ctx, geometry, 0.45 * width, scale)
}

// ── Fills ──────────────────────────────────────────────────────────────

/// The filled area, for drawing larger fills first.
public func fillArea(_ geometry: StrokeGeometry) -> Double { regionArea(geometry) }

/// Whether the stroke has a fill to paint (an empty string is no fill, as in
/// JavaScript's `if (stroke.fill)`).
@inline(__always)
func hasFill(_ stroke: Stroke) -> Bool { !(stroke.fill ?? "").isEmpty }

/// Paint a stroke's fill: fully opaque, even-odd (spec §9.5). A freehand
/// outline is closed with a straight line.
public func drawFill<C: Canvas2D>(_ ctx: C, _ stroke: Stroke) {
    guard hasFill(stroke), let fill = stroke.fill, stroke.geometry.kind != .line else { return }
    ctx.save()
    ctx.globalAlpha = 1
    ctx.fillStyle = fill
    ctx.beginPath()
    traceGeometry(ctx, stroke.geometry)
    ctx.closePath()
    ctx.fill(.evenodd)
    ctx.restore()
}
