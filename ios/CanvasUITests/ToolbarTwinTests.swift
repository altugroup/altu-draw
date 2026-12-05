// SPDX-License-Identifier: AGPL-3.0-or-later

import XCTest

/// Twins of web/e2e/run2.mjs, dbl.mjs and stage3.mjs for what phase 5
/// builds: shortcut keys, the toolbar's defaults and layout, its menus and
/// the toolbar palm guard.
final class ToolbarTwinTests: BoardTestCase {
    /// "?" is Shift and another key, and which key depends on the keyboard
    /// layout the simulator has: "/" on a US keyboard, "+" (where US has
    /// "-") on a Swedish one. XCUITest types by US key position, so both are
    /// tried; the wrong one types "_" or "-", which is no shortcut.
    private func typeQuestionMark(until done: () -> Bool) {
        for usKey in ["/", "-", "/", "-"] {
            key(usKey, .shift)
            let end = Date().addingTimeInterval(1.5)
            while Date() < end {
                if done() { return }
                settle(0.1)
            }
        }
    }

    func test_run2_005_questionMarkShowsKeyCaps() {
        launch()
        XCTAssertEqual(int("hints"), 0)
        typeQuestionMark { self.int("hints") == 1 }
        XCTAssertEqual(int("hints"), 1, "? turns the hints on")
        typeQuestionMark { self.int("hints") == 0 }
        XCTAssertEqual(int("hints"), 0, "and off again")
    }

    /// Escape goes through the test bridge: typed by XCUITest it never
    /// reaches the app, and the simulator then drops every ⌘ shortcut until
    /// it is restarted (Xcode 26.6). The bridge calls the same `press` that
    /// a real key press does.
    func test_run2_006_escapeClosesTheDropdown() {
        launch(scripts: ["escape": "key Escape"])
        element("shape-trigger").tap()
        XCTAssertTrue(element("shape-menu").waitForExistence(timeout: 3))
        XCTAssertEqual(field("menu"), "shape")
        run("escape")
        waitFor("Escape closes it") { self.field("menu") == "none" }
        XCTAssertFalse(element("shape-menu").exists)
    }

    func test_run2_008_run2_009_theToolbarPalmGuard() {
        launch()
        drag((300, 400), (520, 470))
        waitFor("a stroke") { self.int("strokes") == 1 }

        pencilIsActive(true)
        element("toolbar-undo").tap()
        settle()
        XCTAssertEqual(int("strokes"), 1, "run2-008: a finger on Undo during Pencil activity is ignored")

        pencilIsActive(false)
        settle(1.2)
        element("toolbar-undo").tap()
        waitFor("run2-009: with no recent Pencil activity it works") { self.int("strokes") == 0 }
    }

    func test_dbl_008_twoQuickPencilTapsOnEmptyBoardStayAsTwoDots() {
        launch(scripts: ["taps": "down 2 pen 400 400;up 2 pen 400 400;wait 120;down 2 pen 402 401;up 2 pen 402 401"])
        run("taps")
        settle()
        XCTAssertEqual(int("strokes"), 2)
        XCTAssertEqual(int("lastPoints"), 1)
    }

    func test_stage3_008_stage3_009_stage3_010_stage3_011_stage3_012_stage3_013_stage3_014_stage3_015_stage3_016_defaults() {
        launch()
        XCTAssertEqual(field("tool"), "draw", "stage3-008")
        XCTAssertEqual(field("brush"), "pen", "stage3-008")
        XCTAssertEqual(element("tool-pen").value as? String, "on", "stage3-008")
        XCTAssertEqual(field("shape"), "freehand", "stage3-009")
        XCTAssertEqual(field("color"), "#ffffff", "stage3-010")
        XCTAssertEqual(element("swatch-#ffffff").value as? String, "on", "stage3-010")
        XCTAssertEqual(int("hints"), 0, "stage3-011")
        XCTAssertEqual(field("size"), "1.5", "stage3-012")
        XCTAssertEqual(field("opacity"), "1", "stage3-013")
        XCTAssertEqual(field("zoom"), "100%", "stage3-014")
        XCTAssertEqual([int("grid"), int("latex")], [1, 1], "stage3-015")
        XCTAssertEqual(int("pencilOnly"), 0, "stage3-016")

        openMoreMenu()
        XCTAssertEqual(element("more-size-value").label, "1.5", "stage3-012")
        XCTAssertEqual(element("more-opacity-value").label, "100%", "stage3-013")
        XCTAssertEqual(element("more-zoom-value").label, "100%", "stage3-014")
        XCTAssertEqual(element("tile-grid").value as? String, "on", "stage3-015")
        XCTAssertEqual(element("tile-latex").value as? String, "on", "stage3-015")
        XCTAssertEqual(element("tile-pencil-only").value as? String, "off", "stage3-016")
    }

