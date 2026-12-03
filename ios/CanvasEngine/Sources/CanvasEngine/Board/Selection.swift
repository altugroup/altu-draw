// SPDX-License-Identifier: AGPL-3.0-or-later

/// The Select tool's maths (spec §9.7): what a press hits, what a marquee
/// catches, the selection's frame, and moving, scaling and deleting the
/// selected items. Pure; all lengths in board units unless named `…Px`.
/// Mirrors web/src/app/_lib/board/selection.ts.
///
/// A selection is a list of item ids. Ids are unique across all three
/// collections, so one flat list is enough.

/// A press reaches ink this far (screen px) beyond half its width.
public let SELECT_REACH_PX = 8.0
/// The frame's smaller side never shrinks below this on screen.
public let MIN_SELECTION_SIDE_PX = 12.0

private func boxRect(x: Double, y: Double, width: Double, height: Double) -> Rect {
    Rect(minX: x, minY: y, maxX: x + width, maxY: y + height)
}

private func boxRect(_ box: TextBox) -> Rect { boxRect(x: box.x, y: box.y, width: box.width, height: box.height) }
private func boxRect(_ box: BoardImage) -> Rect { boxRect(x: box.x, y: box.y, width: box.width, height: box.height) }

@inline(__always)
private func inRect(_ p: Point, _ r: Rect) -> Bool { p.x >= r.minX && p.x <= r.maxX && p.y >= r.minY && p.y <= r.maxY }

// ── Press hit-test ─────────────────────────────────────────────────────

/// Whether a press at `p` lands on the stroke's ink (or its fill).
public func pressHitsStroke(_ stroke: Stroke, _ p: Point, _ zoom: Double) -> Bool {
    let reach = SELECT_REACH_PX / zoom + stroke.width / 2
    let box = padRect(geometryBounds(stroke.geometry), reach)
    if !inRect(p, box) { return false }
    if segmentToStrokeDistance(stroke, p, p) <= reach { return true }
    return stroke.fill != nil && fillContains(stroke, p)
}

/// The item a Select press at `p` picks, topmost first: a text box, then an
/// image in front of the ink, then ink, then an image behind the ink.
public func selectHitAt(_ board: Board, _ p: Point, _ zoom: Double) -> String? {
    if let box = board.texts.last(where: { inRect(p, boxRect($0)) }) { return box.id }
    func topmostImage(_ images: [BoardImage]) -> String? { images.last { inRect(p, boxRect($0)) }?.id }
    if let front = topmostImage(imagesInLayer(board.images, .front)), !front.isEmpty { return front }
    if let stroke = board.strokes.last(where: { pressHitsStroke($0, p, zoom) }) { return stroke.id }
    return topmostImage(imagesInLayer(board.images, .behind))
}

// ── Marquee ────────────────────────────────────────────────────────────

/// Whether segment a–b meets the rectangle (inside or crossing an edge).
public func segmentMeetsRect(_ a: Point, _ b: Point, _ r: Rect) -> Bool {
    if inRect(a, r) || inRect(b, r) { return true }
    let corners = [Point(x: r.minX, y: r.minY), Point(x: r.maxX, y: r.minY), Point(x: r.maxX, y: r.maxY), Point(x: r.minX, y: r.maxY)]
    for index in 0..<4 where segmentDistance(a, b, corners[index], corners[(index + 1) % 4]) == 0 { return true }
    return false
}

/// Whether the stroke's drawn outline intersects the rectangle or lies inside
/// it, by its geometry (spec §9.7, §18.15). A circle counts only by its ring:
/// a rectangle drawn wholly inside a circle does not catch it.
public func strokeMeetsRect(_ stroke: Stroke, _ rect: Rect) -> Bool {
    let r = padRect(rect, stroke.width / 2)
    let geometry = stroke.geometry
    if !rectsOverlap(geometryBounds(geometry), r) { return false }
    if case .circle(let cx, let cy, let radius) = geometry {
        let c = Point(x: cx, y: cy)
        let nearest = Point(x: jsMin(jsMax(c.x, r.minX), r.maxX), y: jsMin(jsMax(c.y, r.minY), r.maxY))
        let near = distance(c, nearest)
        var far = -Double.infinity
        for corner in [Point(x: r.minX, y: r.minY), Point(x: r.maxX, y: r.minY), Point(x: r.maxX, y: r.maxY), Point(x: r.minX, y: r.maxY)] {
            far = jsMax(far, distance(c, corner))
        }
        return near <= radius && radius <= far
    }
    let points = outlinePolyline(geometry)
    if points.count == 1 { return inRect(points[0], r) }
    if points.count > 1 {
        for index in 1..<points.count where segmentMeetsRect(points[index - 1], points[index], r) { return true }
    }
    return false
}

/// Every item a marquee over `rect` selects.
public func marqueeSelection(_ board: Board, _ rect: Rect) -> [String] {
    var ids: [String] = []
    for stroke in board.strokes where strokeMeetsRect(stroke, rect) { ids.append(stroke.id) }
    for box in board.texts where rectsOverlap(boxRect(box), rect) { ids.append(box.id) }
    for image in board.images where rectsOverlap(boxRect(image), rect) { ids.append(image.id) }
    return ids
}

/// The normalised rectangle between two corner points.
public func rectFromPoints(_ a: Point, _ b: Point) -> Rect {
    Rect(minX: jsMin(a.x, b.x), minY: jsMin(a.y, b.y), maxX: jsMax(a.x, b.x), maxY: jsMax(a.y, b.y))
}

