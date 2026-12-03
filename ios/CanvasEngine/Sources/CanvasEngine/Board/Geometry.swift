// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Pure geometry on board-unit points: distances, shape construction from a
/// drag (spec §9.2), outlines, bounds and transforms of stroke geometry.
/// Mirrors web/src/app/_lib/board/geometry.ts.

public struct Rect: Equatable, Sendable {
    public var maxX: Double
    public var maxY: Double
    public var minX: Double
    public var minY: Double

    public init(minX: Double, minY: Double, maxX: Double, maxY: Double) {
        self.minX = minX
        self.minY = minY
        self.maxX = maxX
        self.maxY = maxY
    }
}

public func distance(_ a: Point, _ b: Point) -> Double { hypot(b.x - a.x, b.y - a.y) }

/// Distance from `p` to the segment a–b.
public func distanceToSegment(_ p: Point, _ a: Point, _ b: Point) -> Double {
    let dx = b.x - a.x
    let dy = b.y - a.y
    let lengthSq = dx * dx + dy * dy
    if lengthSq == 0 { return distance(p, a) }
    let t = jsMax(0, jsMin(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSq))
    return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
}

@inline(__always)
private func orient(_ a: Point, _ b: Point, _ c: Point) -> Double {
    (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
}

private func segmentsCross(_ a: Point, _ b: Point, _ c: Point, _ d: Point) -> Bool {
    let d1 = orient(c, d, a)
    let d2 = orient(c, d, b)
    let d3 = orient(a, b, c)
    let d4 = orient(a, b, d)
    return ((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) && ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0))
}

/// Shortest distance between segments a–b and c–d.
public func segmentDistance(_ a: Point, _ b: Point, _ c: Point, _ d: Point) -> Double {
    if segmentsCross(a, b, c, d) { return 0 }
    return jsMin(
        jsMin(distanceToSegment(a, c, d), distanceToSegment(b, c, d)),
        jsMin(distanceToSegment(c, a, b), distanceToSegment(d, a, b))
    )
}

/// Shortest distance from segment a–b to the ring of a circle.
public func segmentToRingDistance(_ a: Point, _ b: Point, _ center: Point, _ r: Double) -> Double {
    let nearest = distanceToSegment(center, a, b)
    let farthest = jsMax(distance(center, a), distance(center, b))
    if r < nearest { return nearest - r }
    if r > farthest { return r - farthest }
    return 0
}

// ── Shapes from a drag (spec §9.2) ─────────────────────────────────────

public enum ShapeKind: String, Equatable, Sendable, CaseIterable {
    case line, square, circle, triangle, rightTriangle
}

/// The geometry a two-point shape tool makes; nil for a zero-size shape.
public func shapeFromDrag(_ kind: ShapeKind, _ start: Point, _ end: Point) -> StrokeGeometry? {
    let dx = end.x - start.x
    let dy = end.y - start.y
    switch kind {
    case .line:
        return dx == 0 && dy == 0 ? nil : .line(from: start, to: end)
    case .square:
        let side = jsMax(abs(dx), abs(dy))
        if side == 0 { return nil }
        return .square(x: dx < 0 ? start.x - side : start.x, y: dy < 0 ? start.y - side : start.y, side: side)
    case .circle:
        let r = hypot(dx, dy)
        return r == 0 ? nil : .circle(cx: start.x, cy: start.y, r: r)
    case .triangle:
        if dx == 0 || dy == 0 { return nil }
        return .triangle(x: jsMin(start.x, end.x), y: jsMin(start.y, end.y), w: abs(dx), h: abs(dy))
    case .rightTriangle:
        if dx == 0 || dy == 0 { return nil }
        return .rightTriangle(x0: start.x, y0: start.y, x1: end.x, y1: end.y)
    }
}

// ── Outlines ───────────────────────────────────────────────────────────

/// The outline of a non-circle geometry as a polyline. Closed shapes repeat
/// their first vertex at the end, so consecutive pairs are the edges.
/// (A circle has no polyline: it gives an empty list.)
public func outlinePolyline(_ geometry: StrokeGeometry) -> [Point] {
    switch geometry {
    case .freehand(let points), .polygon(let points):
        return points
    case .line(let from, let to):
        return [from, to]
    case .square(let x, let y, let side):
        return [Point(x: x, y: y), Point(x: x + side, y: y), Point(x: x + side, y: y + side), Point(x: x, y: y + side), Point(x: x, y: y)]
    case .triangle(let x, let y, let w, let h):
        return [Point(x: x + w / 2, y: y), Point(x: x + w, y: y + h), Point(x: x, y: y + h), Point(x: x + w / 2, y: y)]
    case .rightTriangle(let x0, let y0, let x1, let y1):
        return [Point(x: x0, y: y0), Point(x: x0, y: y1), Point(x: x1, y: y1), Point(x: x0, y: y0)]
    case .circle:
        return []
    }
}

