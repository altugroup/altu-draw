// SPDX-License-Identifier: AGPL-3.0-or-later

import XCTest

/// What the board twins share: launching into this device's canvas, reading
/// the board's state from its accessibility value, and input.
///
/// State is `board-canvas`'s value, "key value; key value; …"
/// (`BoardCanvasView.accessibilityValue`). Fingers and keys are real events
/// from XCUITest. A Pencil and several pointers at once come through the
/// Debug test bridge (Canvas/Debug/UITestBridge.swift).
class BoardTestCase: XCTestCase {
    var app: XCUIApplication!
    /// True at the start too: text typed by the test before this one has
    /// the same effect on this one's first key with a modifier.
    var typedSinceKey = true

    override func setUp() {
        continueAfterFailure = false
    }

    /// Start the app on this device's canvas. `reset` clears the stored
    /// board and the Pencil-only flags first.
    /// `files` ("name|type|base64") and `boards` (JSON) are what the bridge's
    /// `import`, `pasteboard`, `store` and `seed` ops name. `arguments` are
    /// further switches of the bridge (`-uiTestReduceMotion YES`, …).
    func launch(
        reset: Bool = true, board: String = "local", scripts: [String: String] = [:], files: [String: String] = [:], boards: [String: String] = [:],
        arguments: [String] = []
    ) {
        app = XCUIApplication()
        app.launchArguments = ["-uiTestBridge", "YES", "-uiTestReset", reset ? "YES" : "NO", "-sampleBoard", board] + arguments
        for (name, script) in scripts { app.launchEnvironment["UITEST_SCRIPT_\(name)"] = script }
        for (name, file) in files { app.launchEnvironment["UITEST_FILE_\(name)"] = file }
        for (name, json) in boards { app.launchEnvironment["UITEST_BOARD_\(name)"] = json }
        app.launch()
        XCTAssertTrue(canvas.waitForExistence(timeout: 20), "the board did not open")
        waitFor("the first paint") { self.int("paints") >= 1 }
    }

