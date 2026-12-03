// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Hold-to-snap shape recognition (spec §7).
/// Mirrors web/src/app/_lib/shapeSnap.ts, statement for statement, so the two
/// give the same numbers (fixtures/logic/holdToSnap).

/// How long the pen must rest at the end of a stroke before it snaps.
public let SHAPE_SNAP_HOLD_MS = 500.0
/// Screen pixels the pen may wander while still counting as holding.
public let SHAPE_SNAP_HOLD_TOLERANCE_PX = 6.0

public enum SnapShapeKind: String, Equatable, Sendable {
    case line, circle, triangle, rectangle
}

/// What a held stroke snapped to. Lines and circles keep following the pen
/// until it lifts; a triangle or rectangle is a closed polygon (first corner
/// repeated last) and is frozen.
public struct SnappedShape: Equatable, Sendable {
    public var geometry: StrokeGeometry
    public var shape: SnapShapeKind

    public init(geometry: StrokeGeometry, shape: SnapShapeKind) {
        self.geometry = geometry
        self.shape = shape
    }
}

/// Recognise a hand-drawn straight line, circle, triangle or rectangle.
///
/// `minSize` is in board units — anything smaller is a dot or a letter, not a
/// shape, and stays as drawn. Returns nil when the stroke is none of these.
public func recognizeShape(_ rawPoints: [Point], _ minSize: Double) -> SnappedShape? {
    if rawPoints.count < 3 { return nil }

    let pathLength = getPathLength(rawPoints)
    if pathLength < minSize { return nil }

    // Hands draw unevenly: slow at the start and end (and the hold itself
    // piles up samples at one spot), fast in the middle. Even spacing stops
    // those clusters from dragging the fit towards them.
    let points = resample(rawPoints, 64)
    let start = points[0]
    let end = points[points.count - 1]

    // Line: the ends are nearly as far apart as the path is long, and no
    // point strays far from the chord between them.
    let chord = hypot(end.x - start.x, end.y - start.y)
    if chord >= minSize && pathLength / chord < 1.25 {
        var deviation = -Double.infinity
        for point in points { deviation = jsMax(deviation, distanceToLine(point, start, end)) }
        if deviation <= jsMax(chord * 0.12, minSize * 0.3) {
            return SnappedShape(geometry: .line(from: start, to: end), shape: .line)
        }
    }

    if let polygon = recognizePolygon(points, pathLength, minSize) { return polygon }

    // Circle: least-squares fit, then require the outline to hug it and the
    // pen to have gone most of the way round (a "C" or an arc stays as drawn).
    guard let fit = fitCircle(points) else { return nil }
    if fit.radius * 2 < minSize * 1.5 { return nil }
    // `!(a >= b)` rather than `a < b` would differ for NaN; the web returns
    // null only on `<`, and a NaN radius fails the residual test below.
    let center = fit.center
    let radius = fit.radius

    var sum = 0.0
    for point in points {
        let d = hypot(point.x - center.x, point.y - center.y) - radius
        sum += d * d
    }
    let residual = (sum / Double(points.count)).squareRoot()
    if residual / radius > 0.2 { return nil }

    var swept = 0.0
    for index in 1..<points.count {
        var delta = atan2(points[index].y - center.y, points[index].x - center.x)
            - atan2(points[index - 1].y - center.y, points[index - 1].x - center.x)
        if delta > Double.pi { delta -= Double.pi * 2 }
        if delta < -Double.pi { delta += Double.pi * 2 }
        swept += delta
    }
    let gap = hypot(end.x - start.x, end.y - start.y)
    if abs(swept) < Double.pi * 1.5 && gap > radius * 0.6 { return nil }

    return SnappedShape(geometry: .circle(cx: center.x, cy: center.y, r: radius), shape: .circle)
}

