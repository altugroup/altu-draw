// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import XCTest
@testable import CanvasEngine

/// The engine's read-only mode (spec §17.8; `BoardEngine.setReadOnly`): a
/// real engine mounted with `mountBoard` and driven headless on a virtual
/// clock, as the session vectors are (`SessionRunner.swift`). Going
/// read-only wraps up what is in progress; from then on every change from
/// this device is refused, whichever tool, key or paste asks; pan, zoom and
/// changes from other devices still work.
final class ReadOnlyTests: XCTestCase {
    private final class Rig {
        let clock = VirtualClock()
        let engine: BoardEngine
        let mount: BoardMount
        /// History steps handed to the store.
        var commits = 0
        var saves = 0

        init(_ board: Board = Board(), touchscreen: Bool = false) {
            engine = BoardEngine(board, clock: clock, createId: countingIdSource())
            mount = mountBoard(engine, pencilOnly: PencilOnlyStore(state: PencilOnlyState()), touchscreen: touchscreen)
            mount.resize(width: 1024, height: 768, dpr: 1)
            engine.sync.commit = { [unowned self] _ in self.commits += 1 }
            engine.sync.saveSoon = { [unowned self] in self.saves += 1 }
        }

        deinit {
            mount.unmount()
            engine.dispose()
        }

        func event(_ kind: PointerKind, _ x: Double, _ y: Double, id: Int = 1, buttons: Int = 1, detail: Int = 0) -> PointerEvent {
            var event = PointerEvent(pointerId: id, kind: kind, position: Point(x: x, y: y))
            event.buttons = buttons
            event.detail = detail
            return event
        }

        func down(_ kind: PointerKind, _ x: Double, _ y: Double, id: Int = 1) { mount.pointerDown(event(kind, x, y, id: id, detail: 1)) }
        func move(_ kind: PointerKind, _ x: Double, _ y: Double, id: Int = 1) { mount.pointerMove(event(kind, x, y, id: id)) }
        func up(_ kind: PointerKind, _ x: Double, _ y: Double, id: Int = 1) { mount.pointerUp(event(kind, x, y, id: id, buttons: 0)) }

        /// Press at `from`, drag to `to` in steps, lift.
        func drag(_ kind: PointerKind, from: Point, to: Point, id: Int = 1) {
            down(kind, from.x, from.y, id: id)
            for step in 1...8 {
                let t = Double(step) / 8
                clock.advance(8)
                move(kind, from.x + (to.x - from.x) * t, from.y + (to.y - from.y) * t, id: id)
            }
            up(kind, to.x, to.y, id: id)
            // Past the double-tap and click-speck windows.
            clock.advance(700)
        }

        func click(_ kind: PointerKind, _ x: Double, _ y: Double) {
            down(kind, x, y)
            up(kind, x, y)
            clock.advance(700)
        }

        @discardableResult
        func key(_ key: String, meta: Bool = false, shift: Bool = false) -> Bool {
            mount.keyDown(KeyEvent(key: key, metaKey: meta, shiftKey: shift))
        }
    }

    private func line(_ id: String, y: Double = 100) -> Stroke {
        Stroke(color: "#ffffff", geometry: .line(from: Point(x: 100, y: y), to: Point(x: 300, y: y)), id: id, width: 4)
    }

    private func square(_ id: String) -> Stroke {
        Stroke(color: "#ffffff", geometry: .square(x: 400, y: 300, side: 100), id: id, width: 4)
    }

    private func text(_ id: String) -> TextBox {
        TextBox(color: "#ffffff", fontSize: 20, height: 40, id: id, text: "Hello", width: 200, x: 600, y: 100)
    }

    private func image(_ id: String) -> BoardImage {
        BoardImage(
            file: FileRef(format: .png, hash: "abc", height: 10, width: 10), height: 100, id: id, layer: .behind, order: 0, width: 100,
            x: 700, y: 400
        )
    }

