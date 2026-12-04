// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import XCTest

/// "Convert to math" (spec §9.7). Twin of web/e2e/math.mjs: handwritten
/// x² + 1, selected with the marquee, read on the device and replaced by a
/// LaTeX text box; undo brings the handwriting back. A Debug build bundles
/// the model when web/public/math holds it (`pnpm math:model`).
final class MathTwinTests: BoardTestCase {
    /// The same strokes as web/e2e/math.mjs, as pen events through the bridge.
    private static func handwriting() -> String {
        func stroke(_ id: Int, _ points: [(Double, Double)]) -> String {
            var ops = ["down \(id) pen \(points[0].0) \(points[0].1)"]
            for (index, p) in points.enumerated().dropFirst() {
                // Steps between points, as the browser's mouse moves do.
                let q = points[index - 1]
                for step in 1...2 {
                    let t = Double(step) / 2
                    ops.append("move \(id) pen \(q.0 + (p.0 - q.0) * t) \(q.1 + (p.1 - q.1) * t)")
                }
            }
            let last = points[points.count - 1]
            ops.append("up \(id) pen \(last.0) \(last.1)")
            ops.append("wait 60")
            return ops.joined(separator: ";")
        }
        func arc(_ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double, _ a0: Double, _ a1: Double, _ n: Int = 16) -> [(Double, Double)] {
            (0..<n).map { i in
                let a = a0 + (a1 - a0) * Double(i) / Double(n - 1)
                return (cx + rx * cos(a), cy + ry * sin(a))
            }
        }
        return [
            stroke(1, [(300, 300), (312, 318), (326, 340), (340, 362)]),
            stroke(2, [(340, 300), (326, 322), (313, 342), (298, 362)]),
            stroke(3, arc(366, 276, 10, 10, .pi * 1.05, .pi * 2.25) + [(356, 302), (378, 302)]),
            stroke(4, [(400, 331), (450, 331)]),
            stroke(5, [(425, 306), (425, 356)]),
            stroke(6, [(470, 312), (484, 300), (484, 362)]),
        ].joined(separator: ";")
    }

    private static let marquee = "down 7 pen 270 250;move 7 pen 400 320;move 7 pen 520 390;up 7 pen 520 390;wait 100"

    func test_math_001_to_math_005_convertSelectedHandwritingToLatex() {
        launch(scripts: ["write": Self.handwriting(), "marquee": Self.marquee])
        run("write")
        waitFor("six strokes drawn") { self.int("strokes") == 6 }

        key("v")
        // With the pen: drawing with it armed Pencil-only, where a finger pans.
        run("marquee")
        waitFor("all selected") { self.int("selection") == 6 }
        let pill = element("math-pill")
        XCTAssertTrue(pill.waitForExistence(timeout: 3), "the pill shows for a selection of ink")
        XCTAssertEqual(pill.label, "Convert to math")
        pill.tap()
        waitFor("the handwriting becomes one $$…$$ box", timeout: 60) { self.int("strokes") == 0 && self.texts.count == 1 }
        let text = str(texts.first, "text")
        print("MathTwinTests: \(text)")
        XCTAssertNotNil(text.range(of: #"^\$\$.+\$\$$"#, options: .regularExpression), text)
        waitFor("the formula is typeset", timeout: 15) { self.int("latexRenders") >= 1 }
        snap("math-converted")

        element("toolbar-undo").tap()
        waitFor("one undo brings the handwriting back") { self.int("strokes") == 6 && self.texts.isEmpty }
    }

    func test_mathPillOnlyWithASelection() {
        launch(scripts: ["write": Self.handwriting(), "marquee": Self.marquee])
        run("write")
        waitFor("six strokes drawn") { self.int("strokes") == 6 }
        key("v")
        // With the pen: drawing with it armed Pencil-only, where a finger pans.
        run("marquee")
        waitFor("all selected") { self.int("selection") == 6 }
        XCTAssertTrue(element("math-pill").waitForExistence(timeout: 3))
        escape()
        waitFor("nothing selected") { self.int("selection") == 0 }
        XCTAssertFalse(element("math-pill").exists, "no pill without a selection")
    }
}
