// SPDX-License-Identifier: AGPL-3.0-or-later

/// Drawing strokes and fills (spec §9.1, §9.5).
/// Mirrors web/src/app/_lib/board/render/strokes.ts.
///
/// Every function here expects the context transform to already map board
/// units to device pixels (see `applyCamera`). `zoom` and `dpr` are passed
/// separately because minimum widths are defined in screen pixels.

public struct InkScale: Equatable, Sendable {
    public var dpr: Double
    public var zoom: Double

    public init(dpr: Double, zoom: Double) {
        self.dpr = dpr
        self.zoom = zoom
    }
}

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

/// Pen and highlighter draw the same way: one pass along the geometry at the
/// stroke opacity, round caps and joins. They differ only in paint order
/// (`inkPaintOrder`).
public func drawStroke<C: Canvas2D>(_ ctx: C, _ stroke: Stroke, _ scale: InkScale) {
    ctx.save()
    ctx.lineCap = .round
    ctx.lineJoin = .round
    ctx.globalAlpha = stroke.opacity
    ctx.strokeStyle = stroke.color
    ctx.fillStyle = stroke.color
    paintPass(ctx, stroke.geometry, stroke.width, scale)
    ctx.restore()
}

/// The order ink is painted in (spec §13): every highlighter stroke first,
/// then every pen stroke, each group in creation order. Returns the same
/// array when there is nothing to move.
public func inkPaintOrder(_ strokes: [Stroke]) -> [Stroke] {
    if !strokes.contains(where: { $0.brush == .highlighter }) { return strokes }
    return strokes.filter { $0.brush == .highlighter } + strokes.filter { $0.brush != .highlighter }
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