    private func sticker() -> Sticker {
        var stroke = line("sticker-stroke", y: 10)
        stroke.geometry = .line(from: Point(x: 0, y: 10), to: Point(x: 50, y: 10))
        return Sticker(createdAt: 0, height: 20, id: "sticker", images: [], number: 1, strokes: [stroke], texts: [], width: 50)
    }

    // ── The flag ───────────────────────────────────────────────────────

    func testAnEngineStartsEditable() {
        let rig = Rig()
        XCTAssertFalse(rig.engine.readOnly)
        rig.engine.setReadOnly(true)
        XCTAssertTrue(rig.engine.readOnly)
        rig.engine.setReadOnly(false)
        XCTAssertFalse(rig.engine.readOnly)
    }

    // ── Refused: every way of changing the board ───────────────────────

    func testDrawingIsRefused() {
        let rig = Rig()
        rig.engine.setReadOnly(true)
        for kind in [PointerKind.mouse, .pen, .touch] {
            rig.drag(kind, from: Point(x: 200, y: 200), to: Point(x: 400, y: 300))
        }
        XCTAssertEqual(rig.engine.board, Board())
        XCTAssertNil(rig.engine.localLive)
        XCTAssertEqual(rig.engine.historyPosition.length, 1)
        XCTAssertEqual(rig.commits, 0)
        XCTAssertEqual(rig.saves, 0)

        // A stroke set from outside the input layer is refused as well.
        rig.engine.setLocalLive(line("live"))
        XCTAssertNil(rig.engine.localLive)
    }

    func testErasingIsRefused() {
        let board = Board(strokes: [line("a")])
        let rig = Rig(board)
        rig.engine.setBrush(.eraser)
        rig.engine.setReadOnly(true)
        rig.drag(.pen, from: Point(x: 200, y: 50), to: Point(x: 200, y: 150))
        XCTAssertEqual(rig.engine.board, board)

        // The sweep's in-place change is refused at the engine itself.
        rig.engine.setLiveBoard(Board())
        XCTAssertEqual(rig.engine.board, board)
        XCTAssertEqual(rig.saves, 0)

        rig.engine.setReadOnly(false)
        rig.engine.setCamera(INITIAL_CAMERA)
        rig.drag(.pen, from: Point(x: 200, y: 50), to: Point(x: 200, y: 150))
        XCTAssertTrue(rig.engine.board.strokes.isEmpty, "editable again: the eraser removes the stroke")
    }

    func testFillingIsRefused() {
        let board = Board(strokes: [square("s")])
        let rig = Rig(board)
        rig.engine.setTool(.fill)
        rig.engine.setColor("#ff0000")
        rig.engine.setReadOnly(true)
        rig.click(.pen, 450, 350)
        XCTAssertEqual(rig.engine.board, board)

        rig.engine.setReadOnly(false)
        rig.click(.pen, 450, 350)
        XCTAssertEqual(rig.engine.board.strokes.first?.fill, "#ff0000", "editable again: the shape is filled")
    }

    func testTextCreationAndEditingAreRefused() {
        let board = Board(texts: [text("t")])
        let rig = Rig(board)
        rig.engine.setTool(.text)
        rig.engine.setReadOnly(true)

        // The Text tool's press, the T key, and the operation itself.
        rig.click(.mouse, 300, 300)
        XCTAssertFalse(rig.key("t"))
        createTextAt(rig.engine, Point(x: 50, y: 50))
        XCTAssertEqual(rig.engine.board, board)
        XCTAssertNil(rig.engine.state.editingTextId)

        // An existing box cannot be opened, typed in or resized.
        rig.engine.setEditingText("t")
        XCTAssertNil(rig.engine.state.editingTextId)
        rig.mount.pointerDown(rig.event(.mouse, 650, 110, detail: 2))
        rig.mount.pointerUp(rig.event(.mouse, 650, 110, buttons: 0))
        rig.mount.doubleClick(Point(x: 650, y: 110))
        XCTAssertNil(rig.engine.state.editingTextId)
        setText(rig.engine, "t", "Changed")
        growText(rig.engine, "t", 400)
        rig.clock.advance(IDLE_COMMIT_MS + 10)
        XCTAssertEqual(rig.engine.board, board)
        XCTAssertNil(rig.engine.groupKey)
        XCTAssertEqual(rig.commits, 0)

        rig.engine.setReadOnly(false)
        rig.engine.setCamera(INITIAL_CAMERA)
        rig.click(.mouse, 300, 300)
        XCTAssertEqual(rig.engine.board.texts.count, 2, "editable again: the Text tool makes a box")
        XCTAssertNotNil(rig.engine.state.editingTextId)
    }

