// SPDX-License-Identifier: AGPL-3.0-or-later

import XCTest

/// Twins of the sticker parts of web/e2e/stage2.mjs and stage3.mjs.
final class StickerTwinTests: BoardTestCase {
    private func drawSquaresAndSelect() {
        key("s")
        waitFor("the square") { self.field("shape") == "square" }
        drag((200, 200), (400, 400))
        waitFor("the big square") { self.int("strokes") == 1 }
        drag((250, 250), (300, 300))
        waitFor("the small square") { self.int("strokes") == 2 }
        key("v")
        drag((190, 190), (410, 410))
        waitFor("both selected") { self.int("selection") == 2 }
    }

    private var tiles: Int {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'sticker-place-'")).count
    }

    func test_stage2_048_stage2_049_stage2_050_stage2_051_stage2_052_stage2_053_theDrawer() {
        launch()
        drawSquaresAndSelect()
        element("sticker-pill").tap()
        waitFor("stage2-048: saved as sticker 1") { self.int("stickers") == 1 }
        waitFor("stage2-048: the pill says so") { self.element("sticker-pill").label == "Saved as sticker 1" }

        element("toolbar-stickers").tap()
        XCTAssertTrue(element("sticker-drawer").waitForExistence(timeout: 3))
        for count in 2...12 {
            element("sticker-save").tap()
            waitFor("sticker \(count)") { self.int("stickers") == count }
        }
        XCTAssertEqual(tiles, 12, "stage2-049")
        for number in 1...12 { XCTAssertTrue(exists("sticker-place-\(number)"), "stage2-049: number \(number)") }

        element("sticker-delete-3").tap()
        waitFor("sticker 3 is gone") { self.int("stickers") == 11 && !self.exists("sticker-place-3") }
        element("sticker-save").tap()
        waitFor("stage2-050: the gap is reused") { self.int("stickers") == 12 && self.exists("sticker-place-3") }

        let before = int("strokes")
        element("sticker-place-2").tap()
        waitFor("stage2-051: placing closes the drawer") { self.field("menu") == "none" }
        waitFor("stage2-052: the content is added") { self.int("strokes") == before + 2 }
        let placed = strokes.suffix(2).first { self.num(self.geometry($0), "side") > 100 }
        let size = canvas.frame.size
        XCTAssertEqual(num(geometry(placed), "x") + 100, Double(size.width) / 2, accuracy: 6, "stage2-053")
        XCTAssertEqual(num(geometry(placed), "y") + 100, Double(size.height) / 2, accuracy: 6, "stage2-053")
    }

    func test_stage2_054_stage2_055_stage2_056_stage2_057_stage2_058_stage2_059_numberKeys() {
        launch(scripts: [
            "twelve": "key 1;key 2;wait 100", "nines": "key 9;key 9;wait 100", "one": "key 1;wait 300;mark;wait 500;mark",
        ])
        drawSquaresAndSelect()
        element("toolbar-stickers").tap()
        XCTAssertTrue(element("sticker-drawer").waitForExistence(timeout: 3))
        for count in 1...12 {
            element("sticker-save").tap()
            waitFor("sticker \(count)") { self.int("stickers") == count }
        }
        element("toolbar-stickers").tap()
        waitFor("the drawer closes") { self.field("menu") == "none" }

        pointer(300, 600)
        escape()
        var count = int("strokes")
        key("5")
        waitFor("stage2-054: 5 places at once", timeout: 1.5) { self.int("strokes") == count + 2 }
        XCTAssertEqual(field("tool"), "select", "stage2-055")
        XCTAssertEqual(int("selection"), 2, "stage2-055")
        XCTAssertTrue(exists("toolbar-delete"), "stage2-055")

        count = int("strokes")
        key("1")
        waitFor("stage2-056: 1 waits, then places sticker 1") { self.int("strokes") == count + 2 }
        count = int("strokes")
        run("twelve")
        settle(0.9)
        XCTAssertEqual(int("strokes"), count + 2, "stage2-057: sticker 12, once")
        count = int("strokes")
        run("nines")
        settle(0.3)
        XCTAssertEqual(int("strokes"), count + 4, "stage2-058: 9 then 9, never 99")

        escape()
        count = int("strokes")
        run("one")
        let marks = (dump["marks"] as? [NSNumber] ?? []).map(\.intValue)
        XCTAssertEqual(marks, [count, count + 2], "stage2-059: not placed at 300 ms, placed by 800 ms")
    }

    func test_stage3_083_stage3_084_stage3_085_theEmptyDrawer() {
        launch()
        element("toolbar-stickers").tap()
        XCTAssertTrue(element("sticker-drawer").waitForExistence(timeout: 3))
        let drawer = element("sticker-drawer").frame
        let save = element("sticker-save")
        XCTAssertEqual(drawer.width, 300, accuracy: 0.5, "stage3-083: 300 px")
        // The web's panel is border-box: its 8 px padding is inside the 1 px border.
        XCTAssertEqual(save.frame.minX - drawer.minX, 9, accuracy: 0.5, "stage3-083: 8 px padding inside the border")
        XCTAssertEqual(save.frame.minY - drawer.minY, 9, accuracy: 0.5, "stage3-083")
        XCTAssertEqual(save.frame.height, 34, accuracy: 0.5, "stage3-084: 34 px high")
        XCTAssertFalse(save.isEnabled, "stage3-084: disabled without a selection")
        XCTAssertEqual(save.label, "Save selection as sticker", "stage3-084")
        // The colours and type sizes are the tokens the view names; XCUITest
        // reads neither. The text and its place are checked here.
        let empty = element("sticker-empty")
        XCTAssertTrue(empty.exists, "stage3-085")
        XCTAssertEqual(empty.label, "No stickers yet. Select part of the board with the Select tool and save it here.", "stage3-085")
        XCTAssertEqual(empty.frame.minX - drawer.minX, 9, accuracy: 0.5, "stage3-085")
    }
}
