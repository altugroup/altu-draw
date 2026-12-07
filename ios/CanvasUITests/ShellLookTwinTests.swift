// SPDX-License-Identifier: AGPL-3.0-or-later

import XCTest

/// Twins of the look checks of web/e2e/stage3.mjs: the toolbar, its menus,
/// the key caps, the notice cards, and the panels in a narrow window. The
/// numbers and colours are the ones the browser checks assert.
///
/// One difference of mechanism runs through all of them: the web's boxes
/// are `border-box`, so "5 px padding" inside a 1 px border puts the content
/// 6 px in. The frames below are measured from the outer edge, border
/// included.
final class ShellLookTwinTests: LookTestCase {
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

    // ── §1, §14.1–§14.3: the page and the toolbar ──────────────────────

    func test_stage3_004_stage3_005_stage3_019_stage3_020_stage3_021_stage3_022_stage3_025_stage3_026_stage3_027_stage3_031_stage3_032_stage3_033_stage3_034_stage3_035_stage3_036_theToolbarLook() {
        launch()
        let look = self.look
        let app = look["app"] ?? [:]

        // The web declares the light scheme so that the system's dark mode
        // changes nothing; the app declares it in its Info.plist.
        XCTAssertEqual(str(app, "declaredScheme"), "Light", "stage3-004")
        XCTAssertEqual(str(app, "fontFamily"), "Hanken Grotesk", "stage3-005")
        XCTAssertEqual(str(app, "fontResolved"), "Hanken Grotesk", "stage3-005: the bundled font is registered")
        XCTAssertFalse(str(app, "fontFallback").isEmpty, "stage3-005: then the system's font")

        // stage3-019: icons, sizes and stroke widths.
        let icons: [(String, String, Double)] = [
            ("toolbar-all-canvases", "layout-grid", 18), ("toolbar-undo", "undo", 18), ("toolbar-redo", "redo", 18),
            ("tool-select", "mouse-pointer-2", 14), ("tool-pen", "pen", 14), ("tool-highlighter", "highlighter", 14), ("tool-eraser", "eraser", 14),
            ("tool-fill", "paint-bucket", 14), ("tool-text", "type", 14), ("toolbar-palette", "palette", 18),
            ("toolbar-stickers", "sticker", 18), ("toolbar-account", "circle-user", 18), ("toolbar-more", "ellipsis", 18),
        ]
        for (identifier, icon, size) in icons {
            let row = look[identifier] ?? [:]
            XCTAssertEqual(str(row, "icon"), icon, "stage3-019: \(identifier)")
            assertNear(row["iconSize"], size, "stage3-019: \(identifier) size")
            assertNear(row["iconStroke"], 2.6, "stage3-019: \(identifier) stroke")
        }

        // stage3-020 to 022: the web's tooltips are the names and hints here.
        XCTAssertEqual(element("toolbar-all-canvases").label, "All boards", "stage3-020")
        XCTAssertEqual(element("toolbar-undo").label, "Undo", "stage3-020")
        XCTAssertEqual(element("toolbar-redo").label, "Redo", "stage3-020")
        for (identifier, text) in [("toolbar-all-canvases", "All boards"), ("toolbar-undo", "Undo"), ("toolbar-redo", "Redo")] {
            XCTAssertEqual(str(look[identifier], "tooltip"), text, "stage3-020")
        }
        XCTAssertEqual(str(look["tool-select"], "tooltip"), "Select — drag an area, then move or resize it", "stage3-021")
        XCTAssertEqual(str(look["tool-fill"], "tooltip"), "Fill — tap inside a closed shape to colour it in", "stage3-022")
        XCTAssertEqual(str(look["tool-pen"], "tooltip"), "Pen (P)")

        // stage3-025: the chevron.
        let trigger = look["shape-trigger"] ?? [:]
        XCTAssertEqual(str(trigger, "trailing"), "chevron", "stage3-025")
        assertNear(trigger["chevronSize"], 12, "stage3-025")
        assertNear(trigger["chevronStroke"], 3, "stage3-025")

        let picture = shot()
        let bar = element("board-toolbar").frame
        let first = element("toolbar-all-canvases").frame
        let undo = element("toolbar-undo").frame
        let redo = element("toolbar-redo").frame

        // stage3-026: #0e1020, 1 px #2a2f45, 12 px radius, 5 px padding, 2 px gap, text #c3c8da.
        let toolbar = look["board-toolbar"] ?? [:]
        XCTAssertEqual(bar.height, 46, accuracy: 0.5, "stage3-026: 34 + 2 × 5 px padding + 2 × 1 px border")
        XCTAssertEqual(first.minX - bar.minX, 6, accuracy: 0.5, "stage3-026: 5 px padding inside the 1 px border")
        XCTAssertEqual(first.minY - bar.minY, 6, accuracy: 0.5, "stage3-026")
        XCTAssertEqual(redo.minX - undo.maxX, 2, accuracy: 0.5, "stage3-026: 2 px gap")
        assertColour(picture.pixel(bar.minX + 3.5, bar.midY), Self.panel, "stage3-026: background")
        assertColour(picture.pixel(bar.minX + 0.25, bar.midY), Self.border, "stage3-026: border")
        assertColour(picture.pixel(bar.minX + 1.25, bar.midY), Self.panel, "stage3-026: the border is 1 px")
        assertColour(picture.lightest(in: element("toolbar-palette").frame), Self.panelText, "stage3-026: icons #c3c8da")
        assertNear(toolbar["radius"], 12, "stage3-026")
        // A 12 px corner: 1.5 px in along the diagonal is outside it, 4.5 px is inside.
        XCTAssertNotEqual(picture.pixel(bar.minX + 1.5, bar.minY + 1.5), Self.panel, "stage3-026: the corner is rounded")
        assertColour(picture.pixel(bar.minX + 4.75, bar.minY + 4.75), Self.panel, "stage3-026: by about 12 px")
        XCTAssertEqual(str(toolbar, "fill"), "#0e1020")
        XCTAssertEqual(str(toolbar, "border"), "#2a2f45")
        XCTAssertEqual(str(toolbar, "text"), "#c3c8da")
        XCTAssertEqual(str(toolbar, "shadow"), "0 12 32 0 rgba(0, 0, 0, 0.6)", "stage3-027")

        // stage3-031: the active tool.
        let pen = element("tool-pen").frame
        XCTAssertEqual(pen.height, 34, accuracy: 0.5, "stage3-031")
        XCTAssertEqual(pen.width, 14 + 2 * 11, accuracy: 0.5, "stage3-031: 11 px padding either side of the 14 px icon")
        assertColour(picture.pixel(pen.minX + 4, pen.midY), Self.accent, "stage3-031: #2b44b7")
        assertColour(picture.lightest(in: pen), Self.white, "stage3-031: white")
        assertNear(look["tool-pen"]?["weight"], 600, "stage3-031")
        XCTAssertEqual(str(look["tool-pen.look"], "fill"), "#2b44b7")
        XCTAssertEqual(str(look["tool-pen.look"], "text"), "#ffffff")
        XCTAssertEqual(str(look["tool-select.look"], "fill"), "transparent")
        assertColour(picture.pixel(element("tool-select").frame.minX + 4, pen.midY), Self.panel, "an inactive tool has no background")

        // stage3-032: the divider, between All boards and Undo.
        XCTAssertEqual(undo.minX - first.maxX, 2 + 4 + 1 + 4 + 2, accuracy: 0.5, "stage3-032: 1 px wide with 4 px margins, in the 2 px gaps")
        let dividerX = Double(first.maxX) + 2 + 4 + 0.25
        assertColour(picture.pixel(dividerX, bar.midY), Self.border, "stage3-032: #2a2f45")
        assertColour(picture.pixel(dividerX - 1, bar.midY), Self.panel, "stage3-032: 1 px wide")
        assertColour(picture.pixel(dividerX + 1, bar.midY), Self.panel, "stage3-032: 1 px wide")
        XCTAssertEqual(picture.run(ofColour: Self.border, atX: dividerX, fromY: bar.minY + 2, toY: bar.maxY - 2), 22, accuracy: 0.5, "stage3-032: 22 px high")

        // stage3-033: the active quick swatch, from its centre outwards.
        let active = element("swatch-#ffffff").frame
        XCTAssertEqual(active.width, 20, accuracy: 0.5, "stage3-033")
        XCTAssertEqual(active.height, 20, accuracy: 0.5, "stage3-033")
        assertColour(picture.pixel(active.midX, active.midY), Self.white, "stage3-033: the colour")
        // (Leftwards: on the right the next swatch's ring is 4 px away, in the halo's last pixel.)
        assertColour(picture.pixel(active.midX - 9.5, active.midY), Self.panel, "stage3-033: 2 px #0e1020 border")
        assertColour(picture.pixel(active.midX - 11.5, active.midY), Self.accent, "stage3-033: 2 px #2b44b7 ring")
        assertColour(picture.pixel(active.midX - 13.5, active.midY), over(Self.accent, 0.35, Self.panel), "stage3-033: 4 px halo at 35%")
        assertColour(picture.pixel(active.midX - 15.5, active.midY), Self.panel, "stage3-033: the halo ends at 4 px")
        XCTAssertEqual(str(look["swatch-#ffffff"], "halo"), "rgba(43, 68, 183, 0.35)", "stage3-033")

        // stage3-034: an inactive one has a 1 px #2a2f45 ring.
        let idle = element("swatch-#171C38").frame
        // (Rightwards: on the left is the active swatch's halo.)
        assertColour(picture.pixel(idle.midX + 9, idle.midY), Self.panel, "stage3-034: the border")
        assertColour(picture.pixel(idle.midX + 10.25, idle.midY), Self.border, "stage3-034: the ring")
        assertColour(picture.pixel(idle.midX + 11.5, idle.midY), Self.panel, "stage3-034: 1 px")
        XCTAssertEqual(idle.minX - active.maxX, 4, accuracy: 0.5, "the swatches are 4 px apart")

        // stage3-035: the dropdown trigger.
        let shape = element("shape-trigger").frame
        XCTAssertEqual(shape.height, 34, accuracy: 0.5, "stage3-035")
        XCTAssertEqual(shape.width, 9 + 16 + 4 + 12 + 9, accuracy: 0.5, "stage3-035: 9 px padding, 4 px between the icon and the chevron")
        assertNear(trigger["font"], 13.12, "stage3-035: 0.82 rem")
        assertNear(trigger["weight"], 600, "stage3-035")

        // stage3-036: 180 ms on background, colour, transform; the swatch's ring too.
        XCTAssertEqual(app["reduceMotion"] as? Bool, false)
        for identifier in ["toolbar-undo.look", "tool-pen.look", "shape-trigger.look"] {
            assertNear(look[identifier]?["transition"], 0.18, "stage3-036: \(identifier)")
            XCTAssertEqual(str(look[identifier], "transitions"), "background, colour, transform", "stage3-036")
        }
        assertNear(look["swatch-#ffffff"]?["transition"], 0.18, "stage3-036: the swatch's ring")
    }

