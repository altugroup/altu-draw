// SPDX-License-Identifier: AGPL-3.0-or-later

import CryptoKit
import XCTest

/// Twins of the text box and LaTeX parts of web/e2e/stage2.mjs,
/// stage2b.mjs and stage3.mjs. Text is typed into the real `UITextView`.
final class TextTwinTests: BoardTestCase {
    private var editing: Bool { field("editing") != "none" }
    private var editorText: String { element("text-editor").value as? String ?? "" }

    func test_stage2_031_stage2_032_stage2_033_stage2_034_stage2_035_stage2_036_stage2_037_stage2_038_typingAndUndo() {
        launch()
        pointer(700, 120)
        key("t")
        waitFor("stage2-031: T makes a box") { self.editing && self.int("texts") == 1 }
        XCTAssertTrue(element("text-editor").waitForExistence(timeout: 3), "stage2-031")
        XCTAssertEqual(element("text-editor").value(forKey: "hasKeyboardFocus") as? Bool, true, "stage2-031: and focuses it")
        type("abc")
        settle(1.3) // the 1 s idle commit
        type("def")
        escape()
        waitFor("editing stops") { !self.editing }
        guard let box = texts.last else { return XCTFail("no text box") }
        let id = str(box, "id")
        XCTAssertEqual(str(box, "text"), "abcdef", "stage2-032")
        XCTAssertEqual(num(box, "width"), 260, "stage2-033")
        XCTAssertEqual(num(box, "height"), 80, "stage2-033")
        XCTAssertEqual(num(box, "fontSize"), 18, "stage2-033")
        XCTAssertEqual(num(box, "x"), 700, "stage2-033: at the pointer")
        key("z", .command)
        waitFor("stage2-034: one undo reverts the whole session") { self.str(self.texts.first { self.str($0, "id") == id }, "text") == "" && self.int("texts") == 1 }
        key("z", .command)
        waitFor("stage2-035: the next undo removes the box") { self.int("texts") == 0 }
        key("z", [.command, .shift])
        key("z", [.command, .shift])
        waitFor("stage2-036: redo brings the text back") { self.str(self.texts.first, "text") == "abcdef" }

        pointer(300, 500)
        key("t")
        waitFor("a second box") { self.int("texts") == 2 }
        escape()
        waitFor("stage2-037: the empty box is deleted") { self.int("texts") == 1 && !self.editing }
        key("z", .command)
        waitFor("stage2-038: undo reverts the typing before it") { self.int("texts") == 1 && self.str(self.texts.first, "text") == "" }
        key("z", [.command, .shift])
        waitFor("redo") { self.str(self.texts.first, "text") == "abcdef" }
    }

    func test_stage2_039_stage2_040_stage2_041_stage2_042_stage2_043_stage2_044_stage2_045_stage2_046_theTextTool() {
        launch()
        pointer(600, 120)
        key("t")
        waitFor("a box") { self.editing }
        type("abcdef")
        escape()
        waitFor("stopped") { !self.editing }

        element("tool-text").tap()
        waitFor("the Text tool") { self.field("tool") == "text" }
        tap(620, 140)
        waitFor("stage2-039: tapping the box edits it") { self.editing && self.exists("text-editor") }
        XCTAssertEqual(editorText, "abcdef", "stage2-039")
        type("\nline2\nline3\nline4\nline5")
        waitFor("stage2-040: the box grows") { self.num(self.texts.last, "height") > 80 }
        XCTAssertGreaterThan(frame("text-editor").height, 80, "stage2-040")
        element("swatch-#e4572e").tap()
        waitFor("stage2-041: recoloured") { self.str(self.texts.last, "color") == "#e4572e" }
        XCTAssertTrue(editing, "stage2-041: still editing")
        tap(500, 700)
        waitFor("stage2-042: tapping the board stops editing") { !self.editing && !self.exists("text-editor") }
        XCTAssertEqual(int("texts"), 1, "stage2-042")
        tap(500, 700)
        waitFor("stage2-043: the next tap makes a box") { self.editing && self.int("texts") == 2 }

        let grip = frame("text-grip")
        drag((grip.minX + 18, grip.minY + 11), (grip.minX + 68, grip.minY + 41))
        waitFor("stage2-044: the grip moves the box") { abs(self.num(self.texts.last, "x") - 550) < 1.5 && abs(self.num(self.texts.last, "y") - 730) < 1.5 }

        type("Area $x^2$ and $$\\frac{a}{b}$$")
        escape()
        waitFor("stopped") { !self.editing }
        waitFor("stage2-045: the formulas are rendered") { self.int("latexRenders") >= 1 }
        let rendered = int("latexRenders")
        settle(0.6)
        let withFormulas = pixelsLit(in: CGRect(x: 550, y: 730, width: 260, height: 110))
        openMoreMenu()
        element("tile-latex").tap()
        waitFor("LaTeX off") { self.field("latex") == "0" }
        escape()
        settle(0.6)
        let raw = pixelsLit(in: CGRect(x: 550, y: 730, width: 260, height: 110))
        XCTAssertNotEqual(withFormulas, raw, "stage2-046: the raw text looks different")
        openMoreMenu()
        element("tile-latex").tap()
        waitFor("LaTeX on") { self.field("latex") == "1" }
        XCTAssertGreaterThanOrEqual(rendered, 1)
    }

