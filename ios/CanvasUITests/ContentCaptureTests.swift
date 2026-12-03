// SPDX-License-Identifier: AGPL-3.0-or-later

import XCTest

/// The phase-6 pictures under design/captures/phase6: a text box with
/// LaTeX, handwriting next to it, a PDF and a picture imported, a selection
/// scaled, copied and pasted, a sticker saved and placed, and the board
/// after the app is opened again. Skipped unless a folder is named:
///
///     TEST_RUNNER_CAPTURE_DIR=/abs/path xcodebuild … test \
///         -only-testing:CanvasUITests/ContentCaptureTests
///
/// Landscape; nothing of the test bridge is in the pictures (`quiet`), and
/// no Pencil is used, so the "Pencil detected" notice never shows.
final class ContentCaptureTests: BoardTestCase {
    private var folder = ""

    private func shoot(_ name: String) throws {
        settle(1.2)
        let shot = XCUIScreen.main.screenshot().image
        guard let pixels = shot.cgImage else { return XCTFail("no picture") }
        let size = CGSize(width: pixels.height, height: pixels.width)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let turned = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let canvas = context.cgContext
            canvas.translateBy(x: 0, y: size.height)
            canvas.rotate(by: -.pi / 2)
            UIImage(cgImage: pixels).draw(in: CGRect(x: 0, y: 0, width: pixels.width, height: pixels.height))
        }
        guard let data = turned.pngData() else { return XCTFail("no PNG") }
        try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }

    private func next() {
        let button = element("bridge-next")
        let before = Int(button.value as? String ?? "") ?? 0
        button.tap()
        waitFor("the next script") { (Int(button.value as? String ?? "") ?? 0) > before }
        settle(0.3)
    }

    /// Joined loops, like a line of handwriting.
    private func scribble(x: Double, y: Double, count: Int, size: Double) -> String {
        var ops: [String] = []
        let steps = count * 24
        for step in 0...steps {
            let t = Double(step) / 24
            let px = x + t * size * 1.25 + sin(t * 2 * .pi) * size * 0.45
            let py = y - (1 - cos(t * 2 * .pi)) * size * 0.5 + sin(t * 0.9) * 4
            ops.append("\(step == 0 ? "down" : "move") 2 mouse \(String(format: "%.1f", px)) \(String(format: "%.1f", py))")
        }
        ops.append("up 2 mouse \(String(format: "%.1f", x + Double(count) * size * 1.25)) \(String(format: "%.1f", y))")
        return ops.joined(separator: ";")
    }

    /// Three A4 pages of typed notes.
    private func notesPdf() -> Data {
        var objects = ["<< /Type /Catalog /Pages 2 0 R >>", "", "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"]
        var kids: [String] = []
        for page in 1...3 {
            let number = objects.count + 1
            var content = "BT /F1 30 Tf 60 760 Td (Lecture notes, page \(page)) Tj ET\n0.2 0.3 0.7 RG 2 w 60 740 m 535 740 l S\n"
            for row in 0..<14 {
                let y = 690 - row * 40
                content += "0.85 g 60 \(y) \(300 + (row * 53 + page * 31) % 220) 10 re f\n"
            }
            content += "0.89 0.34 0.18 rg \(80 + page * 60) 90 150 90 re f"
            kids.append("\(number) 0 R")
            objects.append("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Contents \(number + 1) 0 R /Resources << /Font << /F1 3 0 R >> >> >>")
            objects.append("<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream")
        }
        objects[1] = "<< /Type /Pages /Kids [\(kids.joined(separator: " "))] /Count 3 >>"
        var out = "%PDF-1.4\n"
        var offsets: [Int] = []
        for (index, body) in objects.enumerated() {
            offsets.append(out.utf8.count)
            out += "\(index + 1) 0 obj\n\(body)\nendobj\n"
        }
        let xref = out.utf8.count
        out += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for offset in offsets { out += String(format: "%010d 00000 n \n", offset) }
        out += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
        return Data(out.utf8)
    }

    /// A drawn picture standing in for a photo.
    private func photo() -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width: 900, height: 600)
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.7) { context in
            let canvas = context.cgContext
            let colours = [UIColor(red: 0.07, green: 0.12, blue: 0.3, alpha: 1).cgColor, UIColor(red: 0.95, green: 0.6, blue: 0.3, alpha: 1).cgColor]
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colours as CFArray, locations: [0, 1])!
            canvas.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            UIColor(red: 1, green: 0.9, blue: 0.6, alpha: 1).setFill()
            canvas.fillEllipse(in: CGRect(x: 620, y: 300, width: 130, height: 130))
            UIColor(red: 0.05, green: 0.08, blue: 0.2, alpha: 1).setFill()
            canvas.move(to: CGPoint(x: 0, y: 600))
            for (x, y) in [(0, 470), (180, 380), (330, 460), (520, 340), (700, 450), (900, 400), (900, 600)] { canvas.addLine(to: CGPoint(x: x, y: y)) }
            canvas.fillPath()
        }
    }

    func test_capture_phase6_content() throws {
        guard let named = ProcessInfo.processInfo.environment["CAPTURE_DIR"], !named.isEmpty else {
            throw XCTSkip("no CAPTURE_DIR: nothing to capture")
        }
        folder = named
        XCUIDevice.shared.orientation = .landscapeLeft

        let handwriting = [
            scribble(x: 760, y: 240, count: 8, size: 34), scribble(x: 760, y: 320, count: 5, size: 34),
            scribble(x: 1010, y: 320, count: 3, size: 34),
        ].joined(separator: ";wait 60;")
        let steps = [
            "move 9 mouse 140 170;key t",
            "key p",
            handwriting,
            "key v",
            "key c meta;move 9 mouse 980 700;key v meta",
            "key Escape;key p",
            "import paste NOTES",
            "import paste PHOTO",
            "camera 300 107 25",
            "key Escape;key o",
        ]
        app = XCUIApplication()
        app.launchArguments = ["-uiTestBridge", "quiet", "-uiTestReset", "YES", "-sampleBoard", "local"]
        for (index, script) in steps.enumerated() { app.launchEnvironment["UITEST_SCRIPT_step\(index + 1)"] = script }
        app.launchEnvironment["UITEST_FILE_NOTES"] = Self.file("notes.pdf", "application/pdf", notesPdf())
        app.launchEnvironment["UITEST_FILE_PHOTO"] = Self.file("evening.jpg", "image/jpeg", photo())
        app.launch()
        XCTAssertTrue(canvas.waitForExistence(timeout: 20))
        waitFor("the first paint") { self.int("paints") >= 1 }

        // A text box with formulas, made wider with its corner handle.
        next()
        waitFor("a text box") { self.field("editing") != "none" }
        type("The quadratic formula\nFor $ax^2+bx+c=0$ the roots are\n$$x=\\frac{-b\\pm\\sqrt{b^2-4ac}}{2a}$$")
        let corner = frame("text-corner-se")
        drag((corner.midX, corner.midY), (corner.midX + 240, corner.midY + 10))
        try shoot("01-text-box-being-edited")

        // The keyboard covers the bridge: a tap on the board stops editing (§9.6).
        tap(1200, 420)
        waitFor("editing stops") { self.field("editing") == "none" }
        next()
        waitFor("the formulas") { self.int("latexRenders") >= 1 }
        next()
        waitFor("the handwriting") { self.int("strokes") == 3 }
        try shoot("02-text-latex-and-handwriting")

        // Select the handwriting, scale it, copy and paste it.
        next()
        waitFor("Select") { self.field("tool") == "select" }
        drag((730, 170), (1200, 360))
        waitFor("the handwriting is selected") { self.int("selection") == 3 }
        try shoot("03-selection-frame")
        let handle = frame("selection-corner-se")
        drag((handle.midX, handle.midY), (handle.midX + 70, handle.midY + 28))
        try shoot("04-selection-scaled")
        next()
        waitFor("the copy is pasted") { self.int("strokes") == 6 }
        try shoot("05-copied-and-pasted")

        // Save it as a sticker, and place the sticker from the drawer.
        element("sticker-pill").tap()
        waitFor("the sticker") { self.int("stickers") == 1 }
        element("toolbar-stickers").tap()
        XCTAssertTrue(element("sticker-drawer").waitForExistence(timeout: 3))
        try shoot("06-sticker-drawer")
        element("sticker-place-1").tap()
        waitFor("the sticker is placed") { self.int("strokes") == 9 }
        try shoot("07-sticker-placed")
        next()
        waitFor("the pen") { self.field("tool") == "draw" && self.int("selection") == 0 }

        // A three-page PDF, then a picture, which continues the column below it.
        next()
        waitFor("three pages", timeout: 30) { self.int("images") == 3 && self.field("importing") == "0" }
        try shoot("08-pdf-imported")
        next()
        waitFor("the picture", timeout: 30) { self.int("images") == 4 && self.field("importing") == "0" }
        next()
        waitFor("the overview") { self.field("zoom") == "25%" }
        try shoot("09-pdf-pages-and-a-picture")

        next()
        waitFor("home") { self.field("zoom") == "100%" && self.field("activeImage") == "none" }
        let saves = int("saves")
        waitFor("the save") { self.int("saves") >= saves }
        settle(1.5)
        try shoot("10-before-closing")

        app.terminate()
        app.launchArguments = ["-uiTestReset", "NO", "-sampleBoard", "local"]
        app.launch()
        XCTAssertTrue(canvas.waitForExistence(timeout: 20))
        waitFor("the stored board") { self.int("strokes") == 9 && self.int("images") == 4 && self.int("texts") == 1 }
        waitFor("the formulas again") { self.int("latexRenders") >= 1 }
        try shoot("11-reopened")

        // The text-latex sample board, for comparison with its golden picture.
        app.terminate()
        app.launchArguments = ["-uiTestReset", "NO", "-sampleBoard", "text-latex"]
        app.launch()
        XCTAssertTrue(canvas.waitForExistence(timeout: 20))
        waitFor("the formulas") { self.int("latexRenders") >= 1 }
        settle(1.5)
        try shoot("12-text-latex-sample-board")
        XCUIDevice.shared.orientation = .portrait
    }
}