    func test_stage3_039_noTransitionsWithReducedMotion() {
        // XCUITest cannot reach the simulator's Reduce Motion setting; the
        // bridge turns on what the views read it through.
        launch(arguments: ["-uiTestReduceMotion", "YES"])
        let look = self.look
        XCTAssertEqual(look["app"]?["reduceMotion"] as? Bool, true)
        for identifier in ["toolbar-undo.look", "tool-pen.look", "shape-trigger.look", "toolbar-more.look"] {
            assertNear(look[identifier]?["transition"], 0, "stage3-039: \(identifier)")
        }
        assertNear(look["swatch-#ffffff"]?["transition"], 0, "stage3-039: the swatch's ring")
        element("shape-trigger").tap()
        XCTAssertTrue(element("shape-menu").waitForExistence(timeout: 3))
        assertNear(self.look["shape-option-line.look"]?["transition"], 0, "stage3-039: the options")
    }

    // ── §14.7: shortcut hints ──────────────────────────────────────────

    func test_stage3_040_stage3_041_stage3_042_stage3_043_stage3_054_stage3_067_shortcutHints() {
        // The Shortcuts tile is there with a hardware keyboard; a simulator
        // does not always report the Mac's.
        launch(arguments: ["-uiTestKeyboard", "YES"])
        let plain = element("tool-select").frame.width
        typeQuestionMark { self.int("hints") == 1 }
        XCTAssertEqual(int("hints"), 1)
        var look = self.look

        let tools = ["tool-select", "tool-pen", "tool-highlighter", "tool-eraser", "tool-fill", "tool-text"]
        XCTAssertEqual(tools.map { self.str(look[$0], "key") }.joined(), "VPHXKT", "stage3-040")
        XCTAssertEqual(tools.map { self.str(look["\($0).cap"], "text") }.joined(), "VPHXKT", "stage3-040: each is drawn as a key cap")
        // The cap is after the icon: 7 px on, and at least 20 px wide.
        XCTAssertEqual(element("tool-select").frame.width, plain + 7 + 20, accuracy: 0.5, "stage3-040, stage3-042: 7 px gap, 20 px minimum width")

        XCTAssertEqual(str(look["shape-trigger"], "trailing"), "key", "stage3-041")
        XCTAssertEqual(str(look["shape-trigger.cap"], "text"), "F", "stage3-041")
        XCTAssertEqual(element("shape-trigger").frame.width, 9 + 16 + 4 + 20 + 9, accuracy: 0.5, "stage3-041: the cap in the chevron's place")

        let cap = look["tool-select.cap"] ?? [:]
        assertNear(cap["minWidth"], 20, "stage3-042")
        assertNear(cap["paddingY"], 2, "stage3-042")
        assertNear(cap["paddingX"], 5, "stage3-042")
        XCTAssertEqual(str(cap, "border"), "#2a2f45", "stage3-042")
        assertNear(cap["radius"], 4, "stage3-042")
        XCTAssertEqual(str(cap, "fill"), "#1a1f3a", "stage3-042")
        assertNear(cap["weight"], 800, "stage3-042")
        assertNear(cap["font"], 10.88, "stage3-042: 0.68 rem")
        XCTAssertEqual(str(cap, "case"), "upper", "stage3-042")

        let active = look["tool-pen.cap"] ?? [:]
        XCTAssertEqual(str(active, "border"), "rgba(255, 255, 255, 0.26)", "stage3-043")
        XCTAssertEqual(str(active, "fill"), "rgba(255, 255, 255, 0.16)", "stage3-043")

        // The caps on screen: 3 px into each, beside the letter.
        let picture = shot()
        let select = element("tool-select").frame
        let pen = element("tool-pen").frame
        assertColour(picture.pixel(select.minX + 11 + 14 + 7 + 3, select.midY), Self.raised, "stage3-042: #1a1f3a")
        assertColour(picture.pixel(select.minX + 11 + 14 + 7 + 0.25, select.midY), Self.border, "stage3-042: 1 px #2a2f45 border")
        assertColour(picture.pixel(pen.minX + 11 + 14 + 7 + 3, pen.midY), over(Self.white, 0.16, Self.accent), "stage3-043: white at 16% on the blue")

        // stage3-054: the Size row's hint.
        openMoreMenu()
        look = self.look
        let hint = element("more-size-hint")
        XCTAssertTrue(hint.exists, "stage3-054")
        XCTAssertEqual(hint.label.lowercased(), "⌥ scroll", "stage3-054")
        XCTAssertEqual(str(look["more-size-row"], "hint"), "⌥ scroll", "stage3-054")
        XCTAssertFalse(element("more-opacity-hint").exists, "only the Size row has one")
        XCTAssertEqual(str(look["tile-back-to-start"], "key"), "O", "§14.7: Back to start shows O")

        // stage3-067: Shortcuts closes the menu and turns the hints off.
        let shortcuts = element("tile-shortcuts")
        XCTAssertTrue(shortcuts.exists, "stage3-067: the tile is there with a keyboard")
        XCTAssertEqual(shortcuts.value as? String, "on")
        shortcuts.tap()
        waitFor("stage3-067: the menu closes") { self.field("menu") == "none" }
        XCTAssertEqual(int("hints"), 0, "stage3-067: and the hints are off")
        XCTAssertEqual(str(self.look["tool-select"], "key"), "", "stage3-067: no key caps")
        XCTAssertEqual(element("tool-select").frame.width, plain, accuracy: 0.5, "stage3-067")
    }

