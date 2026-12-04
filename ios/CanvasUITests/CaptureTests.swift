// SPDX-License-Identifier: AGPL-3.0-or-later

import XCTest

/// Draws a board the way a person would — pen, highlighter, a held shape, the
/// eraser, undo — closes the app, opens it again, and saves a screenshot of
/// each step. Skipped unless a folder is named:
///
///     TEST_RUNNER_CAPTURE_DIR=/abs/path xcodebuild … test \
///         -only-testing:CanvasUITests/CaptureTests
///
/// Landscape, and whatever status bar the simulator shows (set it first:
/// docs/DEVELOPMENT.md § "iPad screenshots").
final class CaptureTests: BoardTestCase {
    private var folder = ""

    private func shoot(_ name: String) throws {
        settle(1.0)
        // The screen is captured as the panel is built, portrait; turn it
        // the way the device is held.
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

    /// A pointer script that writes a line of loops from `x`, like joined
    /// handwriting, `count` letters long.
    private func scribble(x: Double, y: Double, count: Int, size: Double, kind: String = "pen") -> String {
        var ops: [String] = []
        let steps = count * 24
        for step in 0...steps {
            let t = Double(step) / 24
            let px = x + t * size * 1.25 + sin(t * 2 * .pi) * size * 0.45
            let py = y - (1 - cos(t * 2 * .pi)) * size * 0.5 + sin(t * 0.9) * 4
            ops.append("\(step == 0 ? "down" : "move") 2 \(kind) \(String(format: "%.1f", px)) \(String(format: "%.1f", py))")
        }
        ops.append("up 2 \(kind) \(String(format: "%.1f", x + Double(count) * size * 1.25)) \(String(format: "%.1f", y))")
        return ops.joined(separator: ";")
    }

    /// A wobbly closed loop, held at the end so that it snaps (§3).
    private func roughEllipse(cx: Double, cy: Double, rx: Double, ry: Double) -> String {
        var ops: [String] = []
        for step in 0...48 {
            let angle = Double(step) / 48 * 2 * .pi
            let wobble = 1 + sin(angle * 5) * 0.04
            let px = cx + cos(angle) * rx * wobble
            let py = cy + sin(angle) * ry * wobble
            ops.append("\(step == 0 ? "down" : "move") 2 pen \(String(format: "%.1f", px)) \(String(format: "%.1f", py))")
        }
        ops.append("wait 900")
        ops.append("up 2 pen \(String(format: "%.1f", cx + rx)) \(String(format: "%.1f", cy))")
        return ops.joined(separator: ";")
    }

    private func line(_ from: (Double, Double), _ to: (Double, Double), hold: Bool = false) -> String {
        var ops = ["down 2 pen \(from.0) \(from.1)"]
        for step in 1...20 {
            let t = Double(step) / 20
            ops.append("move 2 pen \(from.0 + (to.0 - from.0) * t) \(from.1 + (to.1 - from.1) * t + sin(t * 9) * (hold ? 3 : 0))")
        }
        if hold { ops.append("wait 900") }
        ops.append("up 2 pen \(to.0) \(to.1)")
        return ops.joined(separator: ";")
    }

    private func next() {
        let button = element("bridge-next")
        let before = Int(button.value as? String ?? "") ?? 0
        button.tap()
        waitFor("the next script") { (Int(button.value as? String ?? "") ?? 0) > before }
        letThePalmGuardPass()
    }

    func test_capture_drawEraseUndoReopen() throws {
        guard let named = ProcessInfo.processInfo.environment["CAPTURE_DIR"], !named.isEmpty else {
            throw XCTSkip("no CAPTURE_DIR: nothing to capture")
        }
        folder = named
        XCUIDevice.shared.orientation = .landscapeLeft

        let pen = [
            scribble(x: 180, y: 300, count: 9, size: 34), scribble(x: 180, y: 380, count: 6, size: 34),
            scribble(x: 480, y: 380, count: 4, size: 34),
        ].joined(separator: ";wait 60;")
        let highlighter = scribble(x: 180, y: 520, count: 7, size: 44)
        let shapes = [
            roughEllipse(cx: 900, cy: 330, rx: 130, ry: 90), line((760, 520), (1060, 500), hold: true),
        ].joined(separator: ";wait 200;")
        let erase = line((500, 330), (560, 420)).replacingOccurrences(of: " pen ", with: " mouse ")

        app = XCUIApplication()
        app.launchArguments = ["-uiTestBridge", "quiet", "-uiTestReset", "YES", "-sampleBoard", "local"]
        for (index, script) in [pen, highlighter, shapes, erase].enumerated() { app.launchEnvironment["UITEST_SCRIPT_step\(index + 1)"] = script }
        app.launch()
        XCTAssertTrue(canvas.waitForExistence(timeout: 20))
        waitFor("the first paint") { self.int("paints") >= 1 }
        try shoot("01-empty-canvas")

        next()
        waitFor("the handwriting") { self.int("strokes") == 3 }
        try shoot("02-pen")

        element("tool-highlighter").tap()
        waitFor("the highlighter") { self.field("brush") == "highlighter" }
        let swatches = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'swatch-'"))
        if swatches.count > 2 { swatches.element(boundBy: 2).tap() }
        next()
        waitFor("the highlighter stroke") { self.int("strokes") == 4 }
        try shoot("03-highlighter")

        element("tool-pen").tap()
        waitFor("the pen") { self.field("brush") == "pen" }
        next()
        waitFor("the shapes") { self.int("strokes") == 6 }
        XCTAssertNotEqual(field("lastKind"), "freehand", "the held line snapped")
        try shoot("04-held-shapes-snapped")

        element("toolbar-palette").tap()
        XCTAssertTrue(element("palette-menu").waitForExistence(timeout: 3))
        try shoot("05-palette-menu")
        element("toolbar-palette").tap()
        element("toolbar-more").tap()
        XCTAssertTrue(element("more-menu").waitForExistence(timeout: 3))
        try shoot("06-more-menu")
        element("toolbar-more").tap()
        waitFor("the menu closes") { self.field("menu") == "none" }

        element("tool-eraser").tap()
        waitFor("the eraser") { self.field("brush") == "eraser" }
        next()
        waitFor("a stroke is erased") { self.int("strokes") < 6 }
        let erased = int("strokes")
        try shoot("07-erased")

        let saves = int("saves")
        element("toolbar-undo").tap()
        waitFor("undo brings it back") { self.int("strokes") == 6 }
        waitFor("the save") { self.int("saves") > saves }
        settle(1.0)
        try shoot("08-undone")
        XCTAssertLessThan(erased, 6)

        app.terminate()
        app.launchArguments = ["-uiTestReset", "NO", "-sampleBoard", "local"]
        app.launch()
        XCTAssertTrue(canvas.waitForExistence(timeout: 20))
        waitFor("the stored board") { self.int("strokes") == 6 }
        try shoot("09-reopened")
        XCUIDevice.shared.orientation = .portrait
    }
}
