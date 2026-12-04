// SPDX-License-Identifier: AGPL-3.0-or-later

import XCTest

/// What phase 6 adds that has no browser check to twin: what is kept on the
/// device, the on-screen keyboard, the pickers, the toolbar closing an open
/// menu, and the memory an import takes.
final class ContentTests: BoardTestCase {
    private static let files = [
        "TWO": file("two.pdf", "application/pdf", pdf([(200, 300), (300, 200)])),
        "FIFTY": file("fifty.pdf", "application/pdf", pdf(Array(repeating: (595, 842), count: 50))),
    ]

    func test_ipad_textPicturesAndStickersSurviveARelaunch() {
        launch(files: Self.files)
        pointer(200, 200)
        key("t")
        waitFor("a box") { self.field("editing") != "none" }
        type("kept $x^2$")
        escape()
        run("import paste TWO")
        waitFor("two pages", timeout: 20) { self.int("images") == 2 && self.field("importing") == "0" }
        XCTAssertEqual(num(dump, "filesKept"), 2, "both pages are kept on the device (an account's board uploads them: AccountTwinTests)")
        key("v")
        waitFor("Select") { self.field("tool") == "select" }
        // Escape deactivates the first page (a press would only do that, §8.4).
        run("key Escape;key o")
        tap(230, 225)
        waitFor("a selection") { self.int("selection") >= 1 }
        element("sticker-pill").tap()
        waitFor("a sticker") { self.int("stickers") == 1 }
        let saves = int("saves")
        waitFor("the save") { self.int("saves") >= saves }
        settle(1.0)
        let before = (texts: texts.map { self.str($0, "text") }, hashes: images.map { self.str($0, "hash") })

        app.terminate()
        launch(reset: false, files: Self.files)
        waitFor("the stored board") { self.int("images") == 2 && self.int("texts") == 1 }
        XCTAssertEqual(texts.map { self.str($0, "text") }, before.texts)
        XCTAssertEqual(images.map { self.str($0, "hash") }, before.hashes)
        XCTAssertEqual(int("stickers"), 1, "the sticker is kept")
        waitFor("the formula is rendered again") { self.int("latexRenders") >= 1 }
        // The pictures are read back from the device's files: the page is painted.
        run("key o")
        settle(1.0)
        let page = images[0]
        let inside = pixel(num(page, "x") + num(page, "width") * 0.9 + Double(field("x"))!, num(page, "y") + 100 + Double(field("y"))!)
        XCTAssertTrue(inside.count == 3 && inside[0] > 200 && inside[1] > 200 && inside[2] > 200, "the page's white paper, got \(inside)")
    }

    func test_ipad_theKeyboardDoesNotCoverTheBoxBeingEdited() throws {
        launch()
        let low = Double(canvas.frame.height) - 160
        pointer(300, low)
        key("t")
        waitFor("a box") { self.field("editing") != "none" }
        type("under the keyboard?")
        let keyboard = app.keyboards.firstMatch
        guard keyboard.waitForExistence(timeout: 3) else { throw XCTSkip("no on-screen keyboard in this simulator session") }
        waitFor("the board pans the box into view") { self.element("text-editor").frame.maxY <= keyboard.frame.minY }
        XCTAssertNotEqual(field("y"), "0.0", "the board panned")
    }

    func test_ipad_aPressOnAnotherToolbarControlClosesTheMenu() {
        launch()
        openMoreMenu()
        element("tool-highlighter").tap()
        waitFor("§14.8: the menu closes, and the control acts") { self.field("menu") == "none" && self.field("brush") == "highlighter" }
        element("toolbar-palette").tap()
        waitFor("the palette") { self.field("menu") == "palette" }
        element("swatch-#e4572e").tap()
        // A quick colour is not outside "More colours" (§9.3, §14.8): it applies and the palette stays.
        waitFor("a quick colour applies and leaves the palette open") { self.field("menu") == "palette" && self.field("color") == "#e4572e" }
        element("shape-trigger").tap()
        waitFor("the dropdown") { self.field("menu") == "shape" }
        element("toolbar-more").tap()
        waitFor("another trigger opens its own menu") { self.field("menu") == "more" }
    }

    func test_ipad_thePickersOpen() {
        launch()
        openMoreMenu()
        element("tile-add-file").tap()
        waitFor("the menu closes") { self.field("menu") == "none" }
        let cancel = app.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 10), "the Files picker is shown")
        cancel.tap()
        waitFor("back on the board") { self.element("toolbar-more").isHittable }
        openMoreMenu()
        element("tile-add-photo").tap()
        XCTAssertTrue(app.buttons["Cancel"].firstMatch.waitForExistence(timeout: 10), "the photo picker is shown")
        app.buttons["Cancel"].firstMatch.tap()
        waitFor("back on the board") { self.element("toolbar-more").isHittable }
        XCTAssertEqual(int("images"), 0)
    }

    /// Peak memory of a 50-page A4 PDF (docs/DEVELOPMENT.md § iPad imports).
    func test_memory_aFiftyPagePdf() {
        launch(files: Self.files)
        let idle = num(dump, "footprint")
        run("reset-peak;import paste FIFTY")
        waitFor("fifty pages", timeout: 120) { self.int("images") == 50 && self.field("importing") == "0" }
        let peak = num(dump, "peakFootprint")
        let after = num(dump, "footprint")
        let megabytes = { (bytes: Double) in String(format: "%.0f MB", bytes / 1_048_576) }
        print("MEMORY fifty pages: before \(megabytes(idle)), peak during the import \(megabytes(peak)), after \(megabytes(after))")
        XCTAssertLessThan(peak - idle, 600 * 1_048_576, "the import holds one page at a time, not fifty")
    }
}
