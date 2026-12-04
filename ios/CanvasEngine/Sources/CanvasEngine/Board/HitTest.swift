// SPDX-License-Identifier: AGPL-3.0-or-later

/// Pure hit-testing against board items. All distances are board units; the
/// callers convert screen-px reaches with the zoom.
/// Mirrors web/src/app/_lib/board/hitTest.ts.

/// Shortest distance from segment a–b to the stroke's outline (spec §6.7).
public func segmentToStrokeDistance(_ stroke: Stroke, _ a: Point, _ b: Point) -> Double {
    if case .circle(let cx, let cy, let r) = stroke.geometry {
        // The ring only: the inside of a circle is not part of it.
        return segmentToRingDistance(a, b, Point(x: cx, y: cy), r)
    }
    let outline = outlinePolyline(stroke.geometry)
    if outline.count == 1 { return segmentDistance(a, b, outline[0], outline[0]) }
    var best = Double.infinity
    if outline.count > 1 {
        for index in 1..<outline.count {
            let d = segmentDistance(a, b, outline[index - 1], outline[index])
            if d < best {
                best = d
                if best == 0 { break }
            }
        }
    }
    return best
}

/// Whether a sweep segment with `radius` reach touches the stroke.
public func sweepTouchesStroke(_ stroke: Stroke, _ a: Point, _ b: Point, _ radius: Double) -> Bool {
    segmentToStrokeDistance(stroke, a, b) <= radius + stroke.width / 2
}

/// Shortest distance from segment a–b to a text box's rectangle, the inside
/// included: 0 when the segment touches or enters the box (spec §6.7).
public func segmentToBoxDistance(x: Double, y: Double, width: Double, height: Double, _ a: Point, _ b: Point) -> Double {
    if pointInRect(a, x: x, y: y, width: width, height: height) || pointInRect(b, x: x, y: y, width: width, height: height) {
        return 0
    }
    let corners = [
        Point(x: x, y: y),
        Point(x: x + width, y: y),
        Point(x: x + width, y: y + height),
        Point(x: x, y: y + height),
    ]
    var best = Double.infinity
    for index in 0..<4 {
        best = jsMin(best, segmentDistance(a, b, corners[index], corners[(index + 1) % 4]))
        if best == 0 { break }
    }
    return best
}

/// Whether a sweep segment with `radius` reach touches the text box.
public func sweepTouchesTextBox(_ box: TextBox, _ a: Point, _ b: Point, _ radius: Double) -> Bool {
    segmentToBoxDistance(x: box.x, y: box.y, width: box.width, height: box.height, a, b) <= radius
}

/// A click artifact (spec §6.5): a stroke whose points span at most 8 × 8
/// screen px at the zoom it was drawn at.
public func isClickArtifact(_ stroke: Stroke, _ zoomWhenDrawn: Double) -> Bool {
    let bounds = geometryBounds(stroke.geometry)
    let limit = 8 / zoomWhenDrawn
    return bounds.maxX - bounds.minX <= limit && bounds.maxY - bounds.minY <= limit
}

/// Edges are inside.
public func pointInRect(_ p: Point, x: Double, y: Double, width: Double, height: Double) -> Bool {
    p.x >= x && p.x <= x + width && p.y >= y && p.y <= y + height
}

/// The topmost text box containing `p` (later boxes sit above).
public func textBoxAt(_ board: Board, _ p: Point) -> TextBox? {
    board.texts.last { pointInRect(p, x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
}

/// The topmost image containing `p`, front layer first.
public func imageAt(_ board: Board, _ p: Point) -> BoardImage? {
    imagesBackToFront(board.images).last { pointInRect(p, x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
}