    func testPasteIsRefused() throws {
        let board = Board(strokes: [line("a")])
        let rig = Rig(board)
        rig.engine.setTool(.select)
        rig.engine.select(["a"])
        XCTAssertTrue(rig.mount.copy())
        let marker = try XCTUnwrap(rig.mount.takeClipboardText())

        rig.engine.setReadOnly(true)
        XCTAssertFalse(rig.mount.paste(marker))
        XCTAssertEqual(rig.engine.board, board)

        rig.engine.setReadOnly(false)
        XCTAssertTrue(rig.mount.paste(marker))
        XCTAssertEqual(rig.engine.board.strokes.count, 2, "editable again: the copy is pasted")
    }

    func testCutCopiesButDeletesNothing() {
        let board = Board(strokes: [line("a")])
        let rig = Rig(board)
        rig.engine.setTool(.select)
        rig.engine.select(["a"])
        rig.engine.setReadOnly(true)
        // Going read-only cleared the selection, and nothing can be selected.
        XCTAssertEqual(rig.engine.state.selection, [])
        rig.engine.select(["a"])
        XCTAssertEqual(rig.engine.state.selection, [])
        XCTAssertFalse(rig.mount.copy(cut: true))
        rig.key("x", meta: true)
        XCTAssertEqual(rig.engine.board, board)
    }

    func testUndoAndRedoAreRefused() {
        let rig = Rig()
        rig.drag(.pen, from: Point(x: 200, y: 200), to: Point(x: 400, y: 300))
        rig.drag(.pen, from: Point(x: 200, y: 400), to: Point(x: 400, y: 500))
        rig.engine.undo()
        XCTAssertEqual(rig.engine.board.strokes.count, 1)
        let board = rig.engine.board
        let position = rig.engine.historyPosition.index
        let commits = rig.commits

        rig.engine.setReadOnly(true)
        rig.engine.undo()
        rig.engine.redo()
        XCTAssertFalse(rig.key("z", meta: true))
        XCTAssertFalse(rig.key("z", meta: true, shift: true))
        XCTAssertFalse(rig.key("y", meta: true))
        XCTAssertFalse(rig.mount.run(.undo))
        XCTAssertFalse(rig.mount.run(.redo))
        XCTAssertEqual(rig.engine.board, board)
        XCTAssertEqual(rig.engine.historyPosition.index, position)
        XCTAssertEqual(rig.commits, commits)

        rig.engine.setReadOnly(false)
        rig.engine.redo()
        XCTAssertEqual(rig.engine.board.strokes.count, 2, "editable again: redo works")
        rig.engine.undo()
        rig.engine.undo()
        XCTAssertTrue(rig.engine.board.strokes.isEmpty, "editable again: undo works")
    }

    func testClearIsRefused() {
        let board = Board(images: [image("i")], strokes: [line("a")], texts: [text("t")])
        let rig = Rig(board)
        rig.engine.setReadOnly(true)
        rig.engine.clearBoard()
        XCTAssertEqual(rig.engine.board, board)
        XCTAssertEqual(rig.engine.historyPosition.length, 1)

        rig.engine.setReadOnly(false)
        rig.engine.clearBoard()
        XCTAssertEqual(rig.engine.board, Board())
    }

