// SPDX-License-Identifier: AGPL-3.0-or-later

import XCTest

/// Twins of the colour parts of web/e2e/stage2.mjs (spec §9.3): dragging
/// colours to, along and off the quick colours, and My colours. On this
/// device's sample board, which belongs to no account: the colours live in
/// memory there. The account parts (stage2-098, stage2-109) are in
/// `ColourAccountTwinTests`.
final class ColourTwinTests: BoardTestCase {
    static let six = ["#ffffff", "#333B61", "#e4572e", "#2563eb", "#2e7d32", "#f5c542"]

    var quick: [String] { field("quick").split(separator: ",").map(String.init) }

    /// A point of the window (the screen).
    func window(_ point: CGPoint) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x, dy: point.y))
    }

    /// Hold a swatch (as a finger: the hold of §9.3), drag it to `to` and let go.
    func dragColour(_ identifier: String, to: CGPoint) {
        let swatch = element(identifier)
        XCTAssertTrue(swatch.waitForExistence(timeout: 3), "no \(identifier)")
        swatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.6, thenDragTo: window(to), withVelocity: 300, thenHoldForDuration: 0.3)
        settle(0.3)
    }

    func centre(_ rect: CGRect) -> CGPoint { CGPoint(x: rect.midX, y: rect.midY) }

    /// Where a quick colour dragged to the trash under the toolbar lets go.
    var trashPoint: CGPoint { CGPoint(x: frame("quick-colours").midX, y: frame("board-toolbar").maxY + 12 + 20) }

    func openPalette() {
        if field("menu") != "palette" { element("toolbar-palette").tap() }
        XCTAssertTrue(element("palette-menu").waitForExistence(timeout: 3))
    }

    func test_stage2_096_stage2_097_stage2_099_stage2_100_stage2_101_stage2_102_stage2_103_stage2_104_dragAndDrop() {
        launch()
        XCTAssertEqual(quick, Self.six)
        let colour = field("color")
        openPalette()

        // A palette colour dropped between the second and third quick colours.
        let q1 = frame("swatch-#333B61")
        let q2 = frame("swatch-#e4572e")
        let between = CGPoint(x: (q1.maxX + q2.minX) / 2, y: q1.midY)
        dragColour("palette-#7b2cbf", to: between)
        let preview = field("colourPreview").split(separator: ",").compactMap { Double($0) }
        XCTAssertEqual(field("colourGap"), "2", "stage2-096: room was made where it lands")
        XCTAssertEqual(preview.count, 2, "stage2-096: the preview followed the touch")
        if preview.count == 2 {
            XCTAssertEqual(preview[0], Double(between.x), accuracy: 3, "stage2-096")
            XCTAssertEqual(preview[1], Double(between.y), accuracy: 3, "stage2-096")
        }
        XCTAssertEqual(quick, ["#ffffff", "#333B61", "#7b2cbf", "#e4572e", "#2563eb", "#2e7d32", "#f5c542"], "stage2-097")
        XCTAssertEqual(field("menu"), "palette", "stage2-099: the palette stays open")
        XCTAssertEqual(field("color"), colour, "stage2-099: the active colour is unchanged")
        XCTAssertFalse(exists("quick-colour-gap"), "the gap goes with the drag")

        // Reorder: the first quick colour dragged between the fourth and fifth.
        let fourth = frame("swatch-#e4572e")
        let fifth = frame("swatch-#2563eb")
        dragColour("swatch-#ffffff", to: CGPoint(x: (fourth.maxX + fifth.minX) / 2, y: fourth.midY))
        XCTAssertEqual(quick, ["#333B61", "#7b2cbf", "#e4572e", "#ffffff", "#2563eb", "#2e7d32", "#f5c542"], "stage2-100")

        // Remove: onto the trash under the toolbar.
        dragColour("swatch-#2e7d32", to: trashPoint)
        XCTAssertEqual(field("colourTrash"), "over", "stage2-101: the trash lit up")
        XCTAssertEqual(quick, ["#333B61", "#7b2cbf", "#e4572e", "#ffffff", "#2563eb", "#f5c542"], "stage2-101")
        XCTAssertFalse(exists("quick-colour-trash"), "stage2-102")

        // Remove: back onto the palette.
        dragColour("swatch-#f5c542", to: centre(frame("palette-menu")))
        XCTAssertEqual(quick, ["#333B61", "#7b2cbf", "#e4572e", "#ffffff", "#2563eb"], "stage2-103")

        // At the cap of eight, a drop on a swatch replaces it.
        for added in ["#00a6a6", "#66bfbf", "#ff8a4c"] {
            let last = frame("swatch-\(quick.last!)")
            dragColour("palette-\(added)", to: CGPoint(x: last.maxX + 10, y: last.midY))
        }
        let atCap = quick
        XCTAssertEqual(atCap.count, 8, "stage2-104: eight quick colours")
        dragColour("palette-#d946ef", to: centre(frame("swatch-\(atCap[2])")))
        XCTAssertEqual(field("colourReplace"), "2", "stage2-104: the swatch it replaces was marked")
        XCTAssertEqual(quick.count, 8, "stage2-104")
        XCTAssertEqual(quick[2], "#d946ef", "stage2-104")
        XCTAssertFalse(quick.contains("#e4572e"), "stage2-104")
    }

    func test_stage2_105_stage2_106_stage2_107_stage2_108_myColours() {
        launch(scripts: ["one": "colours #e4572e"])
        openPalette()

        // "+" opens the picker; a typed colour is added and chosen.
        element("add-colour").tap()
        XCTAssertTrue(element("colour-editor").waitForExistence(timeout: 3))
        let hex = element("colour-hex")
        hex.tap()
        hex.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12) + "#12ab9f")
        element("colour-save").tap()
        waitFor("stage2-105: added to My colours") { self.field("custom") == "#12ab9f" }
        XCTAssertTrue(exists("custom-#12ab9f"), "stage2-105")
        XCTAssertEqual(field("color"), "#12ab9f", "stage2-105: it is the active colour")

        // It drags onto the toolbar like a built-in one (dropped on the first, with room: inserted there).
        dragColour("custom-#12ab9f", to: centre(frame("swatch-#ffffff")).applying(.init(translationX: -6, y: 0)))
        XCTAssertEqual(quick.first, "#12ab9f", "stage2-106")

        // Held, it opens its editor; Delete removes it.
        element("custom-#12ab9f").press(forDuration: 0.8)
        XCTAssertTrue(element("colour-editor").waitForExistence(timeout: 3), "stage2-107: the editor opened")
        XCTAssertEqual(element("colour-hex").value as? String, "#12ab9f", "stage2-107")
        element("colour-delete").tap()
        waitFor("stage2-107: removed from My colours") { self.field("custom") == "" }
        XCTAssertFalse(exists("custom-#12ab9f"), "stage2-107")

        // The last quick colour stays.
        run("one")
        waitFor("one quick colour") { self.quick == ["#e4572e"] }
        settle(0.5)
        dragColour("swatch-#e4572e", to: trashPoint)
        XCTAssertEqual(field("colourTrash"), "disabled", "stage2-108: the trash says it cannot")
        XCTAssertEqual(quick, ["#e4572e"], "stage2-108")
    }
}
