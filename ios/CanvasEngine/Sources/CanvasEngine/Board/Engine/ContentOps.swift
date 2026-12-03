// SPDX-License-Identifier: AGPL-3.0-or-later

/// Operations on whole pieces of board content: deleting the selection or
/// the active item, copying, placing pasted content and stickers, and moving
/// the active image between layers.
/// Mirrors web/src/app/_lib/board/engine/contentOps.ts.

private func rectBox(_ rect: Rect) -> Bounds {
    Bounds(height: rect.maxY - rect.minY, width: rect.maxX - rect.minX, x: rect.minX, y: rect.minY)
}

/// Stable key for "this exact selection" (the sticker pill's saved state):
/// the ids sorted by UTF-16 code unit, joined by commas.
public func selectionKey(_ ids: [String]) -> String {
    ids.sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) }.joined(separator: ",")
}

/// Delete the selection as one step.
@discardableResult
public func deleteSelection(_ engine: BoardEngine) -> Bool {
    let ids = engine.state.selection
    if ids.isEmpty { return false }
    engine.commit(deleteItems(engine.board, ids))
    engine.ui.set { $0.selection = [] }
    return true
}

/// The toolbar Delete button: the edited box, the active image, or the selection.
public func deleteActive(_ engine: BoardEngine) {
    let state = engine.state
    if let editing = state.editingTextId {
        deleteText(engine, editing)
    } else if state.activeImageId != nil {
        engine.deleteActiveImage()
    } else if !state.selection.isEmpty {
        deleteSelection(engine)
    }
}

/// `[` / `]` and the layer buttons: move the active image one step.
public func moveActiveImageLayer(_ engine: BoardEngine, _ direction: Int) {
    guard let id = engine.state.activeImageId, let moved = moveLayer(engine.board.images, id, direction) else { return }
    var next = engine.board
    next.images = engine.board.images.map { $0.id == id ? moved : $0 }
    engine.commit(next)
}

/// Put copied or sticker content (top-left at 0, 0; `width` × `height`) on
/// the board centred on `center`, with fresh ids, as one step; then switch
/// to Select with the new items selected. Pasted images keep their layer and
/// their order among themselves, in front of what is already in that layer.
public func placeContent(_ engine: BoardEngine, _ source: BoardContent, width: Double, height: Double, _ center: Point) {
    let moved = translateContent(source, center.x - width / 2, center.y - height / 2, freshIds: true, createId: engine.createId)
    let board = engine.board
    var images: [BoardImage] = []
    for layer in [ImageLayer.behind, .front] {
        let base = frontOrder(board.images, layer)
        let inLayer = moved.images.filter { $0.layer == layer }.stableSorted { $0.order < $1.order }
        for (index, image) in inLayer.enumerated() {
            var placed = image
            placed.order = base + Double(index)
            images.append(placed)
        }
    }
    let content = BoardContent(images: images, strokes: moved.strokes, texts: moved.texts)
    engine.commit(addContent(board, content))
    engine.ui.set { $0.activeImageId = nil }
    engine.setEditingText(nil)
    engine.setTool(.select)
    engine.select(contentIds(content))
}

/// Place a sticker centred on `center`.
public func placeSticker(_ engine: BoardEngine, _ sticker: Sticker, _ center: Point) {
    placeContent(engine, sticker.content, width: sticker.width, height: sticker.height, center)
}

/// Copy the selection to the board clipboard; returns the marker text for
/// the system clipboard.
public func copySelection(_ engine: BoardEngine, _ clipboard: BoardClipboard) -> String? {
    let ids = engine.state.selection
    guard let bounds = selectionBounds(engine.board, ids) else { return nil }
    return clipboard.copy(selectedContent(engine.board, ids), rectBox(bounds), now: engine.clock.now, createId: engine.createId)
}

/// The selection as a new sticker with this number (the store keeps it).
///
/// A sticker's id is a uuid, not an item id: it is the key of its row on
/// the server (web: `createSticker` uses `createId`, not `createItemId`).
public func stickerOfSelection(_ engine: BoardEngine, number: Int, createId: IdSource = createUuid) -> Sticker? {
    let ids = engine.state.selection
    guard let bounds = selectionBounds(engine.board, ids) else { return nil }
    return createSticker(selectedContent(engine.board, ids), rectBox(bounds), number, now: engine.clock.now, createId: createId)
}