    // ── §14.8: the dropdown and the palette ────────────────────────────

    func test_stage3_046_stage3_047_stage3_048_stage3_049_stage3_081_theDropdownAndThePalette() {
        launch()
        let trigger = element("shape-trigger")
        trigger.tap()
        let menu = element("shape-menu")
        XCTAssertTrue(menu.waitForExistence(timeout: 3))
        settle(0.4)
        snap("dropdown")
        var look = self.look
        var picture = shot()
        let options = ["freehand", "line", "square", "circle", "triangle", "rightTriangle"].map { element("shape-option-\($0)").frame }

        // stage3-046: 6 px below the trigger; left edges in line with the
        // trigger in the left half of the window, right edges in the right
        // half (where it is with the iPad upright).
        XCTAssertEqual(menu.frame.minY - trigger.frame.maxY, 6, accuracy: 0.5, "stage3-046")
        if trigger.frame.midX > app.windows.firstMatch.frame.width / 2 {
            XCTAssertEqual(menu.frame.maxX, trigger.frame.maxX, accuracy: 0.5, "stage3-046: §14.8 alignment")
        } else {
            XCTAssertEqual(menu.frame.minX, trigger.frame.minX, accuracy: 0.5, "stage3-046: §14.8 alignment")
        }

        // stage3-047: the current option.
        XCTAssertTrue(element("shape-option-freehand").isSelected, "stage3-047")
        XCTAssertFalse(element("shape-option-line").isSelected, "stage3-047")
        assertColour(picture.pixel(options[0].minX + 4, options[0].midY), Self.accent, "stage3-047: #2b44b7")
        assertColour(picture.lightest(in: options[0]), Self.white, "stage3-047: white")
        assertNear(look["shape-option-freehand"]?["weight"], 600, "stage3-047")

        // stage3-048: rows 8 × 12, 6 px radius, weight 500, 8 px gap, 120 ms.
        let row = look["shape-option-line"] ?? [:]
        assertNear(row["paddingY"], 8, "stage3-048")
        assertNear(row["paddingX"], 12, "stage3-048")
        assertNear(row["gap"], 8, "stage3-048")
        assertNear(row["weight"], 500, "stage3-048")
        assertNear(row["font"], 13.12, "stage3-048: 0.82 rem")
        assertNear(look["shape-option-line.look"]?["radius"], 6, "stage3-048")
        assertNear(look["shape-option-line.look"]?["transition"], 0.12, "stage3-048: 120 ms")
        assertColour(picture.pixel(options[1].minX + 4, options[1].midY), Self.panel, "stage3-048: no background")
        assertColour(picture.lightest(in: options[1]), Self.panelText, "stage3-048: #c3c8da")
        // The 16 px icon starts 12 px in; the row is its text line and 8 px above and below.
        XCTAssertGreaterThanOrEqual(options[1].height, 16 + 2 * 8, "stage3-048")
        XCTAssertLessThanOrEqual(options[1].height, 16 + 2 * 8 + 3, "stage3-048")
        XCTAssertTrue(options.allSatisfy { abs($0.height - options[0].height) < 0.5 }, "the rows are alike")
        // A 6 px corner on the current row: 0.75 px in is outside, 2.5 px inside.
        XCTAssertNotEqual(picture.pixel(options[0].minX + 0.75, options[0].minY + 0.75), Self.accent, "stage3-048: rounded")
        assertColour(picture.pixel(options[0].minX + 2.75, options[0].minY + 2.75), Self.accent, "stage3-048: by about 6 px")

        // stage3-049: #0e1020, #2a2f45, 12 px, 6 px padding, min 160, 2 px gap.
        XCTAssertEqual(menu.frame.width, 160, accuracy: 0.5, "stage3-049: the minimum width")
        XCTAssertEqual(options[0].minX - menu.frame.minX, 7, accuracy: 0.5, "stage3-049: 6 px padding inside the 1 px border")
        XCTAssertEqual(options[0].minY - menu.frame.minY, 7, accuracy: 0.5, "stage3-049")
        XCTAssertEqual(menu.frame.maxY - options[5].maxY, 7, accuracy: 0.5, "stage3-049")
        XCTAssertEqual(options[0].width, 160 - 14, accuracy: 0.5, "stage3-049: the rows fill the panel")
        for index in 1..<options.count {
            XCTAssertEqual(options[index].minY - options[index - 1].maxY, 2, accuracy: 0.5, "stage3-049: 2 px gap")
        }
        assertColour(picture.pixel(menu.frame.minX + 3.5, menu.frame.midY), Self.panel, "stage3-049: #0e1020")
        assertColour(picture.pixel(menu.frame.minX + 0.25, menu.frame.midY), Self.border, "stage3-049: 1 px #2a2f45")
        XCTAssertNotEqual(picture.pixel(menu.frame.minX + 1.5, menu.frame.minY + 1.5), Self.panel, "stage3-049: the corner is rounded")
        assertColour(picture.pixel(menu.frame.minX + 4.75, menu.frame.minY + 4.75), Self.panel, "stage3-049: by about 12 px")
        let panel = look["shape-menu.panel"] ?? [:]
        assertNear(panel["radius"], 12, "stage3-049")
        assertNear(panel["padding"], 6, "stage3-049")
        assertNear(panel["minWidth"], 160, "stage3-049")
        XCTAssertEqual(str(panel, "shadow"), "0 12 32 0 rgba(0, 0, 0, 0.6)", "§14.8")
        trigger.tap()
        waitFor("the dropdown closes") { self.field("menu") == "none" }

        // stage3-081: the palette.
        let paletteTrigger = element("toolbar-palette")
        paletteTrigger.tap()
        let palette = element("palette-menu")
        XCTAssertTrue(palette.waitForExistence(timeout: 3))
        settle(0.4)
        snap("palette")
        look = self.look
        picture = shot()
        let colours = ["#ffffff", "#171C38", "#C8F169", "#B9ADFF", "#00a6a6", "#66bfbf", "#e4572e", "#ff8a4c", "#f5c542"]
        let swatches = colours.map { element("palette-\($0)").frame }
        XCTAssertEqual(palette.frame.minY - paletteTrigger.frame.maxY, 6, accuracy: 0.5, "§14.8: 6 px below")
        XCTAssertEqual(swatches[0].minX - palette.frame.minX, 13, accuracy: 0.5, "stage3-081: 12 px padding inside the 1 px border")
        XCTAssertEqual(swatches[0].minY - palette.frame.minY, 13, accuracy: 0.5, "stage3-081")
        XCTAssertEqual(swatches[0].width, 24, accuracy: 0.5, "stage3-081: 24 px swatches")
        XCTAssertEqual(swatches[0].height, 24, accuracy: 0.5, "stage3-081")
        XCTAssertEqual(swatches[1].minX - swatches[0].maxX, 5, accuracy: 0.5, "stage3-081: 5 px gap")
        // 244 px takes eight swatches (8 × 24 + 7 × 5 = 227); the ninth starts the next row.
        XCTAssertEqual(swatches[7].minY, swatches[0].minY, accuracy: 0.5, "stage3-081: eight to a row")
        XCTAssertEqual(swatches[8].minX, swatches[0].minX, accuracy: 0.5, "stage3-081: wrapping within 244 px")
        XCTAssertEqual(swatches[8].minY - swatches[0].maxY, 5, accuracy: 0.5, "stage3-081: 5 px between the rows")
        XCTAssertEqual(palette.frame.width, 244 + 2 * 13, accuracy: 0.5, "stage3-081: 244 px between the paddings")
        assertNear(look["palette-menu"]?["wrap"], 244, "stage3-081")
        assertNear(look["palette-#171C38"]?["border"], 3, "stage3-081: 3 px border")
        // The second swatch from its centre: the colour to 9 px, the 3 px border, the 1 px ring.
        let navy = swatches[1]
        assertColour(picture.pixel(navy.midX + 7.5, navy.midY), [0x33, 0x3b, 0x61], "stage3-081: the colour")
        assertColour(picture.pixel(navy.midX + 10.5, navy.midY), Self.panel, "stage3-081: 3 px #0e1020 border")
        assertColour(picture.pixel(navy.midX + 12.5, navy.midY), Self.border, "the 1 px ring")
    }

