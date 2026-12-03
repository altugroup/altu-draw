// SPDX-License-Identifier: AGPL-3.0-or-later

import XCTest

/// What the iPad app's shell does that the browser checks do not cover:
/// the touch Paste entry (spec/platforms.md, iPad only) and the rows of the
/// keyboard table (spec §15) that no browser check presses.
final class ShellBehaviourTests: BoardTestCase {
    private var paste: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Paste'")).firstMatch
    }

    /// Rest a finger on the board, as long as the app waits and a little more.
    private func rest(_ x: Double, _ y: Double) { at(x, y).press(forDuration: 0.9) }

    private func setPencilOnly(_ on: Bool) {
        openMoreMenu()
        if (element("tile-pencil-only").value as? String == "on") != on { element("tile-pencil-only").tap() }
        waitFor("Pencil only \(on)") { self.int("pencilOnly") == (on ? 1 : 0) }
        element("toolbar-more").tap()
        waitFor("the menu closes") { self.field("menu") == "none" }
    }

    /// The centre of the last stroke, in board units (the camera is at home).
    private var lastCentre: (x: Double, y: Double) {
        let box = lastBounds
        return box.count == 4 ? ((box[0] + box[2]) / 2, (box[1] + box[3]) / 2) : (.nan, .nan)
    }

    /// A finger resting on an empty part of the board offers Paste, where
    /// the press drew and selected nothing: in the Select tool and in
    /// Pencil-only mode. Paste puts the content at the finger.
    func test_ipad_aRestingFingerOffersPaste() {
        launch(scripts: ["clear": "pasteboard-clear"])
        drag((300, 300), (380, 340))
        waitFor("a stroke") { self.int("strokes") == 1 }

        // Nothing to paste: no menu, whatever the tool.
        key("v")
        waitFor("Select") { self.field("tool") == "select" }
        rest(800, 600)
        XCTAssertFalse(paste.waitForExistence(timeout: 1.2), "an empty pasteboard offers nothing")

        // Copy the stroke.
        drag((260, 260), (420, 380))
        waitFor("the stroke is selected") { self.int("selection") == 1 }
        key("c", .command)
        settle(0.5)

        // The Select tool: the press on empty board only begins a marquee.
        rest(800, 600)
        XCTAssertTrue(paste.waitForExistence(timeout: 3), "Select: a resting finger offers Paste")
        paste.tap()
        waitFor("the copy is pasted") { self.int("strokes") == 2 }
        XCTAssertEqual(lastCentre.x, 800, accuracy: 3, "at the finger")
        XCTAssertEqual(lastCentre.y, 600, accuracy: 3, "at the finger")
        XCTAssertEqual(field("tool"), "select", "as ⌘V: the Select tool")
        XCTAssertEqual(int("selection"), 1, "with the pasted stroke selected")
        waitFor("the menu is gone") { !self.paste.exists }
        key("z", .command)
        waitFor("one undo step") { self.int("strokes") == 1 }

        // A finger that moves on is a marquee, not a request.
        at(700, 650).press(forDuration: 0.9, thenDragTo: at(900, 700))
        XCTAssertFalse(paste.waitForExistence(timeout: 1), "the menu goes when the finger moves on")
        XCTAssertEqual(int("strokes"), 1)

        // A resting finger on the stroke moves it; nothing is offered.
        rest(340, 320)
        XCTAssertFalse(paste.waitForExistence(timeout: 1.2), "a press on an item is a selection")
        XCTAssertEqual(int("selection"), 1)

        // The Draw tool: a resting finger is a stroke (hold-to-snap), never a menu.
        key("p")
        waitFor("Draw") { self.field("tool") == "draw" }
        rest(600, 760)
        XCTAssertFalse(paste.waitForExistence(timeout: 1.2), "Draw: the finger draws")
        waitFor("it drew a dot") { self.int("strokes") == 2 }

        // Pencil-only: a finger only navigates, so it may ask.
        setPencilOnly(true)
        rest(900, 400)
        XCTAssertTrue(paste.waitForExistence(timeout: 3), "Pencil only: a resting finger offers Paste")
        paste.tap()
        waitFor("the copy is pasted") { self.int("strokes") == 3 }
        XCTAssertEqual(lastCentre.x, 900, accuracy: 3)
        XCTAssertEqual(lastCentre.y, 400, accuracy: 3)
        XCTAssertEqual(field("x"), "0.0", "the board did not pan")

        // A press elsewhere takes the offer back.
        rest(500, 820)
        XCTAssertTrue(paste.waitForExistence(timeout: 3))
        tap(1000, 700)
        waitFor("the next press dismisses the menu") { !self.paste.exists }
        XCTAssertEqual(int("strokes"), 3)

        // While the Pencil is at work, a resting hand is not asked.
        pencilIsActive(true)
        rest(900, 800)
        XCTAssertFalse(paste.waitForExistence(timeout: 1.2), "not during Pencil activity")
        pencilIsActive(false)

        run("clear")
        rest(900, 800)
        XCTAssertFalse(paste.waitForExistence(timeout: 1.2), "and nothing once the pasteboard is empty")
    }

    /// A copied picture is offered too, and pasted as ⌘V pastes it.
    func test_ipad_aRestingFingerPastesAPicture() {
        launch(scripts: ["picture": "pasteboard DOT"], files: ["DOT": "dot.png|image/png|\(Self.dotPNG)"])
        run("picture")
        key("v")
        waitFor("Select") { self.field("tool") == "select" }
        rest(700, 500)
        XCTAssertTrue(paste.waitForExistence(timeout: 3), "a picture on the pasteboard is offered")
        paste.tap()
        waitFor("the picture is on the board") { self.int("images") == 1 }
    }

    /// The rows of spec §15 that no browser check presses: Ctrl in place of
    /// ⌘, the forward Delete key, upper-case letters, and ⌘ with a letter.
    func test_ipad_theRestOfTheKeyboardTable() {
        launch(scripts: ["delete": "key Delete"])
        drag((300, 300), (420, 340))
        waitFor("a stroke") { self.int("strokes") == 1 }

        // §15 rows 5 and 6 with Ctrl.
        key("z", .control)
        waitFor("Ctrl + Z undoes") { self.int("strokes") == 0 }
        key("y", .control)
        waitFor("Ctrl + Y redoes") { self.int("strokes") == 1 }
        key("z", .control)
        waitFor("Ctrl + Z undoes") { self.int("strokes") == 0 }
        key("z", [.control, .shift])
        waitFor("Ctrl + Shift + Z redoes") { self.int("strokes") == 1 }

        // Row 8: a letter with ⌘ is not a tool key.
        key("k", .command)
        settle()
        XCTAssertEqual(field("tool"), "draw", "⌘K is ignored")
        key("l", .command)
        settle()
        XCTAssertEqual(field("shape"), "freehand", "⌘L is ignored")

        // Row 10: letters are case-insensitive.
        key("V", .shift)
        waitFor("Shift + V → Select") { self.field("tool") == "select" }
        key("C", .shift)
        waitFor("Shift + C → Circle and Draw") { self.field("shape") == "circle" && self.field("tool") == "draw" }
        key("f")
        key("x")
        waitFor("x → the eraser") { self.field("brush") == "eraser" }
        key("d")
        waitFor("d → Draw, keeping the brush") { self.field("tool") == "draw" }
        key("p")

        // Row 3: the forward Delete key deletes the selection.
        key("v")
        drag((260, 260), (460, 380))
        waitFor("the stroke is selected") { self.int("selection") == 1 }
        run("delete")
        waitFor("Delete removes the selection") { self.int("strokes") == 0 }
        XCTAssertEqual(int("selection"), 0)
    }
}