/// A closed outline with three or four straight sides. Corners are found by
/// Douglas–Peucker on the loop; each side must then be straight on its own,
/// which is what keeps a circle (whose "sides" bulge) out.
private func recognizePolygon(_ points: [Point], _ perimeter: Double, _ minSize: Double) -> SnappedShape? {
    let start = points[0]
    let end = points[points.count - 1]
    if hypot(end.x - start.x, end.y - start.y) > perimeter * 0.15 { return nil }

    // Begin the loop at the point farthest from the middle — always a corner
    // of a triangle or rectangle — so Douglas–Peucker never splits a side.
    let loop = Array(points.dropLast())
    var sumX = 0.0
    var sumY = 0.0
    for point in loop {
        sumX += point.x
        sumY += point.y
    }
    let mid = Point(x: sumX / Double(loop.count), y: sumY / Double(loop.count))
    var first = 0
    for (index, point) in loop.enumerated() {
        if hypot(point.x - mid.x, point.y - mid.y) > hypot(loop[first].x - mid.x, loop[first].y - mid.y) { first = index }
    }
    let ring = Array(loop[first...]) + Array(loop[..<first]) + [loop[first]]

    let keep = simplify(ring, perimeter * 0.045)
    // Drop corners that sit almost on the line between their neighbours, then
    // the closing duplicate. Corners are kept as indices into the ring (the
    // web finds them again with `indexOf`, by identity).
    let all = Array(keep.dropLast())
    var cornerIndices: [Int] = []
    for (index, at) in all.enumerated() {
        let before = ring[all[(index + all.count - 1) % all.count]]
        let after = ring[all[(index + 1) % all.count]]
        if distanceToLine(ring[at], before, after) > hypot(after.x - before.x, after.y - before.y) * 0.12 {
            cornerIndices.append(at)
        }
    }
    let corners = cornerIndices.map { ring[$0] }
    if corners.count != 3 && corners.count != 4 { return nil }

    // Every side must be straight: no stretch of the drawing between two
    // corners may bow away from the chord joining them.
    cornerIndices.append(ring.count - 1)
    for side in 0..<corners.count {
        let from = ring[cornerIndices[side]]
        let to = ring[cornerIndices[side + 1]]
        let length = hypot(to.x - from.x, to.y - from.y)
        if length < minSize * 0.5 { return nil }
        var index = cornerIndices[side]
        while index <= cornerIndices[side + 1] {
            if distanceToLine(ring[index], from, to) > length * 0.12 { return nil }
            index += 1
        }
    }

    if corners.count == 3 {
        let triangle = straightenTriangle(corners)
        return SnappedShape(geometry: .polygon(points: triangle + [triangle[0]]), shape: .triangle)
    }

    let rectangle = toRectangle(corners)
    return SnappedShape(geometry: .polygon(points: rectangle + [rectangle[0]]), shape: .rectangle)
}

/// `Math.sign(x) || 1`.
private func signOrOne(_ value: Double) -> Double {
    value > 0 ? 1 : value < 0 ? -1 : 1
}

/// Sides within ~12% of each other become an equilateral triangle.
private func straightenTriangle(_ corners: [Point]) -> [Point] {
    let sides = (0..<3).map { index -> Double in
        let next = corners[(index + 1) % 3]
        return hypot(next.x - corners[index].x, next.y - corners[index].y)
    }
    let mean = (sides[0] + sides[1] + sides[2]) / 3
    if sides.contains(where: { abs($0 - mean) / mean > 0.12 }) { return corners }

    let center = Point(x: (corners[0].x + corners[1].x + corners[2].x) / 3, y: (corners[0].y + corners[1].y + corners[2].y) / 3)
    let radius = mean / 3.0.squareRoot()
    // Keep the corner nearest straight up (or whichever the drawing used) and
    // lay the other two at 120° from it, rounding a near-level base to level.
    var angle = atan2(corners[0].y - center.y, corners[0].x - center.x)
    let step = (Double.pi * 2) / 3
    let snapped = jsRound((angle + Double.pi / 2) / step) * step - Double.pi / 2
    if abs(snapped - angle) < (8 * Double.pi) / 180 { angle = snapped }
    let turn = signOrOne(cross(corners[0], corners[1], corners[2]))
    return (0..<3).map { index in
        Point(
            x: center.x + cos(angle + turn * Double(index) * step) * radius,
            y: center.y + sin(angle + turn * Double(index) * step) * radius
        )
    }
}