    func test_stage3_017_stage3_029_stage3_030_stage3_104_toolbarLayout() {
        launch()
        let order = [
            "toolbar-all-canvases", "toolbar-undo", "toolbar-redo", "tool-select", "tool-pen", "tool-highlighter", "tool-eraser", "tool-fill",
            "tool-text", "shape-trigger", "swatch-#ffffff", "toolbar-palette", "toolbar-stickers", "toolbar-account", "toolbar-more",
        ]
        let frames = order.map { element($0).frame }
        for (index, frame) in frames.enumerated() {
            XCTAssertFalse(frame.isEmpty, "stage3-017: \(order[index]) is missing")
            if index > 0 { XCTAssertGreaterThan(frame.minX, frames[index - 1].minX, "stage3-017: \(order[index]) is out of order") }
            XCTAssertEqual(frame.midY, frames[0].midY, accuracy: 1, "stage3-017: one row")
        }
        let window = app.windows.firstMatch.frame
        let left = frames.first!.minX
        let right = frames.last!.maxX
        // 5 px of padding inside the 1 px border, each side of the row.
        XCTAssertEqual((left + right) / 2, window.midX, accuracy: 1, "stage3-029: centred")
        XCTAssertGreaterThanOrEqual(frames[0].minY - 6, 12, "stage3-029: at least 12 px from the top (more under a status bar)")
        XCTAssertLessThanOrEqual(right - left + 12, window.width - 24, "stage3-104")
        for name in ["toolbar-all-canvases", "toolbar-undo", "toolbar-redo", "toolbar-palette", "toolbar-more"] {
            XCTAssertEqual(element(name).frame.width, 34, accuracy: 0.5, "stage3-030: \(name)")
            XCTAssertEqual(element(name).frame.height, 34, accuracy: 0.5, "stage3-030: \(name)")
        }
    }

    func test_stage3_023_stage3_024_nothingToUndoOrDelete() {
        launch()
        XCTAssertFalse(element("toolbar-undo").isEnabled, "stage3-023")
        XCTAssertFalse(element("toolbar-redo").isEnabled, "stage3-023")
        XCTAssertFalse(element("toolbar-delete").exists, "stage3-024")
    }

    func test_stage3_044_stage3_050_stage3_051_shapeOptions() {
        launch()
        key("v")
        waitFor("Select") { self.field("tool") == "select" }
        element("shape-trigger").tap()
        let options = ["freehand", "line", "square", "circle", "triangle", "rightTriangle"].map { element("shape-option-\($0)") }
        XCTAssertTrue(options[0].waitForExistence(timeout: 3))
        XCTAssertEqual(options.map(\.label), ["Freehand", "Line", "Square", "Circle", "Triangle", "Right Triangle"], "stage3-044")
        for index in 1..<options.count {
            XCTAssertGreaterThan(options[index].frame.minY, options[index - 1].frame.minY, "stage3-044: in order")
        }
        XCTAssertTrue(options[0].isSelected, "the current option is marked")
        options[3].tap()
        waitFor("stage3-050: choosing closes the menu") { self.field("menu") == "none" }
        XCTAssertEqual(field("shape"), "circle")
        XCTAssertEqual(field("tool"), "draw", "stage3-051: choosing a shape switches to Draw")
    }

