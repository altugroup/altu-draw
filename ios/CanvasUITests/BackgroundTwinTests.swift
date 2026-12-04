// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasStore
import XCTest

/// Twins of web/e2e/stage2.mjs "Board backgrounds: paper, colour, grid
/// settings" (spec §13, §14.4): the Background panel of the "⋯" menu, the
/// board painted on its paper, default white ink on light paper, undo, a
/// relaunch and the Grid tile. The board's background is the canvas's
/// `background` field: "colour,pattern,spacing,lineOpacity,grid,major,margin".
final class BackgroundTwinTests: BoardTestCase {
    private let creamLined = "#f6f0e1,lined,large,0.16,1,1,1"

    private func openBackground() {
        openMoreMenu()
        element("tile-background").tap()
        // The panel takes the More menu's place (its elements sit in `more-menu`).
        XCTAssertTrue(element("background-back").waitForExistence(timeout: 3), "the Background panel opens")
    }

    private func closeMenu() {
        if field("menu") != "none" { element("toolbar-more").tap() }
        waitFor("the menu closes") { self.field("menu") == "none" }
    }

    /// The lightest of a few pixels of an empty part of the board: one of
    /// them is between the paper's lines.
    private func paperPixel() -> [Int] {
        var lightest: [Int] = []
        for (x, y) in [(700.0, 600.0), (707.0, 611.0), (713.0, 627.0)] {
            let rgb = pixel(x, y)
            if lightest.isEmpty || rgb.reduce(0, +) > lightest.reduce(0, +) { lightest = rgb }
        }
        return lightest
    }

    private func isCream(_ rgb: [Int]) -> Bool { rgb.count == 3 && rgb[0] > 215 && rgb[1] > 210 && rgb[2] > 195 }

    private func choose(_ identifier: String) {
        element(identifier).tap()
        settle(0.2)
    }

    /// Lined, Cream, Large, Strong and the margin line, as the web check chooses them.
    private func chooseCreamLined() {
        openBackground()
        choose("paper-lined")
        choose("background-colour-3")
        choose("spacing-large")
        choose("lines-2")
        choose("background-margin")
    }

    func test_stage2_110_stage2_111_stage2_112_stage2_113_stage2_114_choosingAPaper() {
        launch()
        openBackground()
        let papers = ["blank", "square", "dot", "lined", "graph", "isometric"]
        for paper in papers { XCTAssertTrue(exists("paper-\(paper)"), "stage2-110: \(paper)") }
        let order = papers.map { frame("paper-\($0)") }
        XCTAssertTrue(zip(order, order.dropFirst()).allSatisfy { ($0.minY, $0.minX) < ($1.minY, $1.minX) }, "stage2-110: in the web's order")
        XCTAssertEqual(element("paper-square").value as? String, "on", "stage2-110: Squares chosen")
        XCTAssertEqual(element("paper-square").label, "Squares")
        XCTAssertEqual(field("background"), "#000000,square,medium,0.08,1,1,0")

        choose("paper-lined")
        choose("background-colour-3")
        choose("spacing-large")
        choose("lines-2")
        choose("background-margin")
        waitFor("stage2-111: stored with the board") { self.field("background") == self.creamLined }
        XCTAssertEqual(element("background-colour-3").label, "Cream")

        closeMenu()
        waitFor("stage2-112: the board is painted cream") { self.isCream(self.paperPixel()) }

        // Default white ink on light paper: stored white, shown near-black (swatch too).
        XCTAssertEqual(field("color"), "#ffffff")
        drag((300, 400), (600, 400))
        waitFor("a stroke") { self.int("strokes") == 1 }
        XCTAssertEqual(field("lastColor"), "#ffffff", "stage2-113: stored as white")
        var darkest: [Int] = []
        for y in 397...403 {
            let rgb = pixel(450, Double(y))
            if darkest.isEmpty || rgb.reduce(0, +) < darkest.reduce(0, +) { darkest = rgb }
        }
        XCTAssertTrue(darkest.count == 3 && darkest.allSatisfy { $0 < 90 }, "stage2-113: shown near-black: \(darkest)")
        let looks = (try? JSONSerialization.jsonObject(with: Data((element("look-dump").value as? String ?? "{}").utf8))) as? [String: Row] ?? [:]
        XCTAssertEqual(str(looks["swatch-#ffffff"], "fill"), "#1a1a1a", "stage2-113: the swatch too")

        element("toolbar-undo").tap()
        waitFor("stage2-114: undo takes the stroke back") { self.int("strokes") == 0 }
        XCTAssertEqual(field("background"), creamLined, "stage2-114: but not the background")
    }