    // ── §14.4: the ⋯ menu ──────────────────────────────────────────────

    func test_stage3_007_stage3_052_stage3_057_stage3_058_stage3_059_stage3_061_stage3_062_stage3_063_theMoreMenuLook() {
        launch()
        openMoreMenu()
        settle(0.4)
        let look = self.look
        let picture = shot()
        let menu = element("more-menu").frame

        // stage3-052: a panel named after its trigger.
        XCTAssertEqual(element("more-menu").label, "More tools", "stage3-052")
        XCTAssertEqual(element("toolbar-more").label, "More tools", "stage3-052")
        XCTAssertEqual(element("toolbar-more").value as? String, "expanded", "stage3-052: the trigger is marked open")
        XCTAssertEqual(menu.minY - element("toolbar-more").frame.maxY, 6, accuracy: 0.5, "§14.8: 6 px below")
        XCTAssertEqual(menu.maxX, element("toolbar-more").frame.maxX, accuracy: 0.5, "§14.8: right edges in line in the right half")

        // stage3-057: the slider rows.
        let row = element("more-size-row").frame
        let note = look["more-size-row"] ?? [:]
        XCTAssertGreaterThanOrEqual(row.height, 32, "stage3-057")
        XCTAssertEqual(row.minX - menu.minX, 9, accuracy: 0.5, "stage3-056: 8 px padding inside the 1 px border")
        XCTAssertEqual(row.width, 300 - 18, accuracy: 0.5, "stage3-057: the row fills the panel")
        XCTAssertEqual(element("more-opacity-row").frame.minY - row.maxY, 4, accuracy: 0.5, "stage3-056: 4 px gap")
        assertColour(picture.pixel(row.minX + 0.25, row.midY), Self.border, "stage3-057: 1 px #2a2f45 border")
        assertColour(picture.pixel(row.minX + 1.25, row.midY), Self.panel, "stage3-057: 1 px")
        XCTAssertNotEqual(picture.pixel(row.minX + 0.75, row.minY + 0.75), Self.border, "stage3-057: rounded")
        assertNear(note["radius"], 8, "stage3-057")
        assertNear(note["paddingY"], 2, "stage3-057")
        assertNear(note["paddingX"], 10, "stage3-057")
        assertNear(note["font"], 11.84, "stage3-057: 0.74 rem")
        assertNear(note["weight"], 600, "stage3-057")
        XCTAssertEqual(str(note, "text"), "#eceef7", "stage3-057")
        let label = element("more-size-label").frame
        XCTAssertEqual(label.minX - row.minX, 11, accuracy: 0.5, "stage3-057: 10 px padding inside the border")

        // stage3-058: the label, the value and the accent.
        XCTAssertEqual(element("more-size-label").label, "Size")
        XCTAssertEqual(label.width, 4.4 * 11.84, accuracy: 0.6, "stage3-058: 4.4 em")
        assertNear(note["labelOpacity"], 0.7, "stage3-058")
        assertColour(picture.lightest(in: label), over(Self.strong, 0.7, Self.panel), "stage3-058: the label at 70%", tolerance: 6)
        let value = element("more-size-value").frame
        XCTAssertEqual(value.width, 44, accuracy: 0.5, "stage3-058: 44 px")
        XCTAssertEqual(row.maxX - value.maxX, 11, accuracy: 0.5, "stage3-058: the value column ends the row")
        XCTAssertEqual(str(note, "valueAlign"), "center", "stage3-058")
        XCTAssertEqual(str(note, "figures"), "tabular", "stage3-058")
        XCTAssertEqual(str(note, "accent"), "#2b44b7", "stage3-058")
        assertColour(picture.lightest(in: value), Self.strong, "stage3-057: #eceef7")
        // Opacity is at 100%: the whole track is the accent colour.
        let slider = element("more-opacity").frame
        assertColour(picture.pixel(slider.midX, slider.midY), Self.accent, "stage3-058: accent #2b44b7", tolerance: 8)

        // stage3-059: a tile.
        let tile = element("tile-back-to-start").frame
        let tileNote = look["tile-back-to-start"] ?? [:]
        XCTAssertEqual(tile.height, 60, accuracy: 0.5, "stage3-059: 60 px")
        XCTAssertEqual(tile.width, (300.0 - 18 - 8) / 3, accuracy: 0.6, "stage3-060: three columns")
        assertColour(picture.pixel(tile.minX + 4, tile.minY + 4), Self.inset, "stage3-059: #151a30")
        XCTAssertNotEqual(picture.pixel(tile.minX + 0.75, tile.minY + 0.75), Self.inset, "stage3-059: rounded")
        assertNear(look["tile-back-to-start.look"]?["radius"], 8, "stage3-059")
        assertNear(tileNote["paddingY"], 8, "stage3-059")
        assertNear(tileNote["paddingX"], 4, "stage3-059")
        assertNear(tileNote["font"], 11.52, "stage3-059: 0.72 rem")
        assertNear(tileNote["weight"], 600, "stage3-059")
        assertColour(picture.lightest(in: tile), Self.panelText, "stage3-059: #c3c8da")

        // stage3-061, stage3-062: the tooltips are the tiles' hints.
        XCTAssertEqual(str(look["tile-latex"], "tooltip"), "Show LaTeX as formulas", "stage3-061")
        XCTAssertEqual(
            str(look["tile-pencil-only"], "tooltip"), "Only an Apple Pencil draws — one finger pans the board, two fingers zoom", "stage3-062"
        )

        // stage3-063: a tile that is on.
        let grid = element("tile-grid").frame
        XCTAssertEqual(element("tile-grid").value as? String, "on")
        assertColour(picture.pixel(grid.minX + 4, grid.minY + 4), Self.accent, "stage3-063: #2b44b7")
        assertColour(picture.lightest(in: grid), Self.white, "stage3-063: white")
        XCTAssertEqual(str(look["tile-grid.look"], "fill"), "#2b44b7", "stage3-063")
        XCTAssertEqual(str(look["tile-grid.look"], "text"), "#ffffff", "stage3-063")

        // The danger tile's hover colours (stage3-064 is the hover itself).
        XCTAssertEqual(str(look["tile-clear-board"], "hoverFill"), "rgba(224, 82, 82, 0.16)")
        XCTAssertEqual(str(look["tile-clear-board"], "hoverText"), "#f3a6a6")

        // stage3-007: without the grid the board is black.
        element("tile-grid").tap()
        waitFor("the grid goes off") { self.int("grid") == 0 }
        element("toolbar-more").tap()
        waitFor("the menu closes") { self.field("menu") == "none" }
        let paints = int("paints")
        waitFor("a paint without the grid") { self.int("paints") > paints || self.int("paints") >= 2 }
        settle(0.5)
        let board = shot()
        let window = app.windows.firstMatch.frame
        for (x, y) in [(window.midX, window.midY), (window.width * 0.25, window.height * 0.75), (window.width * 0.8, window.height * 0.4)] {
            assertColour(board.pixel(x, y), Self.black, "stage3-007: black at \(x), \(y)", tolerance: 0)
        }
        XCTAssertEqual(str(self.look["app"], "boardBackground"), "#000000", "stage3-007")
    }

