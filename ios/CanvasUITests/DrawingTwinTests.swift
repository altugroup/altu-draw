// SPDX-License-Identifier: AGPL-3.0-or-later

import XCTest

/// Twins of web/e2e/run.mjs (spec/parity.md §3): drawing, shapes, undo, the
/// eraser, Pencil-only, palm rejection, Clear board, the shape dropdown and
/// reopening. The test names carry the ids they cover.
final class DrawingTwinTests: BoardTestCase {
    func test_run_001_run_003_run_004_run_005_run_009_aStrokeIsDrawnAndSaved() {
        launch()
        XCTAssertEqual(int("strokes"), 0, "run-001: the canvas opens, empty")
        XCTAssertFalse(element("toolbar-undo").isEnabled)

        drag((300, 400), (520, 470))
        waitFor("run-003: the stroke") { self.int("strokes") == 1 }
        waitFor("run-003: the save") { self.int("saves") >= 1 }
        XCTAssertEqual(field("lastKind"), "freehand", "run-004")
        XCTAssertGreaterThan(int("lastPoints"), 1, "run-004")
        XCTAssertEqual(field("lastWidth"), "1.5", "run-005")
        XCTAssertEqual(field("lastColor"), "#ffffff", "run-005")
        XCTAssertEqual(field("lastBrush"), "pen", "run-005")
        XCTAssertTrue(element("toolbar-undo").isEnabled, "run-009")
    }

    func test_run_006_run_007_run_008_undoAndRedoKeys() {
        launch()
        drag((300, 400), (520, 470))
        waitFor("the stroke") { self.int("strokes") == 1 }
        key("z", .command)
        waitFor("run-006: Cmd+Z undoes") { self.int("strokes") == 0 }
        XCTAssertEqual(field("history"), "0/2", "run-006: step 0 is the loaded board")
        key("z", [.command, .shift])
        waitFor("run-007: Cmd+Shift+Z redoes") { self.int("strokes") == 1 }
        key("z", .command)
        waitFor("undo again") { self.int("strokes") == 0 }
        key("y", .command)
        waitFor("run-008: Cmd+Y redoes") { self.int("strokes") == 1 }
    }

    func test_run_010_aTapCommitsAOnePointDot() {
        launch()
        tap(400, 400)
        waitFor("the dot") { self.int("strokes") == 1 }
        XCTAssertEqual(field("lastKind"), "freehand")
        XCTAssertEqual(int("lastPoints"), 1)
    }

    func test_run_011_shiftDragPansAndDoesNotDraw() {
        launch(scripts: ["pan": "down 1 mouse 300 300 shift;move 1 mouse 340 330 shift;move 1 mouse 380 360 shift;up 1 mouse 380 360 shift"])
        run("pan")
        XCTAssertEqual(int("strokes"), 0)
        XCTAssertEqual(field("x"), "80.0")
        XCTAssertEqual(field("y"), "60.0")
    }

    func test_run_012_run_013_run_014_run_015_run_016_run_017_shapeKeys() {
        launch()
        key("l")
        waitFor("L picks the line") { self.field("shape") == "line" }
        drag((300, 400), (500, 460))
        waitFor("run-012: the line") { self.int("strokes") == 1 }
        XCTAssertEqual(field("lastKind"), "line", "run-012")

        key("c")
        drag((600, 500), (660, 500))
        waitFor("run-013: the circle") { self.int("strokes") == 2 }
        XCTAssertEqual(field("lastKind"), "circle", "run-013")
        var box = lastBounds
        XCTAssertEqual(box.count, 4)
        XCTAssertEqual((box[0] + box[2]) / 2, 600, accuracy: 3, "run-013: centred on the press")
        XCTAssertEqual((box[2] - box[0]) / 2, 60, accuracy: 3, "run-013: radius = the drag")
        XCTAssertEqual(box[2] - box[0], box[3] - box[1], accuracy: 0.01)

        tap(800, 300)
        settle()
        XCTAssertEqual(int("strokes"), 2, "run-014: a tap with a shape tool stores nothing")

        key("s")
        drag((300, 600), (380, 650))
        waitFor("run-015: the square") { self.int("strokes") == 3 }
        XCTAssertEqual(field("lastKind"), "square", "run-015")
        box = lastBounds
        XCTAssertEqual(box[0], 300, accuracy: 3, "run-015: it extends from the press, towards the drag")
        XCTAssertEqual(box[1], 600, accuracy: 3)
        XCTAssertEqual(box[2] - box[0], box[3] - box[1], accuracy: 0.01)

        key("r")
        drag((700, 600), (800, 700))
        waitFor("run-016: the right triangle") { self.int("strokes") == 4 }
        XCTAssertEqual(field("lastKind"), "rightTriangle", "run-016")

        key("g")
        drag((900, 600), (1000, 700))
        waitFor("run-017: the triangle") { self.int("strokes") == 5 }
        XCTAssertEqual(field("lastKind"), "triangle", "run-017")
    }