/// The rectangle that best matches four drawn corners: its tilt is the mean
/// direction of the sides (folded onto 0–90°), rounded to level when it is
/// within 8°; sides within ~12% of each other make it a square.
private func toRectangle(_ corners: [Point]) -> [Point] {
    var sumCos = 0.0
    var sumSin = 0.0
    for (index, corner) in corners.enumerated() {
        let next = corners[(index + 1) % 4]
        let angle = atan2(next.y - corner.y, next.x - corner.x)
        // ×4 folds the four side directions of a rectangle onto one.
        sumCos += cos(angle * 4)
        sumSin += sin(angle * 4)
    }
    var tilt = atan2(sumSin, sumCos) / 4
    if abs(tilt) < (8 * Double.pi) / 180 { tilt = 0 }

    var cx = 0.0
    var cy = 0.0
    for point in corners {
        cx += point.x
        cy += point.y
    }
    let center = Point(x: cx / 4, y: cy / 4)
    let c = cos(tilt)
    let s = sin(tilt)
    let local = corners.map { point in
        (u: (point.x - center.x) * c + (point.y - center.y) * s, v: -(point.x - center.x) * s + (point.y - center.y) * c)
    }
    var halfWidth = local.reduce(0.0) { $0 + abs($1.u) } / 4
    var halfHeight = local.reduce(0.0) { $0 + abs($1.v) } / 4
    if abs(halfWidth - halfHeight) / jsMax(halfWidth, halfHeight) < 0.12 {
        halfHeight = (halfWidth + halfHeight) / 2
        halfWidth = halfHeight
    }

    // Walk the corners in the same direction the pen went round.
    let turn = signOrOne(cross(corners[0], corners[1], corners[2]))
    var signs: [(Double, Double)] = [(signOrOne(local[0].u), signOrOne(local[0].v))]
    for index in 1..<4 {
        let (u, v) = signs[index - 1]
        // Rotating a corner sign pair by ±90° steps to the neighbouring corner.
        signs.append(turn > 0 ? (-v, u) : (v, -u))
    }

    return signs.map { u, v in
        Point(x: center.x + u * halfWidth * c - v * halfHeight * s, y: center.y + u * halfWidth * s + v * halfHeight * c)
    }
}

private func cross(_ a: Point, _ b: Point, _ c: Point) -> Double {
    (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
}

/// Douglas–Peucker: the indices of the points worth keeping.
private func simplify(_ points: [Point], _ tolerance: Double) -> [Int] {
    var keep: Set<Int> = [0, points.count - 1]
    var stack: [(Int, Int)] = [(0, points.count - 1)]

    while let (from, to) = stack.popLast() {
        var farthest = -1
        var distance = tolerance
        var index = from + 1
        while index < to {
            let next = distanceToLine(points[index], points[from], points[to])
            if next > distance {
                distance = next
                farthest = index
            }
            index += 1
        }
        if farthest != -1 {
            keep.insert(farthest)
            stack.append((from, farthest))
            stack.append((farthest, to))
        }
    }

    return keep.sorted()
}

private func getPathLength(_ points: [Point]) -> Double {
    var length = 0.0
    if points.count > 1 {
        for index in 1..<points.count {
            length += hypot(points[index].x - points[index - 1].x, points[index].y - points[index - 1].y)
        }
    }
    return length
}

/// `count` points spaced evenly along the path.
private func resample(_ points: [Point], _ count: Int) -> [Point] {
    let step = getPathLength(points) / Double(count - 1)
    var result: [Point] = [points[0]]
    var carried = 0.0

    for index in 1..<points.count {
        var from = points[index - 1]
        let to = points[index]
        var segment = hypot(to.x - from.x, to.y - from.y)

        while carried + segment >= step && result.count < count {
            let t = (step - carried) / segment
            let point = Point(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)
            result.append(point)
            from = point
            segment = hypot(to.x - from.x, to.y - from.y)
            carried = 0
        }
        carried += segment
    }

    if result.count < count { result.append(points[points.count - 1]) }
    return result
}

/// Algebraic (Kåsa) least-squares circle through the points.
private func fitCircle(_ points: [Point]) -> (center: Point, radius: Double)? {
    let n = Double(points.count)
    let meanX = points.reduce(0.0) { $0 + $1.x } / n
    let meanY = points.reduce(0.0) { $0 + $1.y } / n
    var suu = 0.0
    var svv = 0.0
    var suv = 0.0
    var suuu = 0.0
    var svvv = 0.0
    var suvv = 0.0
    var svuu = 0.0

    for point in points {
        let u = point.x - meanX
        let v = point.y - meanY
        suu += u * u
        svv += v * v
        suv += u * v
        suuu += u * u * u
        svvv += v * v * v
        suvv += u * v * v
        svuu += v * u * u
    }

    let det = suu * svv - suv * suv
    if abs(det) < 1e-9 { return nil }
    let bu = (suuu + suvv) / 2
    let bv = (svvv + svuu) / 2
    let uc = (bu * svv - bv * suv) / det
    let vc = (bv * suu - bu * suv) / det
    let radius = (uc * uc + vc * vc + (suu + svv) / n).squareRoot()

    return (Point(x: meanX + uc, y: meanY + vc), radius)
}

private func distanceToLine(_ point: Point, _ start: Point, _ end: Point) -> Double {
    let dx = end.x - start.x
    let dy = end.y - start.y
    let length = hypot(dx, dy)
    if length == 0 { return hypot(point.x - start.x, point.y - start.y) }
    return abs(dy * point.x - dx * point.y + end.x * start.y - end.y * start.x) / length
}
