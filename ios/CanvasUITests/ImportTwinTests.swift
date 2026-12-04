// SPDX-License-Identifier: AGPL-3.0-or-later

import CryptoKit
import XCTest

/// Twins of the picture and PDF parts of web/e2e/stage2.mjs and
/// stage2b.mjs, and of web/e2e/dbl.mjs. Pastes go through the system
/// pasteboard and a real ⌘V; drops are handed to the importer by the test
/// bridge, since nothing can drag from another app in a simulator.
final class ImportTwinTests: BoardTestCase {
    private static let png = Data(base64Encoded: dotPNG)!
    private static let pngHash = SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined()
    private static let files = [
        "TWO": file("two.pdf", "application/pdf", pdf([(200, 300), (300, 200)])),
        "DOT": file("dot.png", "image/png", png),
        "A": file("a.png", "image/png", png),
        "B": file("b.png", "image/png", png),
        "NOTES": file("notes.txt", "text/plain", Data("hello".utf8)),
        "LONG": file("long.pdf", "application/pdf", pdf(Array(repeating: (100, 140), count: 82))),
    ]

    private func image(_ id: String) -> Row? { images.first { self.str($0, "id") == id } }
    private var idle: Bool { field("importing") == "0" }

    func test_stage2_060_stage2_061_stage2_062_stage2_063_stage2_064_stage2_065_stage2_066_stage2_067_stage2_068_aPastedPdf() {
        launch(files: Self.files)
        run("pasteboard TWO")
        key("v", .command)
        waitFor("stage2-060: two pages", timeout: 20) { self.int("images") == 2 && self.idle }
        let pages = images
        XCTAssertTrue(pages.allSatisfy { self.str($0, "layer") == "behind" }, "stage2-061")
        let first = pages[0]
        let second = pages[1]
        XCTAssertEqual(num(first, "x"), 0, "stage2-062")
        XCTAssertEqual(num(first, "y"), 0, "stage2-062")
        XCTAssertEqual(num(second, "x"), num(first, "width") * 1.06, accuracy: 0.01, "stage2-063")
        XCTAssertEqual(num(second, "y"), 0, "stage2-063")
        XCTAssertLessThan(num(second, "order"), num(first, "order"), "stage2-064")
        XCTAssertEqual(num(first, "height") / num(first, "width"), 1.5, accuracy: 0.02, "stage2-065")
        XCTAssertEqual(num(second, "height") / num(second, "width"), 2.0 / 3, accuracy: 0.02, "stage2-065")
        XCTAssertEqual(str(first, "format"), "jpeg", "stage2-066")
        XCTAssertLessThanOrEqual(max(num(first, "fileWidth"), num(first, "fileHeight")), 1600, "stage2-066")
        XCTAssertEqual(field("activeImage"), str(first, "id"), "stage2-067")
        XCTAssertTrue(exists("toolbar-layer-up"), "stage2-067")
        XCTAssertFalse(exists("import-progress"), "stage2-068")
    }

    func test_stage2_069_stage2_070_stage2_071_stage2_072_stage2_073_stage2_074_layers() {
        launch(files: Self.files)
        run("import paste TWO")
        waitFor("two pages", timeout: 20) { self.int("images") == 2 && self.idle }
        let first = str(images[0], "id")
        let second = str(images[1], "id")
        waitFor("the first page is active") { self.field("activeImage") == first }
        XCTAssertTrue(element("toolbar-layer-down").isEnabled, "stage2-069")
        key("]")
        waitFor("stage2-070: ] moves it to the front") { self.str(self.image(first), "layer") == "front" }
        key("[")
        waitFor("stage2-071: [ moves it back behind the ink") { self.str(self.image(first), "layer") == "behind" }
        XCTAssertGreaterThan(num(image(first), "order"), num(image(second), "order"), "stage2-071: frontmost there")
        element("toolbar-layer-down").tap()
        waitFor("stage2-072: behind the other page") { self.num(self.image(first), "order") < self.num(self.image(second), "order") }
        XCTAssertFalse(element("toolbar-layer-down").isEnabled, "stage2-073")
        key("z", .command)
        waitFor("stage2-074: one undo") { self.num(self.image(first), "order") > self.num(self.image(second), "order") }
    }