    // ── §19: the notice cards ──────────────────────────────────────────

    func test_stage3_094_stage3_095_stage3_096_stage3_097_stage3_098_theNoticeCards() {
        launch(
            scripts: ["bad": "import paste NOTES"],
            files: ["NOTES": Self.file("notes.txt", "text/plain", Data("hello".utf8))]
        )
        touchesArePencil(true)
        drag((300, 400), (520, 470))
        let card = element("notice-card")
        XCTAssertTrue(card.waitForExistence(timeout: 3))
        run("bad")
        let error = element("import-error")
        XCTAssertTrue(error.waitForExistence(timeout: 5))
        settle(0.4)
        let look = self.look
        let picture = shot()
        let note = look["notice-card"] ?? [:]
        let stack = look["notice-stack"] ?? [:]
        let appNote = look["app"] ?? [:]
        let window = app.windows.firstMatch.frame
        let text = element("notice-text").frame
        let dismiss = element("notice-dismiss")

        // stage3-094: the card.
        XCTAssertEqual(text.minX - card.frame.minX, 13, accuracy: 0.5, "stage3-094: 12 px padding inside the 1 px border")
        XCTAssertEqual(text.minY - card.frame.minY, 11, accuracy: 0.5, "stage3-094: 10 px padding inside the border")
        XCTAssertEqual(card.frame.maxY - text.maxY, 11, accuracy: 0.5, "stage3-094")
        XCTAssertEqual(dismiss.frame.minX - text.maxX, 10, accuracy: 0.5, "stage3-094: a row with a 10 px gap")
        XCTAssertEqual(card.frame.maxX - dismiss.frame.maxX, 13, accuracy: 0.5, "stage3-094")
        XCTAssertEqual(dismiss.frame.minY, text.minY, accuracy: 0.5, "stage3-094: aligned at the top")
        // Lines of 12.5 px × 1.45 = 18.125 px.
        let lines = Double(text.height) / 18.125
        XCTAssertEqual(lines, lines.rounded(), accuracy: 0.06, "stage3-094: line height 18.125 px (\(text.height))")
        assertColour(picture.pixel(card.frame.minX + 6, card.frame.minY + 6), over(Self.white, 0.96, Self.black), "stage3-094: white at 96%")
        assertColour(
            picture.pixel(card.frame.minX + 0.25, card.frame.midY), over([23, 28, 56], 0.14, over(Self.white, 0.96, Self.black)),
            "stage3-094: 1 px rgba(23, 28, 56,0.14) border", tolerance: 6
        )
        XCTAssertNotEqual(picture.pixel(card.frame.minX + 1.5, card.frame.minY + 1.5), over(Self.white, 0.96, Self.black), "stage3-094: rounded")
        assertColour(picture.pixel(card.frame.minX + 4.75, card.frame.minY + 4.75), over(Self.white, 0.96, Self.black), "stage3-094: by about 12 px")
        XCTAssertEqual(str(note, "layout"), "row", "stage3-094")
        assertNear(note["gap"], 10, "stage3-094")
        assertNear(note["paddingY"], 10, "stage3-094")
        assertNear(note["paddingX"], 12, "stage3-094")
        assertNear(note["radius"], 12, "stage3-094")
        XCTAssertEqual(str(note, "fill"), "rgba(255, 255, 255, 0.96)", "stage3-094")
        XCTAssertEqual(str(note, "border"), "rgba(23, 28, 56, 0.14)", "stage3-094")
        XCTAssertEqual(str(note, "text"), "#171c38", "stage3-094")
        assertNear(note["font"], 12.5, "stage3-094")
        assertNear(note["lineHeight"], 18.125, "stage3-094")

        // stage3-095: the shadow, 10 px down, in the navy.
        XCTAssertEqual(str(note, "shadow"), "0 10 24 0 rgba(23, 28, 56, 0.16)", "stage3-095")

        // stage3-096: 8 px apart; at most min(460, width − 28) wide; only the cards take presses.
        XCTAssertEqual(error.frame.minY - card.frame.maxY, 8, accuracy: 0.5, "stage3-096: 8 px gap")
        XCTAssertEqual(error.frame.minX, card.frame.minX, accuracy: 0.5, "stage3-096: one column")
        XCTAssertLessThanOrEqual(card.frame.width, min(460, window.width - 28) + 0.5, "stage3-096")
        assertNear(stack["maxWidth"], min(460, Double(window.width) - 28 - num(stack, "safeLeft") - num(stack, "safeRight")), "stage3-096")
        let before = int("strokes")
        drag((Double(card.frame.maxX) + 60, Double(card.frame.midY)), (Double(card.frame.maxX) + 200, Double(card.frame.midY) - 30))
        waitFor("stage3-096: the Pencil draws beside the cards") { self.int("strokes") == before + 1 }
        XCTAssertTrue(card.exists, "stage3-096: and the card is still there")

        // stage3-097: the dismiss ×.
        XCTAssertEqual(dismiss.label, "Dismiss", "stage3-097")
        XCTAssertEqual(str(note, "dismiss"), "×", "stage3-097")
        assertNear(note["dismissFont"], 15, "stage3-097")
        assertNear(note["dismissOpacity"], 0.6, "stage3-097")
        XCTAssertEqual(dismiss.frame.height, 15 * 1.2, accuracy: 0.6, "stage3-097: 15 px at line height 1.2")

        // stage3-098: 14 px plus the safe area from the left and the bottom
        // (the window's own insets, read apart from the view).
        let safeLeft = num(appNote, "safeLeft")
        let safeBottom = num(appNote, "safeBottom")
        XCTAssertEqual(num(stack, "safeLeft"), safeLeft, accuracy: 0.01, "stage3-098: the stack sees the window's inset")
        XCTAssertEqual(num(stack, "safeBottom"), safeBottom, accuracy: 0.01, "stage3-098")
        XCTAssertEqual(card.frame.minX - window.minX, 14 + safeLeft, accuracy: 0.5, "stage3-098: left")
        XCTAssertEqual(window.maxY - error.frame.maxY, 14 + safeBottom, accuracy: 0.5, "stage3-098: bottom")

        // The error card's own colours (§19).
        let errorNote = look["import-error"] ?? [:]
        XCTAssertEqual(str(errorNote, "fill"), "rgba(255, 246, 243, 0.98)")
        XCTAssertEqual(str(errorNote, "border"), "rgba(228, 87, 46, 0.4)")
        XCTAssertEqual(str(errorNote, "text"), "#a13418")
        touchesArePencil(false)
    }