    func test_run_018_run_019_holdToSnap() {
        // A hand-drawn circle of radius 80 around (500, 450), then held still.
        var circle = "down 1 mouse 580 450"
        for step in 1...40 {
            let angle = Double(step) / 40 * 2 * Double.pi
            circle += ";move 1 mouse \(Int(500 + 80 * cos(angle))) \(Int(450 + 80 * sin(angle)))"
        }
        circle += ";wait 700;up 1 mouse 580 450"
        let line = "down 1 mouse 200 700;move 1 mouse 260 702;move 1 mouse 330 699;move 1 mouse 400 701;wait 700;"
            + "move 1 mouse 400 760;up 1 mouse 400 760"
        launch(scripts: ["circle": circle, "line": line])

        run("circle")
        waitFor("run-018: the stroke") { self.int("strokes") == 1 }
        XCTAssertEqual(field("lastKind"), "circle", "run-018: a held circle becomes a circle")

        run("line")
        waitFor("run-019: the stroke") { self.int("strokes") == 2 }
        XCTAssertEqual(field("lastKind"), "line", "run-019: a held line becomes a line")
        XCTAssertEqual(lastBounds[3], 760, accuracy: 1, "run-019: and its end keeps following the pointer")
    }

    func test_run_019_aHeldFingerStrokeSnapsToALine() {
        // The same through a real touch: drag, then rest before lifting.
        launch()
        drag((300, 300), (600, 300), hold: 0.9)
        waitFor("the stroke") { self.int("strokes") == 1 }
        XCTAssertEqual(field("lastKind"), "line")
    }

    func test_run_020_highlighterKeyDrawsInItsOwnColourSizeAndOpacity() {
        launch()
        key("h")
        waitFor("H picks the highlighter") { self.field("brush") == "highlighter" }
        XCTAssertEqual(element("tool-highlighter").value as? String, "on")
        drag((300, 400), (520, 470))
        waitFor("the stroke") { self.int("strokes") == 1 }
        XCTAssertEqual(field("lastBrush"), "highlighter")
        XCTAssertEqual(field("lastColor"), "#f5c542", "run-020: the highlighter's own colour")
        XCTAssertEqual(field("lastWidth"), "16", "run-020: its own size")
        XCTAssertEqual(field("lastOpacity"), "0.5", "run-020: its own opacity")
    }

    func test_run_047_run_048_aHoldAtTheStrokeStartDrawsALine() {
        // As the web check: the pointer rests at the press point past the
        // hold time, then moves; and a hold that never moves away.
        let line = "down 1 mouse 300 680;wait 700;move 1 mouse 350 660;move 1 mouse 400 640;move 1 mouse 450 670;move 1 mouse 500 700;"
            + "up 1 mouse 500 700"
        let dot = "down 1 mouse 560 700;wait 700;up 1 mouse 560 700"
        launch(scripts: ["line": line, "dot": dot])

        run("line")
        waitFor("run-047: the stroke") { self.int("strokes") == 1 }
        XCTAssertEqual(field("lastKind"), "line", "run-047: a hold at the start makes a straight line")
        let box = lastBounds
        XCTAssertEqual(box.count, 4)
        XCTAssertEqual(box[0], 300, accuracy: 1, "run-047: from the press point")
        XCTAssertEqual(box[1], 680, accuracy: 1, "run-047: from the press point")
        XCTAssertEqual(box[2], 500, accuracy: 1, "run-047: to the lift")
        XCTAssertEqual(box[3], 700, accuracy: 1, "run-047: to the lift")

        run("dot")
        waitFor("run-048: the stroke") { self.int("strokes") == 2 }
        XCTAssertEqual(field("lastKind"), "freehand", "run-048: a start hold that never moves away stays a dot")
        XCTAssertEqual(int("lastPoints"), 1, "run-048")
    }

