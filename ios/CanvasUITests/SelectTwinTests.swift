// SPDX-License-Identifier: AGPL-3.0-or-later

import XCTest

/// Twins of the Fill, Select and copy-and-paste parts of web/e2e/stage2.mjs,
/// and of the Escape rules of web/e2e/stage3.mjs that need a selection.
final class SelectTwinTests: BoardTestCase {
    private var deleteShown: Bool { exists("toolbar-delete") }

    private func square(small: Bool) -> Row? {
        strokes.first { self.str(self.geometry($0), "kind") == "square" && (self.num(self.geometry($0), "side") < 100) == small }
    }

    private func stroke(_ id: String) -> Row? { strokes.first { self.str($0, "id") == id } }

    /// The web checks' two squares: 200 at (200, 200) and 50 at (250, 250).
    private func drawSquares() {
        key("s")
        waitFor("the square") { self.field("shape") == "square" }
        drag((200, 200), (400, 400))
        waitFor("the big square") { self.int("strokes") == 1 }
        drag((250, 250), (300, 300))
        waitFor("the small square") { self.int("strokes") == 2 }
    }

    func test_stage2_001_stage2_002_stage2_003_stage2_004_stage2_005_stage2_006_fill() {
        var loop: [String] = []
        for step in 0...24 {
            let angle = Double(step) / 24 * 2 * .pi
            loop.append("\(step == 0 ? "down" : "move") 1 mouse \(String(format: "%.1f", 700 + cos(angle) * 60)) \(String(format: "%.1f", 250 + sin(angle) * 40))")
        }
        loop.append("up 1 mouse 760 250")
        launch(scripts: ["loop": loop.joined(separator: ";")])
        drawSquares()
        key("k")
        waitFor("the Fill tool") { self.field("tool") == "fill" }
        element("swatch-#e4572e").tap()
        tap(270, 270)
        waitFor("stage2-001: the small square is filled") { self.str(self.square(small: true), "fill") == "#e4572e" }
        XCTAssertEqual(str(square(small: false), "fill"), "", "stage2-001: and not the big one")
        tap(350, 350)
        waitFor("stage2-002: the big square is filled") { self.str(self.square(small: false), "fill") == "#e4572e" }
        settle(0.5)
        let colour = pixel(350, 350)
        XCTAssertTrue(colour.count == 3 && colour[0] > 150 && colour[1] < 150, "stage2-003: painted, got \(colour)")
        key("z", .command)
        waitFor("stage2-004: one undo unfills the big one") { self.str(self.square(small: false), "fill") == "" }
        XCTAssertEqual(str(square(small: true), "fill"), "#e4572e", "stage2-004")
        key("z", [.command, .shift])
        waitFor("redo") { self.int("fills") == 2 }
        let history = field("history")
        tap(700, 600)
        settle()
        XCTAssertEqual(int("fills"), 2, "stage2-005")
        XCTAssertEqual(field("history"), history, "stage2-005: no step either")

        key("p")
        key("f")
        waitFor("freehand pen") { self.field("tool") == "draw" && self.field("shape") == "freehand" }
        run("loop")
        waitFor("the loop") { self.int("strokes") == 3 }
        key("k")
        element("swatch-#2563eb").tap()
        tap(700, 250)
        waitFor("stage2-006: the loop is filled") { self.str(self.strokes.last, "fill") == "#2563eb" }
        XCTAssertEqual(str(geometry(strokes.last), "kind"), "freehand", "stage2-006")
    }

    func test_stage2_007_stage2_008_stage2_009_stage2_010_stage2_011_stage2_012_stage2_013_stage2_014_marqueeAndDelete() {
        launch()
        drawSquares()
        key("c")
        waitFor("the circle") { self.field("shape") == "circle" }
        drag((700, 550), (780, 550))
        waitFor("the circle is drawn") { self.int("strokes") == 3 }
        let circle = geometry(strokes.last)
        XCTAssertEqual(str(circle, "kind"), "circle", "stage2-007")
        XCTAssertEqual(num(circle, "r"), 80, accuracy: 1, "stage2-007")

        key("v")
        waitFor("Select") { self.field("tool") == "select" }
        drag((830, 480), (770, 620))
        waitFor("stage2-008: the ring is selected") { self.int("selection") == 1 && self.deleteShown }
        escape()
        waitFor("stage2-009: Escape clears it") { self.int("selection") == 0 && !self.deleteShown }
        drag((680, 530), (720, 570))
        settle()
        XCTAssertEqual(int("selection"), 0, "stage2-010")
        XCTAssertFalse(deleteShown, "stage2-010")

        drag((190, 190), (410, 410))
        waitFor("both squares") { self.int("selection") == 2 }
        let box = frame("selection-frame")
        XCTAssertTrue(box.width > 200 && box.width < 240, "stage2-011: the frame, \(box)")
        backspace()
        waitFor("stage2-012: Backspace deletes them") { self.int("strokes") == 1 }
        key("z", .command)
        waitFor("stage2-013: one undo brings both back") { self.int("strokes") == 3 }
        XCTAssertEqual(int("selection"), 0, "stage2-014")
        XCTAssertFalse(deleteShown, "stage2-014")
    }