    func test_stage3_053_stage3_055_stage3_056_stage3_060_theMoreMenu() {
        // Shortcuts is only there with a hardware keyboard, which a
        // simulator does not always report: the bridge says there is one.
        launch(arguments: ["-uiTestKeyboard", "YES"])
        openMoreMenu()
        XCTAssertEqual(element("more-menu").frame.width, 300, accuracy: 0.5, "stage3-056")
        for (identifier, name) in [("more-size", "Brush size"), ("more-opacity", "Brush opacity"), ("more-zoom", "Board zoom")] {
            XCTAssertEqual(element(identifier).label, name, "stage3-055")
        }
        // The web's tiles in the web's order. The iPad has two of its own,
        // Add photo and Add file (spec/platforms.md), before Clear board.
        let expected = [
            ("tile-back-to-start", "Back to start", "locate-fixed"), ("tile-grid", "Grid", "grid-3x3"),
            ("tile-background", "Background", "wallpaper"), ("tile-latex", "LaTeX", "sigma"),
            ("tile-pencil-only", "Pencil only", "pencil-line"), ("tile-shortcuts", "Shortcuts", "keyboard"),
            ("tile-add-photo", "Add photo", "plus"), ("tile-add-file", "Add file", "folder-input"),
            ("tile-clear-board", "Clear board", "trash-2"),
        ]
        let found = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'tile-'")).allElementsBoundByIndex
        let tiles = found.sorted { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }
        XCTAssertEqual(tiles.map(\.identifier), expected.map(\.0), "stage3-053: in reading order")
        XCTAssertEqual(tiles.map(\.label), expected.map(\.1), "stage3-053")
        let web = tiles.map(\.label).filter { $0 != "Add photo" && $0 != "Add file" }
        XCTAssertEqual(
            web, ["Back to start", "Grid", "Background", "LaTeX", "Pencil only", "Shortcuts", "Clear board"], "stage3-053: the web's tiles, in its order"
        )
        let looks = (try? JSONSerialization.jsonObject(with: Data((element("look-dump").value as? String ?? "{}").utf8))) as? [String: Row] ?? [:]
        XCTAssertEqual(expected.map { self.str(looks[$0.0], "icon") }, expected.map(\.2), "stage3-053: with their icons")
        guard tiles.count == expected.count else { return }
        XCTAssertEqual(tiles[0].frame.minY, tiles[2].frame.minY, accuracy: 0.5, "stage3-060: three to a row")
        XCTAssertGreaterThan(tiles[3].frame.minY, tiles[2].frame.minY, "stage3-060")
        XCTAssertEqual(tiles[1].frame.minX - tiles[0].frame.maxX, 4, accuracy: 0.5, "stage3-060: 4 px gap")
        XCTAssertEqual(tiles[3].frame.minY - tiles[0].frame.maxY, 4, accuracy: 0.5, "stage3-060: 4 px between the rows")
        XCTAssertEqual(tiles[7].frame.width, tiles[0].frame.width, accuracy: 0.5, "stage3-060: a short last row keeps the column width")
        XCTAssertEqual(tiles[6].frame.minX, tiles[0].frame.minX, accuracy: 0.5, "stage3-060")
    }

    func test_stage3_065_stage3_066_stage3_068_stage3_069_stage3_070_moreMenuTiles() {
        launch()
        drag((300, 300), (400, 300))
        waitFor("a stroke") { self.int("strokes") == 1 }
        canvas.pinch(withScale: 2, velocity: 2)
        waitFor("zoomed") { self.zoomPercent > 110 }

        openMoreMenu()
        element("tile-back-to-start").tap()
        waitFor("stage3-065: the zoom is reset") { self.field("zoom") == "100%" }
        XCTAssertEqual(field("menu"), "more", "stage3-065: the menu stays open")

        element("tile-grid").tap()
        waitFor("stage3-066: the grid goes off") { self.int("grid") == 0 }
        XCTAssertEqual(element("tile-grid").value as? String, "off")
        element("tile-grid").tap()
        waitFor("stage3-066: and on") { self.int("grid") == 1 }

        element("tile-clear-board").tap()
        waitFor("stage3-068: the menu closes") { self.field("menu") == "none" }
        XCTAssertTrue(element("confirm-bar").waitForExistence(timeout: 3), "stage3-068: and asks inline")
        XCTAssertTrue(element("confirm-clear").exists, "stage3-069")
        XCTAssertTrue(element("confirm-cancel").exists, "stage3-069")
        element("confirm-cancel").tap()
        waitFor("the bar goes") { !self.element("confirm-bar").exists }
        XCTAssertEqual(int("strokes"), 1, "stage3-070: Cancel keeps the board")
    }