    func test_stage2_075_stage2_076_stage2_077_aPastedPictureContinuesTheColumn() {
        launch(files: Self.files)
        run("import paste TWO")
        waitFor("two pages", timeout: 20) { self.int("images") == 2 && self.idle }
        let pages = images
        run("pasteboard DOT")
        key("v", .command)
        waitFor("the picture", timeout: 20) { self.int("images") == 3 && self.idle }
        guard let picture = images.last else { return XCTFail("no picture") }
        let lowest = pages.map { self.num($0, "y") + self.num($0, "height") }.max() ?? 0
        XCTAssertTrue(pages.contains { abs(self.num($0, "x") - self.num(picture, "x")) < 0.01 }, "stage2-075")
        XCTAssertEqual(num(picture, "y"), lowest + 0.06 * num(picture, "width"), accuracy: 0.5, "stage2-076")
        XCTAssertEqual(str(picture, "format"), "png", "stage2-077")
        XCTAssertEqual(str(picture, "hash"), Self.pngHash, "stage2-077: the file is kept as it was")
    }

    func test_stage2_078_stage2_079_stage2_080_stage2_081_stage2_082_stage2_083_stage2_084_drops() {
        launch(files: Self.files)
        run("import drop 600 600 A B")
        waitFor("two pictures", timeout: 20) { self.int("images") == 2 && self.idle }
        let first = images[0]
        let second = images[1]
        XCTAssertEqual(num(first, "x") + num(first, "width") / 2, 600, accuracy: 0.5, "stage2-078")
        XCTAssertEqual(num(first, "y") + num(first, "height") / 2, 600, accuracy: 0.5, "stage2-078")
        XCTAssertEqual(num(second, "x") - num(first, "x"), 48, accuracy: 0.5, "stage2-079")
        XCTAssertEqual(num(second, "y") - num(first, "y"), 48, accuracy: 0.5, "stage2-079")
        let wide = min(max(0.8 * Double(canvas.frame.width), 360), 1000)
        XCTAssertEqual(num(first, "width"), wide, accuracy: 0.5, "stage2-080")

        run("import drop 600 400 NOTES")
        XCTAssertTrue(element("import-error").waitForExistence(timeout: 5), "stage2-081")
        XCTAssertEqual(element("import-error-text").label, "notes.txt is not an image or a PDF. Export it to PDF to add it.", "stage2-081")
        element("import-error-dismiss").tap()
        waitFor("stage2-082: the card dismisses") { !self.exists("import-error") }

        let active = field("activeImage")
        XCTAssertEqual(active, str(second, "id"), "the picture dropped last is active")
        let before = num(image(active), "x")
        let grip = frame("image-grip")
        drag((grip.minX + 18, grip.minY + 11), (grip.minX + 58, grip.minY + 31))
        waitFor("stage2-083: the grip moves it") { abs(self.num(self.image(active), "x") - before - 40) < 1.5 }
        element("toolbar-delete").tap()
        waitFor("stage2-084: Delete removes it") { self.int("images") == 1 && self.image(active) == nil }
    }

    func test_stage2b_007_stage2b_008_stage2b_009_imageResize() {
        launch(files: Self.files)
        run("import drop 600 400 DOT")
        waitFor("the picture", timeout: 20) { self.int("images") == 1 && self.idle }
        run("zoom 30 600 400")
        waitFor("zoomed out") { self.field("zoom") == "30%" }
        let start = images[0]
        let handle = frame("image-resize")
        drag((handle.midX, handle.midY), (8, handle.midY + 300))
        waitFor("stage2b-007: resized") { self.num(self.images.first, "width") < self.num(start, "width") }
        let end = images[0]
        XCTAssertEqual(num(end, "x"), num(start, "x"), "stage2b-007: top-left kept")
        XCTAssertEqual(num(end, "y"), num(start, "y"), "stage2b-007")
        XCTAssertEqual(num(end, "width"), num(end, "height"), accuracy: 0.01, "stage2b-007: aspect ratio kept")
        XCTAssertEqual(num(end, "width") * 0.3, 36, accuracy: 0.5, "stage2b-008: stops at 36 screen px")
        key("z", .command)
        waitFor("stage2b-009: one undo") { self.num(self.images.first, "width") == self.num(start, "width") }
    }