    func testDeleteIsRefused() {
        let board = Board(images: [image("i")], strokes: [line("a")], texts: [text("t")])
        let rig = Rig(board)
        rig.engine.setTool(.select)
        rig.engine.setReadOnly(true)

        // The Select tool selects nothing: a marquee over everything, a press on the stroke.
        rig.drag(.pen, from: Point(x: 20, y: 20), to: Point(x: 900, y: 700))
        rig.click(.pen, 200, 100)
        XCTAssertEqual(rig.engine.state.selection, [])
        XCTAssertNil(rig.engine.state.marquee)

        XCTAssertFalse(deleteSelection(rig.engine))
        XCTAssertFalse(rig.key("Backspace"))
        XCTAssertFalse(rig.key("Delete"))
        deleteActive(rig.engine)
        rig.engine.deleteActiveImage()
        deleteText(rig.engine, "t")
        moveActiveImageLayer(rig.engine, 1)
        XCTAssertFalse(rig.key("]"))
        XCTAssertEqual(rig.engine.board, board)
        XCTAssertEqual(rig.commits, 0)

        rig.engine.setReadOnly(false)
        rig.engine.select(["a"])
        XCTAssertTrue(rig.key("Backspace"))
        XCTAssertTrue(rig.engine.board.strokes.isEmpty, "editable again: the selection is deleted")
    }

    func testStickerPlacementIsRefused() {
        let board = Board(strokes: [line("a")])
        let rig = Rig(board)
        rig.mount.stickers = { [self] in [self.sticker()] }
        rig.engine.setReadOnly(true)

        placeSticker(rig.engine, sticker(), Point(x: 500, y: 500))
        XCTAssertFalse(rig.key("1"))
        rig.clock.advance(2000)
        XCTAssertEqual(rig.engine.board, board)
        XCTAssertEqual(rig.engine.state.selection, [])

        rig.engine.setReadOnly(false)
        rig.key("1")
        rig.clock.advance(2000)
        XCTAssertEqual(rig.engine.board.strokes.count, 2, "editable again: the number key places the sticker")
    }

    func testImageImportAndPlacementAreRefused() {
        let board = Board(strokes: [line("a")])
        let rig = Rig(board)
        rig.engine.setReadOnly(true)

        // What an import does: the pages as one history step.
        var imported = rig.engine.board
        imported.images.append(image("i"))
        XCTAssertFalse(rig.engine.commit(imported))
        // What pasting or dropping content with pictures does.
        placeContent(rig.engine, BoardContent(images: [image("i")]), width: 100, height: 100, Point(x: 500, y: 500))
        XCTAssertEqual(rig.engine.board, board)
        XCTAssertEqual(rig.engine.historyPosition.length, 1)
        XCTAssertEqual(rig.commits, 0)

        rig.engine.setReadOnly(false)
        XCTAssertTrue(rig.engine.commit(imported))
        XCTAssertEqual(rig.engine.board.images.count, 1)
    }

    func testAnImageCannotBeActivatedOrMoved() {
        let board = Board(images: [image("i")])
        let rig = Rig(board)
        rig.engine.setReadOnly(true)
        rig.mount.pointerDown(rig.event(.mouse, 750, 450, detail: 2))
        rig.mount.pointerUp(rig.event(.mouse, 750, 450, buttons: 0))
        rig.mount.doubleClick(Point(x: 750, y: 450))
        XCTAssertNil(rig.engine.state.activeImageId)
        XCTAssertEqual(rig.engine.board, board)
    }

    // ── Allowed: looking around ────────────────────────────────────────

