// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasLatex
import CanvasRender
import CoreText
import XCTest
@testable import CanvasEngine

/// The Core Text layout of plain text boxes (`CanvasRender/TextBoxes.swift`)
/// against WebKit's own layout of the same box with the web app's CSS: the
/// same line breaks, and every character where WebKit puts it.
///
/// WebKit is asked directly (the offscreen page of `CanvasLatex`, which
/// reports each character's rectangle), so the check needs no stored
/// expectations and follows the WebKit of the machine it runs on.
///
/// Asserted: line breaks and horizontal positions. Vertical positions are
/// printed, not asserted: WebKit versions differ there (the system WebKit of
/// macOS 26 rounds the line height down to whole pixels, the WebKit 27.2
/// that drew the golden pictures keeps 1.25 × the font size), and the
/// vertical rule is held by the golden pictures (`GoldenRenderTests`).
final class TextMetricsTests: XCTestCase {
    static let fontURL = Fixtures.repoRoot.appendingPathComponent("ios/Canvas/Resources/Fonts/HankenGrotesk.ttf")

    @MainActor
    func testPlainTextMatchesWebKit() throws {
        BoardFont.register(Self.fontURL)
        let renderer = LatexRenderer(fontURL: Self.fontURL)
        var boxes: [(String, TextBox)] = []
        for name in try Fixtures.list("boards", suffix: ".json") {
            let board = try Board(Fixtures.json("boards", name))
            for box in board.texts where !hasLatex(box.text) && !box.text.isEmpty { boxes.append((name, box)) }
        }
        XCTAssertFalse(boxes.isEmpty)
        let verbose = ProcessInfo.processInfo.environment["TEXT_METRICS_VERBOSE"] != nil
        var worstX = 0.0, worstY = 0.0, worstPx = 0.0
        for (name, box) in boxes {
            let done = expectation(description: "measured")
            var web: WebTextMeasure?
            renderer.measurePlain(text: box.text, width: box.width, fontSize: box.fontSize) {
                web = $0
                done.fulfill()
            }
            wait(for: [done], timeout: 30)
            let measured = try XCTUnwrap(web, "WebKit did not measure \(name)")
            let layout = layoutTextBox(box)
            let unit = box.fontSize
            let units = Array(box.text.utf16)
            // Core Text: the x of every UTF-16 unit and the line it is on.
            var mine: [(x: Double, line: Int)?] = Array(repeating: nil, count: units.count)
            var offset = 0
            var paragraphStart = 0
            let pieces = box.text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
            var lineIndex = 0
            var remaining = layout.lines[...]
            for piece in pieces {
                let length = piece.utf16.count
                var covered = 0
                while covered < length, let line = remaining.first {
                    let range = CTLineGetStringRange(line.line)
                    for i in 0..<range.length {
                        let x = Double(CTLineGetOffsetForStringIndex(line.line, range.location + i, nil)) * line.scale + line.x
                        mine[paragraphStart + range.location + i] = (x, lineIndex)
                    }
                    covered += range.length
                    remaining = remaining.dropFirst()
                    lineIndex += 1
                }
                if length == 0 { lineIndex += 1 }
                paragraphStart += length + 1
                offset += 1
            }
            // Only the first unit of a composed character (an emoji family
            // joined with ZWJ, a letter with a combining mark) has a place.
            var inner = Set<Int>()
            let ns = box.text as NSString
            var at = 0
            while at < ns.length {
                let range = ns.rangeOfComposedCharacterSequence(at: at)
                for i in (range.location + 1)..<max(range.location + 1, range.location + range.length) { inner.insert(i) }
                at = range.location + max(1, range.length)
            }
            var webLines: [Double] = []
            var dxMax = 0.0
            var breaksDiffer = false
            var firstTop: Double?
            var charHeight = 0.0
            for (index, rect) in measured.chars.enumerated() {
                guard let rect, let at = mine[index], rect[2] > 0 else { continue }
                if !webLines.contains(where: { abs($0 - rect[1]) < 0.25 }) { webLines.append(rect[1]) }
                let webLine = webLines.firstIndex { abs($0 - rect[1]) < 0.25 }!
                firstTop = firstTop ?? rect[1]
                charHeight = rect[3]
                // Spaces at a line's end hang in both; their place does not matter.
                if units[index] == 0x20 || units[index] == 0x09 || inner.contains(index) { continue }
                // Second halves and joiners have no place of their own.
                if (0xdc00...0xdfff).contains(units[index]) || units[index] == 0x200d || units[index] == 0xfe0f || (0x0300...0x036f).contains(units[index]) { continue }
                // Right-to-left text: the two report opposite edges.
                if (0x0590...0x08ff).contains(units[index]) { continue }
                // A font too small for a whole-pixel line height sets every line at the same height.
                if (TEXT_LINE_HEIGHT * unit).rounded(.down) < 1 { continue }
                if webLine != at.line { breaksDiffer = true; continue }
                // WebKit reports a character's left edge as a whole pixel (rounded down).
                dxMax = max(dxMax, abs(rect[0] - at.x.rounded(.down)))
                worstPx = max(worstPx, abs(rect[0] - at.x.rounded(.down)) - 0.02 * unit)
                if verbose {
                    print("   unit \(index) (\(String(utf16CodeUnits: [units[index]], count: 1))): web x \(rect[0]) w \(rect[2]) mine \(at.x) d \(rect[0] - at.x)")
                }
            }
            let heightDiff = abs(measured.height - layout.height)
            // The top of WebKit's character box is its baseline less the font's ascent.
            let font = BoardFont.font(box.fontSize)
            let myTop = layout.lines.first?.top ?? 0
            let dy = abs((firstTop ?? myTop) - myTop)
            print(String(
                format: "text metrics %@ “%@” size %g: lines web %d mine %d%@, max dx %.4f em, top web %.3f mine %.3f (char box %.3f, A %.3f D %.3f), height web %.3f mine %.3f",
                name, String(box.text.prefix(18)).replacingOccurrences(of: "\n", with: "⏎"), unit, webLines.count, layout.lines.count,
                breaksDiffer ? " BREAKS DIFFER" : "", dxMax / unit, firstTop ?? .nan, myTop, charHeight, Double(CTFontGetAscent(font)),
                Double(CTFontGetDescent(font)), measured.height, layout.height
            ))
            XCTAssertFalse(breaksDiffer, "\(name): “\(box.text.prefix(24))” wraps differently from WebKit")
            // Heights agree to the rounding of the line height: at most half a unit a line, and one for the box.
            if (TEXT_LINE_HEIGHT * unit).rounded(.down) >= 1 {
                XCTAssertLessThanOrEqual(heightDiff, 0.5 * Double(layout.lines.count) + 1, "\(name): “\(box.text.prefix(24))” height")
            }
            worstX = max(worstX, dxMax / unit)
            worstY = max(worstY, dy / unit)
        }
        print(String(format: "text metrics: %d boxes; worst horizontal difference %.4f em, worst vertical %.4f em", boxes.count, worstX, worstY))
        // WebKit reports whole pixels: within one pixel and 0.02 em.
        XCTAssertLessThanOrEqual(worstPx, 1.0, "characters are set where WebKit sets them")
    }
}