    // ── A narrow window (§14.1, §14.8) ─────────────────────────────────

    func test_stage3_028_stage3_100_stage3_101_stage3_103_aNarrowWindow() {
        // The bridge gives the app's window the web check's 420 × 700.
        launch(scripts: ["narrow": "window 420 700", "wide": "window 0 0"])
        run("narrow")
        waitFor("a 420 px window") { self.num(self.look["app"], "windowWidth") == 420 }
        settle(0.5)
        snap("narrow")

        // stage3-028: one row that never wraps, no wider than the window less 24 px, scrolling sideways.
        let bar = element("board-toolbar")
        XCTAssertLessThanOrEqual(bar.frame.width, 420 - 24 + 0.5, "stage3-104")
        XCTAssertEqual(bar.frame.midX, 210, accuracy: 0.5, "centred")
        let order = [
            "toolbar-all-canvases", "toolbar-undo", "toolbar-redo", "tool-select", "tool-pen", "tool-highlighter", "tool-eraser", "tool-fill",
            "tool-text", "shape-trigger", "swatch-#ffffff", "toolbar-palette", "toolbar-stickers", "toolbar-account", "toolbar-more",
        ]
        let frames = order.map { element($0).frame }
        for index in 1..<frames.count {
            XCTAssertEqual(frames[index].midY, frames[0].midY, accuracy: 0.5, "stage3-028: \(order[index]) is on the one row")
            XCTAssertGreaterThan(frames[index].minX, frames[index - 1].minX, "stage3-028: in order")
        }
        // One row high: 34 + 2 × 5 px padding + 2 × 1 px border, from 6 px
        // above the buttons. (Not the element's height: a scroll view's
        // element reaches up under the status bar.)
        XCTAssertEqual(bar.frame.maxY - (frames[0].minY - 6), 46, accuracy: 0.5, "stage3-028: one row")
        XCTAssertGreaterThan(frames.last!.maxX, bar.frame.maxX, "stage3-028: the row is wider than the toolbar")
        XCTAssertEqual(frames[0].minX - bar.frame.minX, 6, accuracy: 0.5, "it starts at its beginning")
        bar.swipeLeft()
        waitFor("stage3-028: it scrolls sideways") { self.element("toolbar-more").frame.maxX <= bar.frame.maxX - 5 }
        settle(0.6)
        XCTAssertEqual(bar.frame.maxX - element("toolbar-more").frame.maxX, 6, accuracy: 0.5, "stage3-028: to its end")
        XCTAssertEqual(bar.frame.width, 420 - 24, accuracy: 0.5, "the toolbar itself stays put")

        // stage3-100, 101, 103: each panel stays 8 px inside the window, 6 px under its trigger.
        for (trigger, panel, id) in [
            ("toolbar-more", "more-menu", "stage3-100"), ("toolbar-stickers", "sticker-drawer", "stage3-101"),
            ("toolbar-palette", "palette-menu", "stage3-103"),
        ] {
            XCTAssertTrue(element(trigger).isHittable, "\(id): \(trigger) is in view")
            element(trigger).tap()
            XCTAssertTrue(element(panel).waitForExistence(timeout: 3), id)
            settle(0.4)
            let frame = element(panel).frame
            XCTAssertGreaterThanOrEqual(frame.minX, 7.5, "\(id): \(frame)")
            XCTAssertLessThanOrEqual(frame.maxX, 420 - 7.5, "\(id): \(frame)")
            XCTAssertEqual(frame.minY - element(trigger).frame.maxY, 6, accuracy: 0.5, "\(id): under the trigger where it has scrolled to")
            XCTAssertLessThanOrEqual(frame.maxY, 700, "\(id): and inside the window's height")
            element(trigger).tap()
            waitFor("\(id): it closes") { self.field("menu") == "none" }
        }
        XCTAssertEqual(element("more-menu").exists, false)

        // The notice cards keep to the narrow window too (§19).
        run("wide")
        waitFor("the whole screen again") { self.num(self.look["app"], "windowWidth") > 420 }
    }