    func test_run_047_aHeldFingerAtTheStartDrawsALine() {
        // The same through a real touch: rest at the press point, then drag.
        launch()
        at(300, 300).press(forDuration: 0.9, thenDragTo: at(600, 360), withVelocity: 600, thenHoldForDuration: 0)
        waitFor("the stroke") { self.int("strokes") == 1 }
        XCTAssertEqual(field("lastKind"), "line")
        let box = lastBounds
        XCTAssertEqual(box[0], 300, accuracy: 2, "from the press point")
        XCTAssertEqual(box[1], 300, accuracy: 2, "from the press point")
    }

    func test_run_049_penAndHighlighterKeepTheirOwnColour() {
        launch()
        element("swatch-#2563eb").tap()
        waitFor("the pen's colour") { self.field("color") == "#2563eb" }
        key("h")
        waitFor("the highlighter") { self.field("brush") == "highlighter" }
        XCTAssertEqual(field("color"), "#f5c542", "run-049: the highlighter starts with its own colour")
        XCTAssertEqual(element("swatch-#f5c542").value as? String, "on", "run-049")
        element("swatch-#2e7d32").tap()
        waitFor("the highlighter's colour") { self.field("color") == "#2e7d32" }
        key("p")
        waitFor("run-049: the pen gets its colour back") { self.field("brush") == "pen" && self.field("color") == "#2563eb" }
        XCTAssertEqual(element("swatch-#2563eb").value as? String, "on", "run-049")
        key("h")
        waitFor("run-049: the highlighter gets its colour back") { self.field("brush") == "highlighter" && self.field("color") == "#2e7d32" }
        XCTAssertEqual(element("swatch-#2e7d32").value as? String, "on", "run-049")
    }

    func test_run_050_aHighlighterStrokeIsPaintedBeneathThePen() {
        launch()
        // A white pen line, then the yellow highlighter (50%) across it.
        drag((700, 740), (900, 740))
        waitFor("the pen stroke") { self.int("strokes") == 1 }
        key("h")
        waitFor("the highlighter") { self.field("brush") == "highlighter" }
        drag((720, 740), (880, 740))
        waitFor("the highlighter stroke") { self.int("strokes") == 2 }
        XCTAssertEqual(field("lastBrush"), "highlighter")
        key("p")
        settle(0.8)
        // White pen on top keeps blue near 255; the highlighter on top
        // brings it to about 160. The line is 1.5 points: take the most
        // blue across it (the camera is at the start, so board = screen).
        XCTAssertEqual(field("x"), "0.0")
        let blue = stride(from: -1.5, through: 1.5, by: 0.5).map { pixel(810, 740 + $0).last ?? 0 }.max() ?? 0
        XCTAssertGreaterThan(blue, 200, "run-050: the pen is painted over the highlighter (blue \(blue))")
    }

    func test_run_021_aQuickColourAppliesToNewStrokes() {
        launch()
        element("swatch-#e4572e").tap()
        waitFor("the colour") { self.field("color") == "#e4572e" }
        XCTAssertEqual(element("swatch-#e4572e").value as? String, "on")
        drag((300, 400), (520, 470))
        waitFor("the stroke") { self.int("strokes") == 1 }
        XCTAssertEqual(field("lastColor"), "#e4572e")
    }