    func test_stage2b_010_stage2b_011_pencilOnlyAFingerInSelectPans() {
        launch()
        drag((500, 600), (600, 600))
        waitFor("a stroke") { self.int("strokes") == 1 }
        key("v")
        openMoreMenu()
        element("tile-pencil-only").tap()
        waitFor("Pencil only") { self.field("pencilOnly") == "1" }
        element("toolbar-more").tap()
        waitFor("the menu closes") { self.field("menu") == "none" }
        let before = field("lastBounds")
        drag((550, 600), (570, 700))
        waitFor("the board pans") { self.field("y") != "0.0" }
        XCTAssertEqual(field("lastBounds"), before, "stage2b-010: the ink did not move")
        XCTAssertEqual(int("selection"), 0, "stage2b-011")
        XCTAssertFalse(exists("toolbar-delete"), "stage2b-011")
    }

    func test_stage2b_012_stage2b_013_stage2b_014_stage2b_015_stage2b_016_aPdfOverEightyPages() {
        launch(files: Self.files)
        run("import drop 600 400 DOT")
        waitFor("the picture", timeout: 20) { self.int("images") == 1 && self.idle }
        run("import paste LONG")
        XCTAssertTrue(element("import-warning").waitForExistence(timeout: 90), "stage2b-013: the warning card")
        waitFor("done") { self.idle }
        let seen = dump["progress"] as? [String] ?? []
        XCTAssertTrue(seen.contains { $0.range(of: #"^Rendering pages \d+/80…$"#, options: .regularExpression) != nil }, "stage2b-012: \(seen.suffix(3))")
        XCTAssertEqual(dump["warnings"] as? [String], ["Only the first 80 of 82 pages were added."], "stage2b-013")
        XCTAssertEqual(int("images"), 81, "stage2b-014")
        let columns = Set(images.dropFirst().map { Int(self.num($0, "x").rounded()) })
        XCTAssertEqual(columns.count, 4, "stage2b-015")
        key("z", .command)
        waitFor("stage2b-016: the whole file is one step") { self.int("images") == 1 }
    }

    // ── web/e2e/dbl.mjs: an image behind the ink at (400, 300), 200 × 150 ──

    private func launchWithAnImage() {
        let board = """
        {"images":[{"id":"00000000000000a1","x":400,"y":300,"width":200,"height":150,"layer":"behind","order":0,
        "format":"png","hash":"\(Self.pngHash)","fileWidth":1,"fileHeight":1}],
        "texts":[{"id":"00000000000000b1","x":100,"y":500,"width":260,"height":80,"fontSize":18,"color":"#ffffff","text":"hello"}]}
        """
        launch(
            scripts: ["pentaps": "down 2 pen 500 380;up 2 pen 500 380;wait 120;down 2 pen 505 383;up 2 pen 505 383"],
            files: Self.files, boards: ["DBL": board.replacingOccurrences(of: "\n", with: "")]
        )
        run("store DOT;seed DBL")
        waitFor("the board") { self.int("images") == 1 && self.int("texts") == 1 }
    }

    private var active: Bool { field("activeImage") != "none" }

    func test_dbl_001_dbl_002_dbl_003_dbl_004_dbl_005_dbl_006_dbl_007_activatingAnImage() {
        launchWithAnImage()
        run("dblclick 500 375")
        waitFor("dbl-001: the image is active") { self.active && self.exists("toolbar-delete") }
        XCTAssertEqual(int("strokes"), 0, "dbl-002: no specks")
        tap(800, 600)
        waitFor("dbl-003: one press deactivates it") { !self.active }
        settle()
        XCTAssertEqual(int("strokes"), 0, "dbl-004: and draws nothing")

        // Two quick taps of the tip are writing (spec §8.2): nothing is activated.
        run("pentaps")
        settle(0.7)
        XCTAssertFalse(active, "dbl-005: a Pencil double-tap does not activate it")
        XCTAssertEqual(int("strokes"), 2, "dbl-006: its two dots stay")
        settle(0.9)
        run("dblclick 450 330")
        waitFor("active again") { self.active }
        escape()
        waitFor("dbl-007: Escape deactivates it") { !self.active }
    }

    /// Issue #9: a tall page picked from Photos or Files in landscape. The
    /// camera shows it from its top edge, 104 px below the top of the view
    /// (spec §10.3), so its grip is clear of the status bar and the toolbar,
    /// where the Pencil can press it. Import → move → resize, each one undo
    /// step; the resize handle, below the view, is reached by zooming out.
    func test_issue9_importMoveResizeWithThePencil() {
        XCUIDevice.shared.orientation = .landscapeLeft
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
        launch(files: ["TALL": Self.file("tall.pdf", "application/pdf", Self.pdf([(300, 400)]))])
        touchesArePencil(true)
        // The Pencil has been on the board: Pencil-only is on, as on a real iPad.
        drag((300, 700), (400, 720))
        waitFor("a stroke") { self.int("strokes") == 1 && self.field("pencilOnly") == "1" }

        run("import paste TALL")
        waitFor("the page is active", timeout: 20) { self.idle && self.field("activeImage") != "none" }
        let id = field("activeImage")
        let start = image(id)
        // The outline is 3.5 px outside the page.
        XCTAssertEqual(frame("image-outline").minY + 3.5, 104, accuracy: 1, "the page's top edge is in view, below the toolbar")
        XCTAssertGreaterThan(frame("image-outline").maxY, canvas.frame.height, "taller than the view")
        let grip = frame("image-grip")
        XCTAssertEqual(grip.minY, 104 - 28, accuracy: 1, "the grip is 28 px above the page")
        XCTAssertGreaterThanOrEqual(grip.minY, frame("toolbar-undo").maxY, "the grip is not under the toolbar")
        XCTAssertTrue(element("image-grip").isHittable)
        let history = field("history")

        letThePalmGuardPass()
        drag((grip.midX, grip.midY), (grip.midX + 60, grip.midY + 80))
        waitFor("the grip moves it") { abs(self.num(self.image(id), "x") - self.num(start, "x") - 60) < 1.5 }
        XCTAssertEqual(num(image(id), "y") - num(start, "y"), 80, accuracy: 1.5)
        XCTAssertEqual(num(image(id), "width"), num(start, "width"), "moved, not resized")
        XCTAssertEqual(field("activeImage"), id, "still active")
        XCTAssertEqual(int("strokes"), 1, "the Pencil on the grip draws nothing")
        let moved = field("history")
        XCTAssertNotEqual(moved, history)

        // The resize handle is below the view: zoom out to reach it.
        run("zoom 40 600 400")
        waitFor("zoomed out") { self.field("zoom") == "40%" }
        let handle = frame("image-resize")
        XCTAssertTrue(element("image-resize").isHittable)
        drag((handle.midX, handle.midY), (handle.midX - 100, handle.midY + 40))
        waitFor("the handle resizes it") { abs(self.num(self.image(id), "width") - (self.num(start, "width") - 250)) < 2 }
        let resized = image(id)
        XCTAssertEqual(num(resized, "x"), num(start, "x") + 60, accuracy: 1.5, "top-left kept")
        XCTAssertEqual(num(resized, "height") / num(resized, "width"), num(start, "height") / num(start, "width"), accuracy: 0.01)

        let index = { (h: String) in Int(h.split(separator: "/").first ?? "") ?? -1 }
        XCTAssertEqual(index(moved), index(history) + 1, "the move is one step")
        XCTAssertEqual(index(field("history")), index(moved) + 1, "the resize is one step")
        key("z", .command)
        waitFor("one undo: the size") { self.num(self.image(id), "width") == self.num(start, "width") }
        XCTAssertEqual(num(image(id), "x"), num(start, "x") + 60, accuracy: 1.5, "still moved")
        key("z", .command)
        waitFor("a second undo: the place") { self.num(self.image(id), "x") == self.num(start, "x") }
        XCTAssertEqual(int("images"), 1, "the import is a step of its own")
    }

    func test_stage2_085_stage2_087_thePageLayoutIsAskedOnceAndKept() {
        // Nothing chosen yet on this device (the bridge otherwise stores horizontal).
        launch(files: Self.files, arguments: ["-uiTestImportLayout", "ask"])
        run("import paste TWO")
        XCTAssertTrue(element("import-layout-prompt").waitForExistence(timeout: 20), "stage2-085: the question")
        XCTAssertEqual(element("import-layout-title").label, "How should pages be laid out?", "stage2-085")
        XCTAssertEqual(int("images"), 0, "stage2-085: the import waits for the answer")
        element("import-layout-horizontal").tap()
        waitFor("two pages", timeout: 20) { self.int("images") == 2 && self.idle }
        XCTAssertFalse(exists("import-layout-prompt"))
        run("import paste TWO")
        waitFor("stage2-087: two more pages, without asking", timeout: 20) { self.int("images") == 4 && self.idle }
        XCTAssertFalse(exists("import-layout-prompt"), "stage2-087: not asked again")
        let later = Array(images.suffix(2))
        XCTAssertEqual(num(later[1], "y"), num(later[0], "y"), "stage2-087: side by side")
        XCTAssertEqual(num(later[1], "x"), num(later[0], "x") + num(later[0], "width") * 1.06, accuracy: 0.01, "stage2-087")
    }

    func test_stage2_088_verticalPutsThePagesInOneColumn() {
        // Vertical as Settings → This iPad stores it (the same UserDefaults entry).
        launch(files: Self.files, arguments: ["-uiTestImportLayout", "vertical"])
        run("import paste TWO")
        waitFor("two pages", timeout: 20) { self.int("images") == 2 && self.idle }
        XCTAssertFalse(exists("import-layout-prompt"))
        let pages = images
        XCTAssertEqual(num(pages[1], "x"), num(pages[0], "x"), "stage2-088: one column")
        XCTAssertEqual(
            num(pages[1], "y"), num(pages[0], "y") + num(pages[0], "height") + 0.06 * num(pages[0], "width"), accuracy: 0.01, "stage2-088: a 6% gap"
        )
    }

    /// Issue #9: a page short enough to fit is centred (spec §10.3), and both
    /// its handles are on screen straight after the import.
    func test_issue9_aShortPageIsCentredWithItsHandlesInView() {
        XCUIDevice.shared.orientation = .landscapeLeft
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
        launch(files: ["WIDE": Self.file("wide.pdf", "application/pdf", Self.pdf([(400, 200)]))])
        touchesArePencil(true)
        run("import paste WIDE")
        waitFor("the page is active", timeout: 20) { self.idle && self.field("activeImage") != "none" }
        let id = field("activeImage")
        let start = image(id)
        let outline = frame("image-outline")
        XCTAssertEqual(outline.midY, canvas.frame.height / 2, accuracy: 1, "centred")
        XCTAssertEqual(outline.midX, canvas.frame.width / 2, accuracy: 1)
        XCTAssertTrue(element("image-grip").isHittable)
        XCTAssertTrue(element("image-resize").isHittable)
        let handle = frame("image-resize")
        drag((handle.midX, handle.midY), (handle.midX - 200, handle.midY))
        waitFor("the handle resizes it") { abs(self.num(self.image(id), "width") - (self.num(start, "width") - 200)) < 2 }
        key("z", .command)
        waitFor("one undo") { self.num(self.image(id), "width") == self.num(start, "width") }
    }

    func test_dbl_010_dbl_011_backspaceDeletesTheActiveImage() {
        launchWithAnImage()
        run("dblclick 500 375")
        waitFor("active") { self.active }
        backspace()
        waitFor("dbl-010: deleted") { self.int("images") == 0 }
        key("z", .command)
        waitFor("dbl-011: undo brings it back") { self.int("images") == 1 }
    }
}