    // ── Hover, with a pointer device (§14.3, §14.4) ────────────────────

    func test_stage3_037_stage3_064_hover() throws {
        guard XCUIDevice.shared.supportsPointerInteraction else { throw XCTSkip("this simulator has no pointer device") }
        // XCUITest's hover() moves no pointer over SwiftUI's views on a
        // simulator: the bridge's `hover` draws the control as hovered. A real
        // pointer is on ios/REAL-DEVICE-CHECKLIST.md.
        launch(scripts: ["stickers": "hover toolbar-stickers", "clear": "hover tile-clear-board", "none": "hover none"])
        let stickers = element("toolbar-stickers")
        let rest = stickers.frame
        stickers.hover()
        settle(1)
        if look["toolbar-stickers.look"]?["hovered"] as? Bool != true { run("stickers") }
        waitFor("stage3-037: the hover look") { self.look["toolbar-stickers.look"]?["hovered"] as? Bool == true }
        settle(0.4)
        var look = self.look
        var picture = shot()
        XCTAssertEqual(str(look["toolbar-stickers.look"], "fill"), "#1a1f3a", "stage3-037")
        XCTAssertEqual(str(look["toolbar-stickers.look"], "text"), "#eceef7", "stage3-037")
        assertNear(look["toolbar-stickers.look"]?["lift"], 1, "stage3-037: 1 px lift")
        // On screen: the button's background, one pixel higher than the button rests.
        assertColour(picture.pixel(rest.minX + 4, rest.midY), Self.raised, "stage3-037: #1a1f3a")
        assertColour(picture.lightest(in: rest.insetBy(dx: 6, dy: 6)), Self.strong, "stage3-037: #eceef7")
        assertColour(picture.pixel(rest.midX, rest.minY - 0.75), Self.raised, "stage3-037: lifted 1 px")
        assertColour(picture.pixel(rest.midX, rest.maxY - 0.25), Self.panel, "stage3-037: lifted 1 px")

        run("none")
        openMoreMenu()
        let clear = element("tile-clear-board")
        clear.hover()
        settle(1)
        if self.look["tile-clear-board.look"]?["hovered"] as? Bool != true { run("clear") }
        waitFor("stage3-064: the hover look") { self.look["tile-clear-board.look"]?["hovered"] as? Bool == true }
        settle(0.4)
        look = self.look
        picture = shot()
        XCTAssertEqual(str(look["tile-clear-board.look"], "fill"), "rgba(224, 82, 82, 0.16)", "stage3-064")
        XCTAssertEqual(str(look["tile-clear-board.look"], "text"), "#f3a6a6", "stage3-064")
        let tile = clear.frame
        assertColour(picture.pixel(tile.minX + 5, tile.midY), over([224, 82, 82], 0.16, Self.panel), "stage3-064: the danger red at 16%")
        assertColour(picture.lightest(in: tile.insetBy(dx: 6, dy: 6)), [243, 166, 166], "stage3-064: #f3a6a6")
    }
}