    func test_run_022_run_023_run_024_strokeEraser() {
        launch()
        drag((300, 300), (300, 500))
        drag((400, 300), (400, 500))
        waitFor("two strokes") { self.int("strokes") == 2 }
        element("tool-eraser").tap()
        waitFor("the eraser") { self.field("brush") == "eraser" }
        drag((200, 400), (500, 400))
        waitFor("run-022: both touched strokes go") { self.int("strokes") == 0 }
        element("toolbar-undo").tap()
        waitFor("run-023: one undo restores the whole sweep") { self.int("strokes") == 2 }

        key("p")
        key("c")
        drag((800, 500), (900, 500))
        waitFor("the circle") { self.int("strokes") == 3 }
        key("x")
        drag((780, 490), (820, 510))
        settle()
        XCTAssertEqual(int("strokes"), 3, "run-024: erasing inside a circle does not erase its ring")
    }

    func test_run_026_run_032_run_033_pinchZoomsAndOGoesBackToStart() {
        launch()
        drag((300, 300), (400, 300))
        waitFor("a stroke") { self.int("strokes") == 1 }
        canvas.pinch(withScale: 2, velocity: 2)
        waitFor("run-032: the pinch zooms") { self.zoomPercent > 110 }
        XCTAssertEqual(int("strokes"), 1, "run-033: the pinch drew nothing")
        XCTAssertEqual(field("history"), "1/2", "run-033")
        key("o")
        waitFor("run-026: O returns to 100%") { self.field("zoom") == "100%" }
        XCTAssertEqual(field("x"), "0.0")
    }

    func test_run_027_run_028_run_029_run_030_run_031_theFirstPencilArmsPencilOnly() {
        launch()
        XCTAssertEqual([int("pencilOnly"), int("penSeen"), int("userChose")], [0, 0, 0], "run-027")
        XCTAssertFalse(element("notice-card").exists)

        touchesArePencil(true)
        drag((300, 400), (520, 470))
        waitFor("run-028: the Pencil draws") { self.int("strokes") == 1 }
        XCTAssertEqual([int("pencilOnly"), int("penSeen"), int("userChose")], [1, 1, 0], "run-029")
        XCTAssertTrue(element("notice-card").waitForExistence(timeout: 3), "run-030")
        XCTAssertTrue(element("notice-text").label.hasPrefix("Pencil detected"), "run-030")

        touchesArePencil(false)
        drag((300, 600), (380, 650))
        waitFor("run-031: the finger pans") { self.field("x") != "0.0" }
        XCTAssertEqual(int("strokes"), 1, "run-031: one finger does not draw")
    }

    func test_run_034_run_038_aRestingPalmDoesNotStopThePencil() {
        launch(scripts: [
            // Pencil-only on (armed by the first stroke): a palm rests, the Pencil draws.
            "arm": "down 2 pen 200 200;move 2 pen 240 220;up 2 pen 240 220",
            "rest": "down 10 touch 700 700;down 2 pen 300 400;move 2 pen 350 420;move 2 pen 420 440;up 2 pen 420 440;up 10 touch 700 700",
            // Pencil-only off: the palm had started a finger stroke when the Pencil landed.
            "palm": "down 10 touch 700 600;move 10 touch 720 610;move 10 touch 760 640;down 2 pen 300 500;move 2 pen 350 520;"
                + "move 2 pen 420 540;up 2 pen 420 540;move 10 touch 780 650;up 10 touch 780 650",
        ])
        run("arm")
        waitFor("the Pencil's first stroke") { self.int("strokes") == 1 }
        XCTAssertEqual(int("pencilOnly"), 1)
        run("rest")
        waitFor("run-034: the Pencil draws with a palm resting") { self.int("strokes") == 2 }
        XCTAssertEqual(field("x"), "0.0", "run-034: the palm did not pan")

        letThePalmGuardPass()
        openMoreMenu()
        element("tile-pencil-only").tap()
        waitFor("Pencil-only off") { self.int("pencilOnly") == 0 }
        element("toolbar-more").tap()
        waitFor("the menu closes") { self.field("menu") == "none" }
        run("palm")
        waitFor("run-038: only the Pencil's stroke is kept") { self.int("strokes") == 3 }
        settle()
        XCTAssertEqual(int("strokes"), 3, "run-038: the palm's finger stroke was discarded")
        XCTAssertEqual(lastBounds[0], 300, accuracy: 1)
    }

