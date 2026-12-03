// SPDX-License-Identifier: AGPL-3.0-or-later

import XCTest

/// The app starts, opens a bundled sample board through the real codec and
/// renderer, and answers a pinch. State is read from accessibility values
/// (`board-canvas`: "zoom 100%; x 0.0; y 0.0; strokes 28; …").
final class SmokeTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func fields(_ canvas: XCUIElement) -> [String: String] {
        var out: [String: String] = [:]
        for part in (canvas.value as? String ?? "").components(separatedBy: "; ") {
            let pair = part.split(separator: " ", maxSplits: 1).map(String.init)
            if pair.count == 2 { out[pair[0]] = pair[1] }
        }
        return out
    }

    private func percent(_ text: String?) -> Double {
        Double((text ?? "").replacingOccurrences(of: "%", with: "")) ?? .nan
    }

    private func waitFor(_ what: String, timeout: TimeInterval = 10, _ condition: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTFail("timed out waiting for \(what)")
    }

    func testOpenSampleBoardAndPinchToZoom() {
        let app = XCUIApplication()
        // Without an account: the list of bundled sample boards (Debug).
        app.launchArguments = ["-sampleBoard", "list"]
        app.launch()

        let row = app.buttons["sample-board-shapes"]
        XCTAssertTrue(row.waitForExistence(timeout: 15), "the sample board list did not appear")
        row.tap()

        let canvas = app.descendants(matching: .any)["board-canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 10), "the board did not open")
        waitFor("the first paint") { (Int(self.fields(canvas)["paints"] ?? "0") ?? 0) >= 1 }

        let opened = fields(canvas)
        XCTAssertEqual(opened["zoom"], "100%")
        XCTAssertEqual(opened["strokes"], "28", "the shapes board has 28 strokes")
        
        canvas.pinch(withScale: 2, velocity: 2)
        waitFor("the zoom to change") { self.percent(self.fields(canvas)["zoom"]) > 110 }
        let zoomed = fields(canvas)
        XCTAssertGreaterThan(percent(zoomed["zoom"]), 110)
        app.buttons["toolbar-more"].tap()
        let readout = app.descendants(matching: .any)["more-zoom-value"].firstMatch
        XCTAssertTrue(readout.waitForExistence(timeout: 3))
        XCTAssertEqual(readout.label, zoomed["zoom"], "the Zoom row follows the camera")
        app.buttons["toolbar-more"].tap()

        canvas.pinch(withScale: 0.5, velocity: -2)
        waitFor("the zoom to go back down") { self.percent(self.fields(canvas)["zoom"]) < self.percent(zoomed["zoom"]) }

        app.buttons["toolbar-all-canvases"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5), "closing the board did not return to the list")
    }
}