    func test_stage3_079_stage3_080_stage3_082_thePalette() {
        launch()
        element("toolbar-palette").tap()
        XCTAssertTrue(element("palette-menu").waitForExistence(timeout: 3))
        let colours = [
            "#ffffff", "#171C38", "#C8F169", "#B9ADFF", "#00a6a6", "#66bfbf", "#e4572e", "#ff8a4c", "#f5c542", "#2e7d32", "#7ac943",
        ]
        let swatches = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'palette-#'"))
        XCTAssertEqual(swatches.count, 15, "stage3-079")
        for colour in colours { XCTAssertTrue(element("palette-\(colour)").exists, "stage3-079: \(colour)") }

        element("palette-#00a6a6").tap()
        waitFor("the colour") { self.field("color") == "#00a6a6" }
        XCTAssertEqual(field("menu"), "palette", "stage3-080: picking keeps the popover open")

        tap(500, 700)
        waitFor("stage3-082: a press outside closes it") { self.field("menu") == "none" }
    }

    func test_stage3_091_stage3_092_theSlidersAreBehindThePalmGuard() {
        launch()
        openMoreMenu()
        pencilIsActive(true)
        element("more-opacity").adjust(toNormalizedSliderPosition: 0.3)
        settle()
        XCTAssertEqual(field("opacity"), "1", "stage3-091: a finger on a slider during Pencil activity changes nothing")
        pencilIsActive(false)
        settle(1.2)
        element("more-opacity").adjust(toNormalizedSliderPosition: 0.3)
        waitFor("stage3-092: with no recent Pencil activity it works") { self.field("opacity") != "1" }
    }

    func test_stage3_093_stage3_099_theNoticeCard() {
        launch()
        touchesArePencil(true)
        drag((300, 400), (520, 470))
        let card = element("notice-card")
        XCTAssertTrue(card.waitForExistence(timeout: 3))
        let window = app.windows.firstMatch.frame
        XCTAssertEqual(card.frame.minX, 14, accuracy: 1, "stage3-093: 14 px in from the left")
        XCTAssertLessThanOrEqual(card.frame.maxY, window.maxY - 14 + 0.5, "stage3-093: at least 14 px above the bottom")
        XCTAssertGreaterThan(card.frame.minY, window.midY, "stage3-093: at the bottom")
        touchesArePencil(false)
        letThePalmGuardPass()
        element("notice-dismiss").tap()
        waitFor("stage3-099: the notice dismisses") { !self.element("notice-card").exists }
        XCTAssertEqual(int("notice"), 0)
    }

    func test_stage3_105_stage3_106_stage3_107_stage3_108_stage3_109_stage3_110_toolKeys() {
        launch()
        key("v")
        waitFor("stage3-105: v → Select") { self.field("tool") == "select" }
        XCTAssertEqual(element("tool-select").value as? String, "on")
        key("k")
        waitFor("stage3-106: k → Fill") { self.field("tool") == "fill" }
        key("d")
        waitFor("stage3-107: d → Draw, with the pen") { self.field("tool") == "draw" && self.field("brush") == "pen" }
        key("x")
        waitFor("stage3-108: x → Stroke eraser") { self.field("brush") == "eraser" }
        key("H")
        waitFor("stage3-109: H → Highlighter") { self.field("brush") == "highlighter" }
        key("p")
        waitFor("stage3-110: p → Pen") { self.field("brush") == "pen" }
    }

    func test_stage3_111_stage3_112_stage3_113_stage3_114_stage3_115_stage3_116_stage3_117_stage3_118_stage3_122_shapeKeys() {
        launch()
        for (letter, shape, id) in [
            ("l", "line", "stage3-111"), ("s", "square", "stage3-112"), ("c", "circle", "stage3-113"), ("g", "triangle", "stage3-114"),
            ("r", "rightTriangle", "stage3-115"), ("f", "freehand", "stage3-116"),
        ] {
            key("v")
            waitFor("Select") { self.field("tool") == "select" }
            key(letter)
            waitFor("\(id): \(letter) → \(shape) and Draw") { self.field("shape") == shape && self.field("tool") == "draw" }
        }
        key("l", .option)
        settle()
        XCTAssertEqual(field("shape"), "freehand", "stage3-117: a letter with Alt is ignored")
        key("l", .control)
        settle()
        XCTAssertEqual(field("shape"), "freehand", "stage3-118: a letter with Ctrl is ignored")

        canvas.pinch(withScale: 2, velocity: 2)
        waitFor("zoomed") { self.zoomPercent > 110 }
        key("o")
        waitFor("stage3-122: O goes back to start") { self.field("zoom") == "100%" && self.field("x") == "0.0" }
    }
}