    func testPanAndZoomStillWork() {
        let board = Board(strokes: [line("a")])
        let rig = Rig(board, touchscreen: true)
        rig.engine.setReadOnly(true)

        // One finger pans.
        rig.drag(.touch, from: Point(x: 300, y: 300), to: Point(x: 360, y: 340), id: 10)
        XCTAssertEqual(rig.engine.camera.x, INITIAL_CAMERA.x + 60, accuracy: 0.001)
        XCTAssertEqual(rig.engine.camera.y, INITIAL_CAMERA.y + 40, accuracy: 0.001)

        // A plain mouse or pen drag pans too: there is nothing else it could do.
        rig.engine.resetCamera()
        rig.drag(.mouse, from: Point(x: 300, y: 300), to: Point(x: 250, y: 320))
        XCTAssertEqual(rig.engine.camera.x, INITIAL_CAMERA.x - 50, accuracy: 0.001)
        XCTAssertEqual(rig.engine.camera.y, INITIAL_CAMERA.y + 20, accuracy: 0.001)
        rig.engine.resetCamera()
        rig.drag(.pen, from: Point(x: 300, y: 300), to: Point(x: 330, y: 300), id: 2)
        XCTAssertEqual(rig.engine.camera.x, INITIAL_CAMERA.x + 30, accuracy: 0.001)

        // Two fingers pinch.
        rig.engine.resetCamera()
        rig.down(.touch, 400, 400, id: 10)
        rig.down(.touch, 600, 400, id: 11)
        rig.move(.touch, 300, 400, id: 10)
        rig.move(.touch, 700, 400, id: 11)
        rig.up(.touch, 300, 400, id: 10)
        rig.up(.touch, 700, 400, id: 11)
        XCTAssertGreaterThan(rig.engine.camera.zoom, INITIAL_CAMERA.zoom)

        // The wheel scrolls and, with Ctrl, zooms; the zoom slider; the camera itself.
        rig.engine.resetCamera()
        rig.mount.wheel(WheelEvent(position: Point(x: 500, y: 400), deltaX: 0, deltaY: 30))
        XCTAssertEqual(rig.engine.camera.y, INITIAL_CAMERA.y - 30, accuracy: 0.001)
        var zoom = WheelEvent(position: Point(x: 500, y: 400), deltaX: 0, deltaY: -50)
        zoom.ctrlKey = true
        rig.mount.wheel(zoom)
        XCTAssertGreaterThan(rig.engine.camera.zoom, INITIAL_CAMERA.zoom)
        rig.engine.zoomAtCenter(2)
        XCTAssertEqual(rig.engine.camera.zoom, 2)
        rig.engine.setCamera(Camera(x: 5, y: 6, zoom: 0.5))
        XCTAssertEqual(rig.engine.camera, Camera(x: 5, y: 6, zoom: 0.5))

        XCTAssertEqual(rig.engine.board, board)
        XCTAssertEqual(rig.commits, 0)
    }

    func testTheKeysThatChangeNothingStillWork() {
        let rig = Rig(Board(strokes: [line("a")]))
        rig.engine.setReadOnly(true)
        rig.engine.setCamera(Camera(x: 40, y: 50, zoom: 2))

        XCTAssertTrue(rig.key("o"), "home")
        XCTAssertEqual(rig.engine.camera, INITIAL_CAMERA)
        let hints = rig.engine.state.hints
        XCTAssertTrue(rig.key("?", shift: true), "the hints toggle")
        XCTAssertEqual(rig.engine.state.hints, !hints)
        XCTAssertFalse(rig.key("Escape"), "Escape runs and leaves the key alone")

        // The tool and brush keys are refused.
        let tool = rig.engine.state.tool
        let brush = rig.engine.state.brush
        for key in ["v", "p", "n", "x", "k", "t"] { XCTAssertFalse(rig.key(key)) }
        XCTAssertEqual(rig.engine.state.tool, tool)
        XCTAssertEqual(rig.engine.state.brush, brush)
    }

    // ── Turning read-only ──────────────────────────────────────────────

    func testAStrokeInProgressIsWrappedUpNotLost() throws {
        let rig = Rig(touchscreen: true)
        rig.down(.pen, 200, 200, id: 2)
        for step in 1...6 {
            rig.clock.advance(8)
            rig.move(.pen, 200 + Double(step) * 20, 200 + Double(step) * 10, id: 2)
        }
        let live = try XCTUnwrap(rig.engine.localLive)
        XCTAssertTrue(rig.engine.board.strokes.isEmpty)

        rig.engine.setReadOnly(true)

        XCTAssertNil(rig.engine.localLive)
        XCTAssertEqual(rig.engine.board.strokes.map(\.id), [live.id], "the stroke so far is on the board")
        XCTAssertEqual(rig.engine.historyPosition.length, 2, "as a history step")
        XCTAssertEqual(rig.commits, 1, "handed to the store")
        XCTAssertNil(rig.mount.input.openPointer)

        // The pen is still down: what it does from here changes nothing.
        let board = rig.engine.board
        rig.move(.pen, 500, 500, id: 2)
        rig.up(.pen, 500, 500, id: 2)
        rig.clock.advance(700)
        XCTAssertEqual(rig.engine.board, board)
        XCTAssertNil(rig.engine.localLive)
        XCTAssertEqual(rig.commits, 1)
    }

