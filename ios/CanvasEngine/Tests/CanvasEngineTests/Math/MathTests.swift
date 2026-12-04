// SPDX-License-Identifier: AGPL-3.0-or-later

import XCTest
@testable import CanvasEngine

/// "Convert to math" (spec §9.7). Twin of web/src/app/_lib/board/math/math.test.ts;
/// the pictures are checked against fixtures/math/raster.json, which the web
/// writes (web/src/test/fixtures/math.test.ts).
final class MathTests: XCTestCase {
    private var next = 0
    private func stroke(_ points: [(Double, Double)], color: String = "#000000") -> Stroke {
        next += 1
        return Stroke(color: color, geometry: .freehand(points: points.map { Point(x: $0.0, y: $0.1) }), id: "s\(next)", width: 3)
    }
    private func arc(_ cx: Double, _ cy: Double, _ r: Double, _ a0: Double, _ a1: Double) -> [(Double, Double)] {
        (0..<24).map { i in
            let a = a0 + (a1 - a0) * Double(i) / 23
            return (cx + r * cos(a), cy + r * sin(a))
        }
    }
    private func xSquared() -> [Stroke] {
        [stroke([(0, 20), (30, 60)]), stroke([(30, 20), (0, 60)]), stroke(arc(45, 8, 7, .pi, 2 * .pi + 0.6) + [(38, 24), (54, 24)])]
    }

    // ── The shared vector ──────────────────────────────────────────────

    func testPicturesMatchTheWeb() throws {
        let file = try Fixtures.json("math", "raster.json")
        for item in try file.list("cases") {
            let name = try item.str("name")
            let strokes = try item.list("strokes").enumerated().map { index, s in
                Stroke(color: try s.str("color"), geometry: try StrokeGeometry(s.get("geometry")), id: "m\(index)", width: try s.num("width"))
            }
            let picture = try XCTUnwrap(drawFormula(strokes), name)
            XCTAssertEqual(picture.width, try item.get("width").int(), name)
            XCTAssertEqual(picture.height, try item.get("height").int(), name)
            XCTAssertEqual(picture.data.reduce(0) { $0 + Int($1) }, try item.get("inkSum").int(), name)
            for pair in try item.list("ink") {
                let p = try pair.array()
                let index = try p[0].int()
                XCTAssertEqual(Int(picture.data[index]), try p[1].int(), "\(name) ink[\(index)]")
            }
            let tensor = try XCTUnwrap(mathModelInput(strokes))
            XCTAssertEqual(tensor.count, 3 * MATH_MODEL_SIDE * MATH_MODEL_SIDE)
            XCTAssertEqual(tensor.reduce(0.0) { $0 + Double($1) }, try item.num("tensorSum"), accuracy: 1e-6, name)
            for pair in try item.list("tensor") {
                let p = try pair.array()
                let index = try p[0].int()
                XCTAssertEqual(Double(tensor[index]), try p[1].double(), "\(name) tensor[\(index)]")
            }
        }
        for pair in try file.list("tidy") {
            let p = try pair.array()
            XCTAssertEqual(tidyLatex(try p[0].string()), try p[1].string())
        }
    }

    // ── Tokenizer ──────────────────────────────────────────────────────

    func testDecodesByteLevelTokensAndSkipsSpecialOnes() {
        let tokenizer = MathTokenizer(
            vocab: ["<s>": 1, "</s>": 2, "x": 5, "Ġ^": 6, "Ġ{": 7, "Ġ2": 8, "Ġ}": 9, "\\": 10, "alpha": 11],
            added: [(content: "<s>", id: 1, special: true), (content: "</s>", id: 2, special: true)]
        )
        XCTAssertEqual(tokenizer.decode([1, 5, 6, 7, 8, 9, 2]), "x^{2}")
        XCTAssertEqual(tokenizer.decode([10, 11]), "\\alpha")
    }