    /// With `TEST_RUNNER_UITEST_SNAP_DIR` set, the screen as a PNG there:
    /// for whoever is finding out why a check fails.
    func snap(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["UITEST_SNAP_DIR"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }

    var canvas: XCUIElement { app.descendants(matching: .any)["board-canvas"] }

    func element(_ identifier: String) -> XCUIElement { app.descendants(matching: .any)[identifier].firstMatch }

    var fields: [String: String] {
        var out: [String: String] = [:]
        for part in (canvas.value as? String ?? "").components(separatedBy: "; ") {
            let pair = part.split(separator: " ", maxSplits: 1).map(String.init)
            if pair.count == 2 { out[pair[0]] = pair[1] }
        }
        return out
    }

    func field(_ name: String) -> String { fields[name] ?? "" }

    // ── The board itself (the bridge's dump) ───────────────────────────

    typealias Row = [String: Any]

    var dump: Row {
        let text = element("bridge-dump").value as? String ?? "{}"
        return (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? Row ?? [:]
    }

    var strokes: [Row] { dump["strokes"] as? [Row] ?? [] }
    var texts: [Row] { dump["texts"] as? [Row] ?? [] }
    var images: [Row] { dump["images"] as? [Row] ?? [] }

    func num(_ row: Row?, _ name: String) -> Double { (row?[name] as? NSNumber)?.doubleValue ?? .nan }
    func str(_ row: Row?, _ name: String) -> String { row?[name] as? String ?? "" }
    func geometry(_ stroke: Row?) -> Row { stroke?["geometry"] as? Row ?? [:] }

    /// An element's frame in the canvas's points (the engine's screen space).
    func frame(_ identifier: String) -> CGRect {
        let origin = canvas.frame.origin
        return element(identifier).frame.offsetBy(dx: -origin.x, dy: -origin.y)
    }

    func exists(_ identifier: String) -> Bool { element(identifier).exists }

    /// The colour the canvas shows at a point: red, green, blue, 0–255.
    func pixel(_ x: Double, _ y: Double) -> [Int] {
        guard let picture = canvas.screenshot().image.cgImage else { return [] }
        let scale = Double(picture.width) / Double(canvas.frame.width)
        var bytes = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(
            data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return [] }
        // Draw the picture so that the pixel asked for lands on the one pixel there is.
        let px = (x * scale).rounded()
        let py = (y * scale).rounded()
        context.draw(picture, in: CGRect(x: -px, y: -(Double(picture.height) - 1 - py), width: Double(picture.width), height: Double(picture.height)))
        return bytes.prefix(3).map(Int.init)
    }

    // ── Files for the bridge ───────────────────────────────────────────

    /// A 1 × 1 PNG.
    static let dotPNG = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="

    static func file(_ name: String, _ type: String, _ data: Data) -> String { "\(name)|\(type)|\(data.base64EncodedString())" }

    /// A PDF of pages with the given sizes in points, each with a filled rectangle.
    static func pdf(_ pages: [(Int, Int)]) -> Data {
        var objects: [String] = ["<< /Type /Catalog /Pages 2 0 R >>", ""]
        var kids: [String] = []
        for (width, height) in pages {
            let number = objects.count + 1
            let content = "0 0.5 0 rg 10 10 \(width / 2) \(height / 2) re f"
            kids.append("\(number) 0 R")
            objects.append("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 \(width) \(height)] /Contents \(number + 1) 0 R /Resources << >> >>")
            objects.append("<< /Length \(content.count) >>\nstream\n\(content)\nendstream")
        }
        objects[1] = "<< /Type /Pages /Kids [\(kids.joined(separator: " "))] /Count \(pages.count) >>"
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
    func int(_ name: String) -> Int { Int(field(name)) ?? -1 }
    var zoomPercent: Double { Double(field("zoom").replacingOccurrences(of: "%", with: "")) ?? .nan }

    /// minX, minY, maxX, maxY of the last stroke, in board units.
    var lastBounds: [Double] { field("lastBounds").split(separator: ",").compactMap { Double($0) } }

    func waitFor(_ what: String, timeout: TimeInterval = 8, file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTFail("timed out waiting for \(what); state: \(canvas.value as? String ?? "?")", file: file, line: line)
    }

    /// Give the app a moment, then check nothing changed.
    func settle(_ seconds: TimeInterval = 0.4) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    // ── Input ──────────────────────────────────────────────────────────

    /// A point of the canvas, in points from its top-left corner.
    func at(_ x: Double, _ y: Double) -> XCUICoordinate {
        canvas.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    /// One finger (or, with the bridge in pen mode, the Pencil) down at
    /// `from`, dragged to `to` and lifted, without resting anywhere.
    func drag(_ from: (Double, Double), _ to: (Double, Double), hold: TimeInterval = 0) {
        at(from.0, from.1).press(forDuration: 0.05, thenDragTo: at(to.0, to.1), withVelocity: 600, thenHoldForDuration: hold)
    }

    func tap(_ x: Double, _ y: Double) { at(x, y).tap() }

    /// A hardware key.
    func key(_ key: String, _ modifiers: XCUIElement.KeyModifierFlags = []) {
        // After text was typed into the bridge's field, the simulator drops
        // the next hardware key with a modifier: a plain key the board
        // has no use for takes that place.
        if typedSinceKey, !modifiers.isEmpty { app.typeKey("q", modifierFlags: []) }
        typedSinceKey = false
        app.typeKey(key, modifierFlags: modifiers)
    }

    /// Run a script named in `launch(scripts:)` through the test bridge.
    func run(_ name: String) {
        let before = Int(element("bridge-run").value as? String ?? "") ?? 0
        let field = element("bridge-script")
        field.tap()
        // The tap can land before the field is ready to take the keyboard.
        let end = Date().addingTimeInterval(5)
        while (field.value(forKey: "hasKeyboardFocus") as? Bool) != true, Date() < end {
            settle(0.3)
            if (field.value(forKey: "hasKeyboardFocus") as? Bool) != true { field.tap() }
        }
        if (field.value(forKey: "hasKeyboardFocus") as? Bool) != true { snap("no-focus") }
        field.typeText(name + "\n")
        typedSinceKey = true
        waitFor("the script \(name)") { (Int(self.element("bridge-run").value as? String ?? "") ?? 0) > before }
    }

    /// Where the pointer is, for T, paste and sticker keys: a mouse move.
    func pointer(_ x: Double, _ y: Double) { run("move 9 mouse \(x) \(y)") }

    /// Escape goes through the test bridge: typed by XCUITest it never
    /// reaches the app.
    func escape() { run("key Escape") }

    /// As Escape: Backspace typed by XCUITest carries no key code.
    func backspace() { run("key Backspace") }

    /// Type into the text box being edited.
    func type(_ text: String) {
        let editor = element("text-editor")
        XCTAssertTrue(editor.waitForExistence(timeout: 3), "no text box is being edited")
        editor.typeText(text)
    }

    /// Read the simulator's touches as the Pencil's, or as fingers again.
    func touchesArePencil(_ pen: Bool) {
        let button = element("bridge-kind")
        if (button.value as? String == "pen") != pen { button.tap() }
        XCTAssertEqual(button.value as? String, pen ? "pen" : "finger")
    }

    /// A Pencil is (not) moving on the glass, for the toolbar palm guard.
    func pencilIsActive(_ active: Bool) {
        let button = element("bridge-pencil-active")
        if (button.value as? String == "on") != active { button.tap() }
        XCTAssertEqual(button.value as? String, active ? "on" : "off")
    }

    func openMoreMenu() {
        if field("menu") != "more" { element("toolbar-more").tap() }
        XCTAssertTrue(element("more-menu").waitForExistence(timeout: 3))
    }

    /// The Pencil was just on the glass: the toolbar ignores fingers for a
    /// second after it (§4.5). Wait that out.
    func letThePalmGuardPass() { settle(1.2) }
}
