// SPDX-License-Identifier: AGPL-3.0-or-later

/// What a double-click or double-tap at P does (spec §8.1 steps 1–2, §8.3).
/// Mirrors web/src/app/_lib/board/engine/activation.ts.
///
/// 1. A text box contains P: remove click specks inside it, switch to Text,
///    deactivate any image and edit that box.
/// 2. Else an image contains P (topmost first): make it active, stop editing
///    text, remove click specks inside it, and delete the most recently
///    created text box if it is empty with its top-left inside the image
///    (the first click made it in the Text tool).
///
/// The removals are one undo step together with opening the box or image.
/// Returns whether anything was hit.
///
/// Step 1 looks only at boxes with text: an empty box under P is the one the
/// double-click's own clicks just made in the Text tool, which step 2 removes.
@discardableResult
public func activateAt(_ engine: BoardEngine, _ point: Point, _ openStroke: Stroke?) -> Bool {
    let board = engine.board
    let now = engine.clock.now
    var candidates: [(stroke: Stroke, zoom: Double)] = []
    if let openStroke { candidates.append((openStroke, engine.camera.zoom)) }
    for item in engine.recent.list() where now - item.at <= RECENT_WINDOW_MS { candidates.append((item.stroke, item.zoom)) }

    // Text boxes are hit at the size they are shown (rendered LaTeX).
    let shown = engine.hitBoard.texts
    if let box = shown.last(where: { !isBlankText($0) && pointInRect(point, x: $0.x, y: $0.y, width: $0.width, height: $0.height) }) {
        // Someone else is typing in it (collaboration §6.2): the toast, and nothing else.
        if engine.refuseLockedText(box.id) { return true }
        engine.commit(withoutStrokes(board, speckIds(candidates, x: box.x, y: box.y, width: box.width, height: box.height)))
        engine.setTool(.text)
        engine.ui.set { $0.activeImageId = nil }
        engine.setEditingText(box.id)
        return true
    }

    if let image = imageAt(board, point) {
        var next = withoutStrokes(board, speckIds(candidates, x: image.x, y: image.y, width: image.width, height: image.height))
        if let newest = next.texts.last, isBlankText(newest), newest.x >= image.x, newest.x <= image.x + image.width,
           newest.y >= image.y, newest.y <= image.y + image.height {
            next.texts.removeLast()
        }
        engine.commit(next)
        engine.setEditingText(nil)
        engine.ui.set { $0.activeImageId = image.id }
        return true
    }

    return false
}

private func withoutStrokes(_ board: Board, _ ids: Set<String>) -> Board {
    if ids.isEmpty { return board }
    var next = board
    next.strokes = board.strokes.filter { !ids.contains($0.id) }
    return next
}