    func testTidyLatex() {
        XCTAssertEqual(tidyLatex(" x ^ { 2 } + \\frac { a } { b } "), "x^{2}+\\frac{a}{b}")
        XCTAssertEqual(tidyLatex("\\alpha x + \\int _ { 0 } ^ { 1 } \\sin x d x"), "\\alpha x+\\int_{0}^{1}\\sin xdx")
    }

    // ── Converting ─────────────────────────────────────────────────────

    func testConvertsSelectionsOfStrokesOnly() {
        let strokes = xSquared()
        var board = emptyBoard()
        board.strokes = strokes
        board.texts = [TextBox(color: "#000", fontSize: 18, height: 40, id: "t", text: "hi", width: 100, x: 0, y: 0)]
        XCTAssertEqual(convertibleStrokes(board, [strokes[0].id, strokes[1].id])?.count, 2)
        XCTAssertNil(convertibleStrokes(board, [strokes[0].id, "t"]))
        XCTAssertNil(convertibleStrokes(board, []))
        XCTAssertNil(convertibleStrokes(board, ["gone"]))
    }

    func testReplacesTheStrokesWithADisplayMathBoxOverTheInk() throws {
        let strokes = xSquared()
        var board = emptyBoard()
        board.strokes = strokes + [stroke([(200, 200), (210, 210)])]
        let box = try XCTUnwrap(mathTextBox(strokes, "x^{2}", zoom: 1, id: "box"))
        XCTAssertEqual(box.text, "$$x^{2}$$")
        XCTAssertEqual(box.color, "#000000")
        XCTAssertEqual(box.x + box.width / 2, 27, accuracy: 1)
        let bounds = try XCTUnwrap(inkBounds(strokes))
        XCTAssertEqual(box.fontSize, (bounds.maxY - bounds.minY) * MATH_FONT_RATIO, accuracy: 1e-9)
        let after = replaceWithMath(board, strokes, box)
        XCTAssertEqual(after.strokes.count, 1)
        XCTAssertEqual(after.texts.map(\.id), ["box"])
    }

    func testSizesTheBoxForTheZoom() throws {
        let box = try XCTUnwrap(mathTextBox([stroke([(0, 0), (4, 4)])], "x", zoom: 2))
        XCTAssertEqual(box.width, 65)
        XCTAssertEqual(box.fontSize, 7)
    }

    func testHasNothingToDrawWithoutStrokes() {
        XCTAssertNil(mathModelInput([]))
    }
}

#if canImport(WebKit)
import CanvasMath

/// The real model in the web view, when `node web/math-model.mjs` has fetched it.
final class MathModelTests: XCTestCase {
    @MainActor
    func testReadsHandwrittenXSquared() async throws {
        let model = Fixtures.repoRoot.appendingPathComponent("web/public/math")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: model.appendingPathComponent("encoder_model.onnx").path), "no model: node web/math-model.mjs")
        let arc = (0..<24).map { i -> Point in
            let a = Double.pi + (Double.pi + 0.6) * Double(i) / 23
            return Point(x: 45 + 7 * cos(a), y: 8 + 7 * sin(a))
        }
        let strokes = [
            Stroke(color: "#000000", geometry: .freehand(points: [Point(x: 0, y: 20), Point(x: 30, y: 60)]), id: "a", width: 3),
            Stroke(color: "#000000", geometry: .freehand(points: [Point(x: 30, y: 20), Point(x: 0, y: 60)]), id: "b", width: 3),
            Stroke(color: "#000000", geometry: .freehand(points: arc + [Point(x: 38, y: 24), Point(x: 54, y: 24)]), id: "c", width: 3),
        ]
        let recognizer = WebMathRecognizer(bundledModel: model, server: nil)
        let started = Date()
        let latex = try await recognizer.recognize(try XCTUnwrap(mathModelInput(strokes))) { _ in }
        print("MathModelTests: \(latex) in \(Int(Date().timeIntervalSince(started) * 1000)) ms")
        XCTAssertNotNil(latex.range(of: #"\^\{?2\}?$"#, options: .regularExpression), latex)
    }
}
#endif