    /// How many pixels in a part of the canvas are lit.
    private func pixelsLit(in rect: CGRect) -> Int {
        guard let picture = canvas.screenshot().image.cgImage else { return -1 }
        let scale = CGFloat(picture.width) / canvas.frame.width
        let area = CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale)
        guard let part = picture.cropping(to: area) else { return -1 }
        var bytes = [UInt8](repeating: 0, count: part.width * part.height * 4)
        guard let context = CGContext(
            data: &bytes, width: part.width, height: part.height, bitsPerComponent: 8, bytesPerRow: part.width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return -1 }
        context.draw(part, in: CGRect(x: 0, y: 0, width: part.width, height: part.height))
        var lit = 0
        for index in stride(from: 0, to: bytes.count, by: 4) where bytes[index] > 140 { lit += 1 }
        return lit
    }

    func test_stage2_047_dbl_009_doubleClickEditsATextBox() {
        launch()
        pointer(300, 300)
        key("t")
        waitFor("a box") { self.editing }
        type("hello")
        escape()
        key("d")
        waitFor("Draw") { self.field("tool") == "draw" }
        run("dblclick 330 330")
        waitFor("stage2-047: editing") { self.editing && self.exists("text-editor") }
        XCTAssertEqual(field("tool"), "text", "dbl-009: and the Text tool is on")
        XCTAssertEqual(int("strokes"), 0, "the clicks drew nothing")
    }

    func test_stage3_077_stage3_078_escapeWithAMenuOpenKeepsEditing() {
        launch()
        pointer(600, 300)
        key("t")
        waitFor("a box") { self.editing }
        type("keep editing")
        element("toolbar-palette").tap()
        waitFor("the palette") { self.field("menu") == "palette" }
        escape()
        waitFor("the menu closes") { self.field("menu") == "none" }
        XCTAssertTrue(editing, "stage3-077")
        XCTAssertTrue(exists("text-editor"), "stage3-077")
        escape()
        waitFor("stage3-078: the next Escape stops editing") { !self.editing && !self.exists("text-editor") }
    }

    func test_stage3_119_stage3_120_tOpensABoxAndTypingIsNotShortcuts() {
        launch()
        key("p")
        pointer(400, 300)
        key("t")
        waitFor("stage3-119: Text, and a box") { self.field("tool") == "text" && self.exists("text-editor") }
        type("vkx")
        waitFor("the text") { self.editorText == "vkx" }
        XCTAssertEqual(field("tool"), "text", "stage3-120")
        XCTAssertEqual(field("brush"), "pen", "stage3-120: X did not pick the eraser")
    }

    func test_stage3_123_stage3_124_stage3_125_stage3_126_stage3_127_latexShownHeight() {
        launch()
        pointer(500, 200)
        key("t")
        waitFor("a box") { self.editing }
        type("$$\\begin{matrix}1\\\\2\\\\3\\\\4\\\\5\\\\6\\\\7\\end{matrix}$$")
        escape()
        waitFor("the formula") { self.int("latexRenders") >= 1 }
        waitFor("stage3-123: shown taller than stored") { self.num(self.texts.first, "shown") > self.num(self.texts.first, "height") + 20 }
        let stored = num(texts.first, "height")
        let shown = num(texts.first, "shown")

        key("v")
        waitFor("Select") { self.field("tool") == "select" }
        tap(520, 200 + stored + 30)
        waitFor("stage3-124: a press on the shown formula selects the box") { self.exists("selection-frame") }
        XCTAssertEqual(Double(frame("selection-frame").height), shown, accuracy: 2, "stage3-125")
        escape()
        waitFor("cleared") { !self.exists("selection-frame") }
        drag((480, 200 + stored + 20), (700, 200 + shown - 5))
        waitFor("stage3-126: a marquee over the lower part selects it") { self.exists("selection-frame") }
        escape()
        run("dblclick 520 \(200 + stored + 30)")
        waitFor("stage3-127: a double-click there edits the box") { self.editing && self.exists("text-editor") }
    }

    func test_stage2b_001_stage2b_002_stage2b_003_stage2b_004_stage2b_005_stage2b_006_resizeAndFontSize() {
        launch()
        pointer(300, 300)
        key("t")
        waitFor("a box") { self.editing }
        type("resize me")
        let se = frame("text-corner-se")
        drag((se.midX, se.midY), (se.midX + 100, se.midY + 50))
        waitFor("stage2b-001: resized") { abs(self.num(self.texts.first, "width") - 360) < 1.5 && abs(self.num(self.texts.first, "height") - 130) < 1.5 }
        XCTAssertEqual(num(texts.first, "x"), 300, "stage2b-001: top-left fixed")
        XCTAssertEqual(num(texts.first, "y"), 300, "stage2b-001")
        XCTAssertEqual(num(texts.first, "fontSize"), 18, "stage2b-002")
        let right = num(texts.first, "x") + num(texts.first, "width")
        let bottom = num(texts.first, "y") + num(texts.first, "height")
        let nw = frame("text-corner-nw")
        drag((nw.midX, nw.midY), (nw.midX + 600, nw.midY + 400))
        waitFor("stage2b-003: no smaller than 130 × 44") { abs(self.num(self.texts.first, "width") - 130) < 0.5 && abs(self.num(self.texts.first, "height") - 44) < 0.5 }
        XCTAssertEqual(num(texts.first, "x") + 130, right, accuracy: 0.5, "stage2b-003: opposite corner fixed")
        XCTAssertEqual(num(texts.first, "y") + 44, bottom, accuracy: 0.5, "stage2b-003")
        key("z", .command)
        waitFor("stage2b-004: one undo") { abs(self.num(self.texts.first, "width") - right + 300) < 0.5 }

        // Size while editing sets the font size.
        escape()
        run("dblclick 320 320")
        waitFor("editing again") { self.editing }
        openMoreMenu()
        element("more-size").adjust(toNormalizedSliderPosition: 0.6)
        waitFor("a bigger size") { (Double(self.field("size")) ?? 0) > 4.5 }
        let size = Double(field("size")) ?? 0
        XCTAssertEqual(field("menu"), "more", "the menu stays open while the slider moves")
        XCTAssertTrue(editing, "editing goes on while the slider moves")
        escape()
        waitFor("the menu closes") { self.field("menu") == "none" }
        XCTAssertTrue(editing, "still editing")
        XCTAssertEqual(num(texts.first, "fontSize"), max(18, 4 * size), accuracy: 0.01, "stage2b-005")
        key("z", .command)
        waitFor("stage2b-006: one undo") { self.num(self.texts.first, "fontSize") == 18 }
    }

    // ── web/e2e/stage2.mjs: the eraser removes text boxes, never images (spec §6.7, issue #12) ──

    func test_stage2_093_stage2_094_stage2_095_theEraserRemovesTextBoxes() {
        let png = Data(base64Encoded: Self.dotPNG)!
        let hash = SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined()
        let board = """
        {"images":[{"id":"00000000000000a1","x":0,"y":0,"width":960,"height":960,"layer":"behind","order":0,
        "format":"png","hash":"\(hash)","fileWidth":1,"fileHeight":1}],
        "texts":[{"id":"00000000000000b1","x":500,"y":300,"width":260,"height":80,"fontSize":18,"color":"#ffffff","text":"erase me"},
        {"id":"00000000000000b2","x":500,"y":520,"width":260,"height":80,"fontSize":18,"color":"#ffffff","text":"$$x^2$$"}]}
        """
        launch(files: ["DOT": Self.file("dot.png", "image/png", png)], boards: ["ERASE": board.replacingOccurrences(of: "\n", with: "")])
        run("store DOT;seed ERASE")
        waitFor("the board") { self.int("images") == 1 && self.int("texts") == 2 }
        key("p")
        drag((300, 200), (300, 450))
        waitFor("a stroke") { self.int("strokes") == 1 }

        element("tool-eraser").tap()
        waitFor("the eraser") { self.field("brush") == "eraser" }
        run("down 9 mouse 250 330;move 9 mouse 620 330;move 9 mouse 620 540;move 9 mouse 200 150;up 9 mouse 200 150")
        waitFor("stage2-093: the stroke and both text boxes (the LaTeX one too) go") { self.int("strokes") == 0 && self.int("texts") == 0 }
        XCTAssertEqual(int("images"), 1, "stage2-093: never the image")

        key("z", .command)
        waitFor("stage2-094: one undo brings both kinds back") { self.int("strokes") == 1 && self.int("texts") == 2 }

        element("tool-text").tap()
        waitFor("the Text tool") { self.field("tool") == "text" }
        tap(560, 330)
        waitFor("editing") { self.editing && self.exists("text-editor") }
        type(" now")
        element("tool-eraser").tap()
        waitFor("the eraser") { self.field("brush") == "eraser" && self.field("tool") == "draw" }
        run("down 9 mouse 480 400;move 9 mouse 520 360;up 9 mouse 520 360")
        waitFor("stage2-095: the box is erased with no editor left") {
            self.int("texts") == 1 && !self.editing && !self.exists("text-editor") && self.str(self.texts.first, "text") == "$$x^2$$"
        }
        key("z", .command)
        waitFor("stage2-095: one undo brings it back with its typing") { self.texts.contains { self.str($0, "text") == "erase me now" } }
    }
}