    func test_run_035_run_036_thePencilOnlyTileTurnsItOff() {
        launch()
        touchesArePencil(true)
        drag((300, 400), (520, 470))
        waitFor("armed") { self.int("pencilOnly") == 1 }
        touchesArePencil(false)

        letThePalmGuardPass()
        openMoreMenu()
        XCTAssertEqual(element("tile-pencil-only").value as? String, "on")
        element("tile-pencil-only").tap()
        waitFor("run-035: off, and the choice recorded") { self.int("pencilOnly") == 0 && self.int("userChose") == 1 }
        XCTAssertEqual(element("tile-pencil-only").value as? String, "off")
        element("toolbar-more").tap()

        drag((300, 600), (480, 650))
        waitFor("run-036: a finger draws again") { self.int("strokes") == 2 }
        XCTAssertEqual(field("x"), "0.0")
    }

    func test_run_037_aSecondFingerAbortsTheFingerStroke() {
        launch(scripts: [
            "two": "down 10 touch 300 300;move 10 touch 340 320;move 10 touch 380 340;down 11 touch 600 600;"
                + "move 10 touch 400 350;up 11 touch 600 600;up 10 touch 400 350",
        ])
        run("two")
        settle()
        XCTAssertEqual(int("strokes"), 0)
        XCTAssertEqual(field("history"), "0/1", "nothing was committed")
    }

    func test_run_039_run_040_clearBoardIsOneUndoStep() {
        launch()
        drag((300, 300), (300, 500))
        drag((400, 300), (400, 500))
        waitFor("two strokes") { self.int("strokes") == 2 }
        openMoreMenu()
        element("tile-clear-board").tap()
        XCTAssertTrue(element("confirm-clear").waitForExistence(timeout: 3))
        element("confirm-clear").tap()
        waitFor("run-039: the board is empty") { self.int("strokes") == 0 }
        element("toolbar-undo").tap()
        waitFor("run-040: one undo brings everything back") { self.int("strokes") == 2 }
    }

    func test_run_041_run_042_theShapeDropdownCloses() {
        launch()
        element("shape-trigger").tap()
        XCTAssertTrue(element("shape-option-line").waitForExistence(timeout: 3))
        element("shape-option-line").tap()
        waitFor("run-041: choosing a shape closes it") { self.field("menu") == "none" && self.field("shape") == "line" }
        XCTAssertFalse(element("shape-menu").exists)

        element("shape-trigger").tap()
        XCTAssertTrue(element("shape-menu").waitForExistence(timeout: 3))
        tap(500, 700)
        waitFor("run-042: a press outside closes it") { self.field("menu") == "none" }
        XCTAssertFalse(element("shape-menu").exists)
    }

    func test_run_043_run_044_run_045_run_046_reopeningKeepsTheBoard() {
        launch()
        drag((300, 300), (300, 500))
        drag((400, 300), (400, 500))
        waitFor("two strokes") { self.int("strokes") == 2 }
        waitFor("the save") { self.int("saves") >= 1 }
        settle(0.8)
        app.terminate()

        launch(reset: false)
        XCTAssertEqual(int("strokes"), 2, "run-043: the board survived")
        XCTAssertEqual(int("canUndo"), 0, "run-044: nothing to undo yet")
        XCTAssertFalse(element("toolbar-undo").isEnabled, "run-044")
        drag((500, 300), (500, 500))
        waitFor("run-045: drawing after reopening") { self.int("strokes") == 3 }
        element("toolbar-undo").tap()
        waitFor("run-046: back to the loaded board") { self.int("strokes") == 2 }
        XCTAssertEqual(int("canUndo"), 0, "run-046: and no further")
    }
}
