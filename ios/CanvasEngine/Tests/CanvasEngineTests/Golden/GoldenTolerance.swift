// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasRender
import CoreText
@testable import CanvasEngine

/// The tolerance of the golden comparison (fixtures/golden/README.md
/// "Comparing"): a pixel differs when any of its R, G, B, A values differs by
/// more than `threshold`; a picture matches when the share of differing
/// pixels is at most `maxRatio`.
struct GoldenTolerance {
    var threshold: Int
    var maxRatio: Double
}

/// Calibrated against the Core Graphics renderer (2026-12-02, goldens from
/// WebKit/Playwright 27.2; measurements in docs/DEVELOPMENT.md "Golden
/// renders on iPad"). fixtures/golden/README.md proposed 48 / 1%; measured,
/// the worst picture outside the handwriting page differs in 0.022% of its
/// pixels at threshold 48, so the default is 0.05%.
let GOLDEN_DEFAULT = GoldenTolerance(threshold: 48, maxRatio: 0.0005)

/// Pictures that need more than the default. The handwriting page is 1311
/// strokes about 2 device pixels wide: where a stroke doubles back on itself
/// WebKit's canvas covers the pixel fully and a Core Graphics bitmap context
/// covers it partly, which is 0.154% (fit) and 0.081% (home) of the pixels.
/// Prefer tightening to loosening.
let GOLDEN_TOLERANCE: [String: GoldenTolerance] = [
    "handwriting-page@fit.png": GoldenTolerance(threshold: 48, maxRatio: 0.003),
    "handwriting-page@home.png": GoldenTolerance(threshold: 48, maxRatio: 0.0016),
    // One line of the 14.5-unit paragraph lands one device pixel lower than
    // WebKit puts it at this view's 59.3% zoom (its baseline falls 0.1 px
    // from a pixel edge): 1977 pixels, 0.103% of the picture; measured
    // 0.134% in all. The same paragraph matches at 100% and 250%.
    "text-latex@fit.png": GoldenTolerance(threshold: 48, maxRatio: 0.0015),
]

/// Text the platform draws rather than this code: boxes with LaTeX (KaTeX
/// in the system's WebKit) and boxes with characters Hanken Grotesk does not
/// have (Greek, CJK, Hebrew, emoji: the system's fallback fonts and its
/// emoji pictures). Plain text in the board's own font is set by
/// `CanvasRender/TextBoxes.swift` and compared strictly like everything else.
///
/// The golden pictures come from Playwright's WebKit 27.2, which keeps a
/// line 1.25 × the font size tall; the system's WebKit (macOS 26, where
/// these tests run) rounds the line height down to whole pixels, so a
/// formula and the words around it sit up to a pixel from the golden, and
/// the fallback fonts differ in weight. These boxes are therefore left out
/// of the strict comparison and compared forgivingly: a pixel differs only
/// if nothing within `radius` pixels of it in the other picture is within
/// `threshold` of its colour. Measured 2026-12-02 (docs/DEVELOPMENT.md
/// "Golden renders on iPad"): at most 1.62% of the boxes' pixels
/// (`stickers-placed@fit`); a formula that is missing or a line out of
/// place is several times that.
let GOLDEN_PLATFORM_TEXT = (threshold: 48, radius: 2, maxRatio: 0.02)

/// The boards with such boxes. **This list only shrinks**; the test fails
/// if it does not name exactly those boards.
let GOLDEN_TEXT_MASKED_BOARDS: Set<String> = [
    "mixed-notes", "stickers-placed", "text-latex",
    // Added with the board itself (issue #13: text on light paper).
    "paper-lined",
]

/// Whether a box is drawn by the platform (see `GOLDEN_PLATFORM_TEXT`).
func goldenPlatformText(_ box: TextBox) -> Bool {
    if hasLatex(box.text) { return true }
    let font = BoardFont.font(18)
    for scalar in box.text.unicodeScalars where scalar.value > 0x20 {
        var units = Array(String(scalar).utf16)
        var glyphs = [CGGlyph](repeating: 0, count: units.count)
        // Hanken Grotesk itself, not its fallbacks.
        if !CTFontGetGlyphsForCharacters(font, &units, &glyphs, units.count) { return true }
    }
    return false
}

/// Boards where rendered text reaches outside its text box to the right (a
/// LaTeX formula wider than the box), and by how many board units. The mask
/// is widened by that much for those boards.
let GOLDEN_TEXT_OVERFLOW_RIGHT: [String: Double] = [
    "stickers-placed": 48,
]