    func testATypingSessionIsRecordedAndTheBoxClosed() {
        let rig = Rig()
        let box = createTextAt(rig.engine, Point(x: 100, y: 100))
        setText(rig.engine, box.id, "Half a sent")
        let length = rig.engine.historyPosition.length
        XCTAssertNotNil(rig.engine.groupKey)

        rig.engine.setReadOnly(true)

        XCTAssertEqual(rig.engine.board.texts.first?.text, "Half a sent")
        XCTAssertEqual(rig.engine.committedBoard, rig.engine.board, "the typing is a history step, not only live")
        XCTAssertEqual(rig.engine.historyPosition.length, length + 1)
        XCTAssertNil(rig.engine.groupKey)
        XCTAssertNil(rig.engine.state.editingTextId)

        // Late keystrokes from the closing editor are refused.
        setText(rig.engine, box.id, "Half a sentence")
        XCTAssertEqual(rig.engine.board.texts.first?.text, "Half a sent")
    }

    func testSelectionAndActiveItemsAreLetGo() {
        let rig = Rig(Board(images: [image("i")], strokes: [line("a")]))
        rig.engine.setTool(.select)
        rig.engine.select(["a"])
        rig.engine.ui.set { $0.activeImageId = "i" }
        rig.engine.setReadOnly(true)
        XCTAssertEqual(rig.engine.state.selection, [])
        XCTAssertNil(rig.engine.state.activeImageId)
        XCTAssertNil(rig.engine.state.marquee)
    }

    func testTurningItOffRestoresEditing() {
        let rig = Rig(touchscreen: true)
        rig.engine.setReadOnly(true)
        rig.drag(.pen, from: Point(x: 200, y: 200), to: Point(x: 400, y: 300), id: 2)
        XCTAssertTrue(rig.engine.board.strokes.isEmpty)

        rig.engine.setReadOnly(false)
        rig.engine.setCamera(INITIAL_CAMERA)
        rig.drag(.pen, from: Point(x: 200, y: 200), to: Point(x: 400, y: 300), id: 2)
        XCTAssertEqual(rig.engine.board.strokes.count, 1)
        XCTAssertEqual(rig.commits, 1)
        XCTAssertTrue(rig.engine.state.canUndo)
        rig.engine.undo()
        XCTAssertTrue(rig.engine.board.strokes.isEmpty)

        // And back again, any number of times.
        rig.engine.redo()
        rig.engine.setReadOnly(true)
        rig.engine.clearBoard()
        XCTAssertEqual(rig.engine.board.strokes.count, 1)
    }

    // ── Other devices ──────────────────────────────────────────────────

    func testARemoteChangeStillApplies() {
        let rig = Rig(Board(strokes: [line("a")]))
        rig.engine.setReadOnly(true)
        var changes = 0
        rig.engine.subscribeBoard { changes += 1 }

        let added = line("b", y: 200)
        rig.engine.applyRemote { board, _ in
            var next = board
            next.strokes.append(added)
            return next
        }
        XCTAssertEqual(rig.engine.board.strokes.map(\.id), ["a", "b"])
        XCTAssertEqual(rig.engine.committedBoard, rig.engine.board, "folded into the history step")
        XCTAssertEqual(changes, 1)

        rig.engine.applyRemote { board, _ in
            var next = board
            next.strokes.removeAll { $0.id == "a" }
            return next
        }
        XCTAssertEqual(rig.engine.board.strokes.map(\.id), ["b"])
        XCTAssertEqual(rig.commits, 0, "a remote change is not sent back")
        XCTAssertTrue(rig.engine.readOnly)
    }
}