// ── Selected content ───────────────────────────────────────────────────

/// The selected items, in board order.
public func selectedContent(_ board: Board, _ ids: [String]) -> BoardContent {
    let set = Set(ids)
    return BoardContent(
        images: board.images.filter { set.contains($0.id) },
        strokes: board.strokes.filter { set.contains($0.id) },
        texts: board.texts.filter { set.contains($0.id) }
    )
}

/// The selection frame: the selected items' combined (padded) box.
public func selectionBounds(_ board: Board, _ ids: [String]) -> Rect? {
    ids.isEmpty ? nil : contentBounds(selectedContent(board, ids))
}

/// Only the ids that still exist on the board.
public func existingIds(_ board: Board, _ ids: [String]) -> [String] {
    var all = Set<String>()
    for item in board.strokes { all.insert(item.id) }
    for item in board.texts { all.insert(item.id) }
    for item in board.images { all.insert(item.id) }
    return ids.filter { all.contains($0) }
}

// ── Transforms ─────────────────────────────────────────────────────────

private func mapSelected(
    _ board: Board, _ ids: [String], image: (BoardImage) -> BoardImage, stroke: (Stroke) -> Stroke, text: (TextBox) -> TextBox
) -> Board {
    let set = Set(ids)
    var next = board
    next.images = board.images.map { set.contains($0.id) ? image($0) : $0 }
    next.strokes = board.strokes.map { set.contains($0.id) ? stroke($0) : $0 }
    next.texts = board.texts.map { set.contains($0.id) ? text($0) : $0 }
    return next
}

/// The selected items moved by (dx, dy).
public func moveItems(_ board: Board, _ ids: [String], _ dx: Double, _ dy: Double) -> Board {
    if dx == 0 && dy == 0 { return board }
    return mapSelected(
        board, ids,
        image: { var item = $0; item.x += dx; item.y += dy; return item },
        stroke: { var item = $0; item.geometry = translateGeometry(item.geometry, dx, dy); return item },
        text: { var item = $0; item.x += dx; item.y += dy; return item }
    )
}

/// A stroke's precision after scaling by `factor` (spec/board-format.md
/// §4.2): shrinking raises it by the smallest k with 2^k ≥ 1/factor, capped
/// at 24, so the smaller stroke keeps its detail. Enlarging leaves it.
public func precisionAfterScale(_ precision: Int, _ factor: Double) -> Int {
    if !(factor > 0) || factor >= 1 { return precision }
    var k = 0
    var power = 1.0
    while power * factor < 1 && k < 40 {
        power *= 2
        k += 1
    }
    return min(24, precision + k)
}

/// The selected items scaled by `factor` around `origin`: point positions,
/// stroke widths, text boxes (position, size, font size) and images.
public func scaleItems(_ board: Board, _ ids: [String], _ origin: Point, _ factor: Double) -> Board {
    if factor == 1 { return board }
    func s(_ x: Double, _ y: Double) -> Point {
        Point(x: origin.x + (x - origin.x) * factor, y: origin.y + (y - origin.y) * factor)
    }
    return mapSelected(
        board, ids,
        image: {
            var item = $0
            let p = s(item.x, item.y)
            item.x = p.x
            item.y = p.y
            item.height *= factor
            item.width *= factor
            return item
        },
        stroke: {
            var item = $0
            item.geometry = scaleGeometry(item.geometry, origin, factor)
            if let precision = item.precision { item.precision = precisionAfterScale(precision, factor) }
            item.width *= factor
            return item
        },
        text: {
            var item = $0
            let p = s(item.x, item.y)
            item.x = p.x
            item.y = p.y
            item.fontSize *= factor
            item.height *= factor
            item.width *= factor
            return item
        }
    )
}

/// The board without the given items.
public func deleteItems(_ board: Board, _ ids: [String]) -> Board {
    if ids.isEmpty { return board }
    let set = Set(ids)
    var next = board
    next.images = board.images.filter { !set.contains($0.id) }
    next.strokes = board.strokes.filter { !set.contains($0.id) }
    next.texts = board.texts.filter { !set.contains($0.id) }
    return next
}

/// Add content to the board (strokes on top, texts last, images kept as given).
public func addContent(_ board: Board, _ content: BoardContent) -> Board {
    var next = board
    next.images += content.images
    next.strokes += content.strokes
    next.texts += content.texts
    return next
}

/// Every id in the content.
public func contentIds(_ content: BoardContent) -> [String] {
    content.strokes.map(\.id) + content.texts.map(\.id) + content.images.map(\.id)
}

/// Uniform scale for a corner drag (spec §9.7): the pointer's projection onto
/// the frame's diagonal from the fixed `origin` to the dragged `corner`.
/// Never flips, and stops when the smaller side reaches `minSide`.
public func cornerScale(_ origin: Point, _ corner: Point, _ pointer: Point, _ frame: Rect, _ minSide: Double) -> Double {
    let d = Point(x: corner.x - origin.x, y: corner.y - origin.y)
    let lengthSq = d.x * d.x + d.y * d.y
    if lengthSq == 0 { return 1 }
    let raw = ((pointer.x - origin.x) * d.x + (pointer.y - origin.y) * d.y) / lengthSq
    let smaller = jsMin(frame.maxX - frame.minX, frame.maxY - frame.minY)
    // A frame already below the limit is never forced bigger.
    let min = smaller > 0 ? jsMin(1, minSide / smaller) : 0
    return jsMax(jsMax(raw, min), 1e-6)
}
