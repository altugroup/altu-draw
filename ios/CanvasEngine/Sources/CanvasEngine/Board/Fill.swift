// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// The Fill tool's maths (spec §9.5): which strokes are closed, the region a
/// fill covers (even-odd, a freehand outline closed with a straight line) and
/// the smallest filled region under a point. Pure.
/// Mirrors web/src/app/_lib/board/fill.ts.

/// Whether a freehand stroke's ends are close enough to count as closed.
private func freehandCloses(_ stroke: Stroke, _ points: [Point]) -> Bool {
    if points.count < 3 { return false }
    // The stroke's painted box: its points padded by half the line width.
    let box = padRect(geometryBounds(stroke.geometry), stroke.width / 2)
    let diagonal = hypot(box.maxX - box.minX, box.maxY - box.minY)
    let first = points[0]
    let last = points[points.count - 1]
    let gap = hypot(last.x - first.x, last.y - first.y)
    return gap <= jsMax(2 * stroke.width, 0.2 * diagonal)
}

/// Whether the stroke encloses an area a tap can fill.
public func isFillable(_ stroke: Stroke) -> Bool {
    switch stroke.geometry {
    case .line: return false
    case .circle(_, _, let r): return r > 0
    case .freehand(let points): return freehandCloses(stroke, points)
    default: return true
    }
}

/// Even-odd point-in-polygon; the polygon is closed implicitly.
public func pointInPolygonEvenOdd(_ p: Point, _ polygon: [Point]) -> Bool {
    var inside = false
    var j = polygon.count - 1
    for i in 0..<polygon.count {
        let a = polygon[i]
        let b = polygon[j]
        if (a.y > p.y) != (b.y > p.y) {
            let x = a.x + ((p.y - a.y) * (b.x - a.x)) / (b.y - a.y)
            if p.x < x { inside.toggle() }
        }
        j = i
    }
    return inside
}

/// Whether `p` lies in the region the stroke's fill covers.
public func fillContains(_ stroke: Stroke, _ p: Point) -> Bool {
    switch stroke.geometry {
    case .circle(let cx, let cy, let r): return hypot(p.x - cx, p.y - cy) <= r
    case .line: return false
    default: return pointInPolygonEvenOdd(p, outlinePolyline(stroke.geometry))
    }
}

/// The enclosed area (shoelace; a self-crossing loop counts its net area).
public func regionArea(_ geometry: StrokeGeometry) -> Double {
    if case .circle(_, _, let r) = geometry { return Double.pi * r * r }
    if case .line = geometry { return 0 }
    let points = outlinePolyline(geometry)
    var sum = 0.0
    var j = points.count - 1
    for i in 0..<points.count {
        sum += (points[j].x + points[i].x) * (points[j].y - points[i].y)
        j = i
    }
    let area = abs(sum / 2)
    if area > 0 { return area }
    // Degenerate (e.g. a figure eight that cancels out): use the box.
    let box = geometryBounds(geometry)
    return (box.maxX - box.minX) * (box.maxY - box.minY)
}

/// The index of the smallest-area fillable stroke whose region contains `p`.
func fillTargetIndex(_ board: Board, _ p: Point) -> Int? {
    var best: Int?
    var bestArea = Double.infinity
    for (index, stroke) in board.strokes.enumerated() {
        let box = geometryBounds(stroke.geometry)
        if p.x < box.minX || p.x > box.maxX || p.y < box.minY || p.y > box.maxY { continue }
        if !isFillable(stroke) || !fillContains(stroke, p) { continue }
        let area = regionArea(stroke.geometry)
        if area < bestArea {
            best = index
            bestArea = area
        }
    }
    return best
}

/// The smallest-area fillable stroke whose region contains `p`, or nil.
public func fillTargetAt(_ board: Board, _ p: Point) -> Stroke? {
    fillTargetIndex(board, p).map { board.strokes[$0] }
}

/// The board after a fill tap at `p` with `color`, or nil when nothing
/// changes (no target, or the same colour again). (The TypeScript returns
/// the same board object for "nothing changes".)
public func applyFill(_ board: Board, _ p: Point, _ color: String) -> Board? {
    guard let index = fillTargetIndex(board, p), board.strokes[index].fill != color else { return nil }
    var next = board
    next.strokes[index].fill = color
    return next
}