    func test_stage2_115_theBackgroundIsKeptAfterARelaunch() {
        launch()
        chooseCreamLined()
        waitFor("stored") { self.field("background") == self.creamLined }
        closeMenu()
        waitFor("the save") { self.int("saves") >= 1 }
        settle(0.8)
        app.terminate()

        launch(reset: false)
        XCTAssertEqual(field("background"), creamLined, "stage2-115: the background survived")
        waitFor("stage2-115: painted cream again") { self.isCream(self.paperPixel()) }
    }

    func test_stage2_116_stage2_117_theGridTileAndATypedColour() {
        launch()
        chooseCreamLined()
        waitFor("stored") { self.field("background") == self.creamLined }
        element("background-back").tap()
        XCTAssertTrue(element("tile-grid").waitForExistence(timeout: 3))

        element("tile-grid").tap()
        waitFor("stage2-116: Blank, the paper kept") { self.field("background") == "#f6f0e1,lined,large,0.16,0,1,1" }
        XCTAssertEqual(int("grid"), 0)
        XCTAssertEqual(element("tile-grid").value as? String, "off")
        element("tile-grid").tap()
        waitFor("stage2-116: and back") { self.field("background") == self.creamLined }

        element("tile-background").tap()
        let hex = element("background-hex")
        XCTAssertTrue(hex.waitForExistence(timeout: 3))
        hex.tap()
        hex.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 9) + "#2a4d3c\n")
        waitFor("stage2-117: the typed colour") { self.field("background").hasPrefix("#2a4d3c,") }
        choose("background-colour-2")
        choose("paper-dot")
        waitFor("stage2-117: then White dots") { self.field("background") == "#ffffff,dot,large,0.16,1,1,1" }
    }
}

/// stage2-118: a new board gets the last background chosen on this device.
/// New boards are made in the library, so this runs signed in on the local
/// stack (`pnpm db:start`).
final class BackgroundAccountTwinTests: AccountTestCase {
    func test_stage2_118_aNewBoardGetsTheLastBackgroundChosenOnThisDevice() {
        let session = now(60) { try await AccountTestCase.session(AccountTestCase.address("background")) }
        guard let session else { return XCTFail("could not sign in on the local stack (is `pnpm db:start` running?)") }
        launchApp(session: session)
        element("new-board").tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 15), "a new board opens")
        waitFor("the first paint") { self.int("paints") >= 1 }
        XCTAssertEqual(field("background"), "#000000,square,medium,0.08,1,1,0", "a first board has the default")

        openMoreMenu()
        element("tile-background").tap()
        XCTAssertTrue(element("background-back").waitForExistence(timeout: 3))
        element("background-colour-2").tap()
        element("paper-dot").tap()
        waitFor("chosen") { self.field("background") == "#ffffff,dot,medium,0.08,1,1,0" }
        element("toolbar-more").tap()
        appSent()

        element("toolbar-all-canvases").tap()
        until("the library") { self.exists("library-page") }
        element("new-board").tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 15), "another new board opens")
        waitFor("the first paint") { self.int("paints") >= 1 }
        XCTAssertEqual(field("background"), "#ffffff,dot,medium,0.08,1,1,0", "stage2-118")
    }
}