    func test_stage2_015_stage2_016_stage2_017_stage2_018_stage2_019_stage2_020_moveScaleAndDelete() {
        launch()
        drawSquares()
        key("c")
        drag((700, 550), (780, 550))
        waitFor("the circle") { self.int("strokes") == 3 }
        let circleId = str(strokes.last, "id")
        guard let big = square(small: false) else { return XCTFail("no big square") }
        let bigId = str(big, "id")
        let start = geometry(big)

        key("v")
        waitFor("Select") { self.field("tool") == "select" }
        drag((200, 300), (260, 340))
        waitFor("stage2-015: the square moved") { abs(self.num(self.geometry(self.stroke(bigId)), "x") - self.num(start, "x") - 60) < 1.5 }
        XCTAssertEqual(num(geometry(stroke(bigId)), "y"), num(start, "y") + 40, accuracy: 1.5, "stage2-015")
        XCTAssertEqual(int("selection"), 1, "stage2-015: and is selected")
        key("z", .command)
        waitFor("stage2-016: one undo") { self.num(self.geometry(self.stroke(bigId)), "x") == self.num(start, "x") }

        tap(200, 300)
        waitFor("the square is selected") { self.int("selection") == 1 }
        let corner = frame("selection-corner-se")
        drag((corner.midX, corner.midY), (corner.midX + 100, corner.midY + 100))
        waitFor("stage2-017: scaled") { self.num(self.geometry(self.stroke(bigId)), "side") > 280 }
        XCTAssertGreaterThan(num(stroke(bigId), "width"), num(big, "width"), "stage2-017: the line width scales with it")
        key("z", .command)
        waitFor("undone") { self.num(self.geometry(self.stroke(bigId)), "side") == self.num(start, "side") }
        escape()

        drag((640, 460), (800, 640))
        waitFor("the circle is selected") { self.int("selection") == 1 }
        element("toolbar-delete").tap()
        waitFor("stage2-018: toolbar Delete") { self.stroke(circleId) == nil }
        key("z", .command)
        waitFor("back") { self.stroke(circleId) != nil }

        // A finger that moves ink does not also pan.
        let before = num(geometry(stroke(circleId)), "cx")
        drag((780, 550), (820, 570))
        waitFor("stage2-019: the circle moved") { abs(self.num(self.geometry(self.stroke(circleId)), "cx") - before - 40) < 1.5 }
        XCTAssertEqual(field("x"), "0.0", "stage2-020")
        XCTAssertEqual(field("y"), "0.0", "stage2-020")
    }

    /// The web pastes on a second board in another tab. Here the board is
    /// cleared, and the marker text is taken off the pasteboard so that the
    /// paste comes from the app's own pasteboard type, as it would in another
    /// launch or on another device. (A paste after a real relaunch brings up
    /// the system's paste alert under XCUITest: REAL-DEVICE-CHECKLIST.)
    func test_stage2_021_stage2_023_stage2_024_stage2_025_stage2_026_stage2_027_stage2_028_stage2_029_stage2_030_copyCutPaste() {
        launch()
        drawSquares()
        key("v")
        drag((190, 190), (410, 410))
        waitFor("both squares") { self.int("selection") == 2 }
        key("x", .command)
        waitFor("stage2-029: cut removes them") { self.int("strokes") == 0 }
        pointer(300, 300)
        key("v", .command)
        waitFor("stage2-030: and they paste back") { self.int("strokes") == 2 }
        waitFor("selected") { self.int("selection") == 2 }

        pointer(600, 400)
        key("c", .command)
        settle(0.3)
        run("read-clipboard")
        waitFor("stage2-021: the marker is on the pasteboard") { self.str(self.dump, "clipboard").hasPrefix("altu-canvas-selection:") }
        let copied = Set(strokes.map { self.str($0, "id") })
        run("strip-clipboard-text")
        openMoreMenu()
        element("tile-clear-board").tap()
        element("confirm-clear").tap()
        waitFor("an empty board") { self.int("strokes") == 0 }
        pointer(500, 300)
        key("v", .command)
        waitFor("stage2-023: the copied strokes") { self.int("strokes") == 2 }
        XCTAssertTrue(strokes.allSatisfy { !copied.contains(self.str($0, "id")) }, "stage2-024: fresh ids")
        let big = geometry(square(small: false))
        XCTAssertEqual(num(big, "x") + 100, 500, accuracy: 6, "stage2-025")
        XCTAssertEqual(num(big, "y") + 100, 300, accuracy: 6, "stage2-025")
        XCTAssertEqual(field("tool"), "select", "stage2-026")
        XCTAssertEqual(int("selection"), 2, "stage2-026")
        XCTAssertTrue(deleteShown, "stage2-026")
        key("z", .command)
        waitFor("stage2-027: one undo") { self.int("strokes") == 0 }
        run("pasteboard-text some other text")
        key("v", .command)
        settle(0.8)
        XCTAssertEqual(int("strokes"), 0, "stage2-028")
        XCTAssertEqual(int("texts"), 0, "stage2-028: and no text box either (as the web)")
        XCTAssertEqual(int("images"), 0, "stage2-028")
    }

    func test_stage3_071_stage3_072_stage3_073_stage3_075_stage3_076_escapeWithAMenuOpenKeepsTheSelection() {
        launch()
        drag((300, 400), (400, 450))
        waitFor("the stroke") { self.int("strokes") == 1 }
        key("v")
        drag((280, 380), (420, 470))
        waitFor("stage3-071: selected") { self.int("selection") == 1 && self.deleteShown }
        element("toolbar-palette").tap()
        waitFor("the palette") { self.field("menu") == "palette" }
        escape()
        waitFor("stage3-072: Escape closes the popover") { self.field("menu") == "none" }
        XCTAssertTrue(exists("selection-frame"), "stage3-073")
        element("shape-trigger").tap()
        waitFor("the dropdown") { self.field("menu") == "shape" }
        escape()
        waitFor("closed") { self.field("menu") == "none" }
        XCTAssertTrue(exists("selection-frame"), "stage3-075")
        escape()
        waitFor("stage3-076: a second Escape clears the selection") { !self.exists("selection-frame") }
    }
}