/// Whether the geometry is a closed outline (fillable shapes).
public func isClosedShape(_ geometry: StrokeGeometry) -> Bool {
    geometry.kind != .freehand && geometry.kind != .line
}

// ── Bounds ─────────────────────────────────────────────────────────────

/// Bounds of the geometry itself, without line width.
public func geometryBounds(_ geometry: StrokeGeometry) -> Rect {
    switch geometry {
    case .circle(let cx, let cy, let r):
        return Rect(minX: cx - r, minY: cy - r, maxX: cx + r, maxY: cy + r)
    case .freehand(let points), .polygon(let points):
        return pointsBounds(points)
    default:
        return pointsBounds(outlinePolyline(geometry))
    }
}

public func pointsBounds(_ points: [Point]) -> Rect {
    var minX = Double.infinity
    var minY = Double.infinity
    var maxX = -Double.infinity
    var maxY = -Double.infinity
    for p in points {
        if p.x < minX { minX = p.x }
        if p.y < minY { minY = p.y }
        if p.x > maxX { maxX = p.x }
        if p.y > maxY { maxY = p.y }
    }
    return Rect(minX: minX, minY: minY, maxX: maxX, maxY: maxY)
}

public func padRect(_ rect: Rect, _ pad: Double) -> Rect {
    Rect(minX: rect.minX - pad, minY: rect.minY - pad, maxX: rect.maxX + pad, maxY: rect.maxY + pad)
}

public func unionRect(_ a: Rect?, _ b: Rect) -> Rect {
    guard let a else { return b }
    return Rect(minX: jsMin(a.minX, b.minX), minY: jsMin(a.minY, b.minY), maxX: jsMax(a.maxX, b.maxX), maxY: jsMax(a.maxY, b.maxY))
}

public func rectsOverlap(_ a: Rect, _ b: Rect) -> Bool {
    a.minX <= b.maxX && a.maxX >= b.minX && a.minY <= b.maxY && a.maxY >= b.minY
}

/// Everything a stroke paints, in board units: the geometry plus half the
/// widest pass (the neon aura is 2.2 × width). Used for culling, so it errs
/// on the large side.
public func strokeInkBounds(_ stroke: Stroke) -> Rect {
    let reach = (stroke.brush == .neon ? 1.1 : 0.5) * stroke.width
    return padRect(geometryBounds(stroke.geometry), reach)
}

// ── Transforms ─────────────────────────────────────────────────────────

public func translateGeometry(_ geometry: StrokeGeometry, _ dx: Double, _ dy: Double) -> StrokeGeometry {
    func shift(_ p: Point) -> Point { Point(x: p.x + dx, y: p.y + dy) }
    switch geometry {
    case .freehand(let points): return .freehand(points: points.map(shift))
    case .polygon(let points): return .polygon(points: points.map(shift))
    case .line(let from, let to): return .line(from: shift(from), to: shift(to))
    case .square(let x, let y, let side): return .square(x: x + dx, y: y + dy, side: side)
    case .triangle(let x, let y, let w, let h): return .triangle(x: x + dx, y: y + dy, w: w, h: h)
    case .circle(let cx, let cy, let r): return .circle(cx: cx + dx, cy: cy + dy, r: r)
    case .rightTriangle(let x0, let y0, let x1, let y1):
        return .rightTriangle(x0: x0 + dx, y0: y0 + dy, x1: x1 + dx, y1: y1 + dy)
    }
}

/// Scale geometry by `factor` around `origin` (for selection resize).
public func scaleGeometry(_ geometry: StrokeGeometry, _ origin: Point, _ factor: Double) -> StrokeGeometry {
    func s(_ p: Point) -> Point {
        Point(x: origin.x + (p.x - origin.x) * factor, y: origin.y + (p.y - origin.y) * factor)
    }
    switch geometry {
    case .freehand(let points): return .freehand(points: points.map(s))
    case .polygon(let points): return .polygon(points: points.map(s))
    case .line(let from, let to): return .line(from: s(from), to: s(to))
    case .square(let x, let y, let side):
        let p = s(Point(x: x, y: y))
        return .square(x: p.x, y: p.y, side: side * factor)
    case .triangle(let x, let y, let w, let h):
        let p = s(Point(x: x, y: y))
        return .triangle(x: p.x, y: p.y, w: w * factor, h: h * factor)
    case .circle(let cx, let cy, let r):
        let c = s(Point(x: cx, y: cy))
        return .circle(cx: c.x, cy: c.y, r: r * factor)
    case .rightTriangle(let x0, let y0, let x1, let y1):
        let a = s(Point(x: x0, y: y0))
        let b = s(Point(x: x1, y: y1))
        return .rightTriangle(x0: a.x, y0: a.y, x1: b.x, y1: b.y)
    }
}

/// The first point of a stroke's geometry (where the pen went down).
public func firstPoint(_ geometry: StrokeGeometry) -> Point? {
    if case .circle(let cx, let cy, _) = geometry { return Point(x: cx, y: cy) }
    return outlinePolyline(geometry).first
}
