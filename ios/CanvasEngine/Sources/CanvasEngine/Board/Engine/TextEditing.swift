// SPDX-License-Identifier: AGPL-3.0-or-later

/// Text box operations (spec §9.6) on top of the engine's change groups:
/// creating a box is one step, and a typing session is one step (committed
/// when editing stops or after 1 s without typing, amended while it goes on).
/// Mirrors web/src/app/_lib/board/engine/textEditing.ts.

/// Make a new, empty box at `at` and start editing it.
@discardableResult
public func createTextAt(_ engine: BoardEngine, _ at: Point) -> TextBox {
    let state = engine.state
    let box = newTextBox(at, state.color, state.size, engine.camera.zoom, createId: engine.createId)
    engine.noteLocalText(box.id)
    engine.ui.set { $0.activeImageId = nil }
    var next = engine.board
    next.texts.append(box)
    engine.commit(next)
    engine.setEditingText(box.id)
    return box
}

/// T: switch to Text and make a box at the last pointer position.
public func createTextAtPointer(_ engine: BoardEngine) {
    engine.setTool(.text)
    createTextAt(engine, engine.placementPoint())
}

/// The text of a box being edited changed.
public func setText(_ engine: BoardEngine, _ id: String, _ text: String) {
    guard var box = engine.board.texts.first(where: { $0.id == id }), !box.text.utf16.elementsEqual(text.utf16) else { return }
    box.text = text
    engine.changeLive(replaceText(engine.board, box), "text:\(id)")
}

/// The box's content needs `height` board units: grow (never shrink).
public func growText(_ engine: BoardEngine, _ id: String, _ height: Double) {
    guard var box = engine.board.texts.first(where: { $0.id == id }), !(height <= box.height + 0.01) else { return }
    let key = engine.groupKey.flatMap { $0.hasSuffix(":\(id)") ? $0 : nil } ?? "text:\(id)"
    box.height = height
    engine.changeLive(replaceText(engine.board, box), key)
}

/// Delete a box as one step (toolbar Delete while it is being edited).
public func deleteText(_ engine: BoardEngine, _ id: String) {
    engine.endGroup()
    engine.ui.set { $0.editingTextId = nil }
    var next = engine.board
    next.texts = engine.board.texts.filter { $0.id != id }
    engine.commit(next)
}
