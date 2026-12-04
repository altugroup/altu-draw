// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasCas
import XCTest
@testable import CanvasEngine

/// "Autocomplete" (spec §9.7). Twin of web/src/app/_lib/board/math/autocomplete.test.ts;
/// the results are checked against fixtures/math/autocomplete.json, which the
/// web writes (web/src/test/fixtures/autocomplete.test.ts), by running the
/// bundled copy of the web's computer algebra (ios/cas-sync.mjs).
final class AutocompleteTests: XCTestCase {
    private struct Stored: Decodable {
        struct Box: Decodable {
            var line: String
            var result: StoredText
            var shownHeight: Double
            var source: StoredText
        }
        struct Options: Decodable {
            var latex: String
            var options: [AutocompleteOption]?
        }
        struct Source: Decodable {
            var source: String?
            var text: String
        }
        var boxes: [Box]
        var options: [Options]
        var sources: [Source]
    }

    private struct StoredText: Decodable {
        var color: String
        var fontSize: Double
        var height: Double
        var id: String
        var text: String
        var width: Double
        var x: Double
        var y: Double
        var box: TextBox { TextBox(color: color, fontSize: fontSize, height: height, id: id, text: text, width: width, x: x, y: y) }
    }

    private func stored() throws -> Stored {
        try JSONDecoder().decode(Stored.self, from: Data(contentsOf: Fixtures.url("math", "autocomplete.json")))
    }

    // ── The shared vector ──────────────────────────────────────────────

    func testWhichTextIsOneFormulaMatchesTheWeb() throws {
        for item in try stored().sources {
            XCTAssertEqual(mathSource(item.text), item.source, item.text)
        }
    }

    func testResultBoxesMatchTheWeb() throws {
        for item in try stored().boxes {
            XCTAssertEqual(autocompleteBox(item.source.box, shownHeight: item.shownHeight, line: item.line, id: "r1"), item.result.box, item.line)
        }
    }

    func testTheBundledComputerAlgebraOffersWhatTheWebOffers() async throws {
        let cas = JavaScriptCas()
        for item in try stored().options {
            let options = try await cas.autocompleteOptions(item.latex)
            XCTAssertEqual(options, item.options, item.latex)
        }
    }

    // ── The action ─────────────────────────────────────────────────────

    private final class FakeCas: AutocompleteEngine {
        var result: [AutocompleteOption]?
        var fails = false
        init(_ result: [AutocompleteOption]?) { self.result = result }
        func autocompleteOptions(_ latex: String) async throws -> [AutocompleteOption]? {
            if fails { throw JavaScriptCas.Failure.missingScript }
            return result
        }
    }

    private func engine(_ texts: [TextBox]) -> BoardEngine {
        let engine = BoardEngine(Board(images: [], strokes: [], texts: texts))
        engine.setTool(.select)
        return engine
    }

    private func formula(_ text: String = "$$12\\cdot 7+3=$$") -> TextBox {
        TextBox(color: "#ffffff", fontSize: 18, height: 80, id: "f1", text: text, width: 260, x: 200, y: 150)
    }

    @MainActor
    func testChoosingAResultAddsItUnderTheFormulaAsOneStep() async throws {
        let engine = engine([formula()])
        engine.select(["f1"])
        await openAutocomplete(engine, FakeCas([AutocompleteOption(kind: .calculate, line: "=87")]))
        let offer = try XCTUnwrap(engine.state.mathAutocomplete)
        XCTAssertEqual(offer.options, [AutocompleteOption(kind: .calculate, line: "=87")])

        XCTAssertTrue(applyAutocomplete(engine, offer.options![0]))
        XCTAssertNil(engine.state.mathAutocomplete)
        let added = try XCTUnwrap(engine.board.texts.last)
        XCTAssertEqual(added.text, "$$=87$$")
        XCTAssertEqual(added.x, 200)
        XCTAssertEqual(added.y, 230)
        XCTAssertEqual(added.width, 260)
        XCTAssertEqual(engine.state.selection, [added.id])
        XCTAssertEqual(engine.board.texts.first, formula())

        engine.undo()
        XCTAssertEqual(engine.board.texts, [formula()])
    }

    @MainActor
    func testNothingToOfferShowsANotice() async {
        let engine = engine([formula("$$x+y$$")])
        engine.select(["f1"])
        await openAutocomplete(engine, FakeCas([]))
        XCTAssertNil(engine.state.mathAutocomplete)
        XCTAssertEqual(engine.state.notice, AUTOCOMPLETE_NOTICE_NOTHING)

        await openAutocomplete(engine, FakeCas(nil))
        XCTAssertEqual(engine.state.notice, AUTOCOMPLETE_NOTICE_UNREADABLE)

        let failing = FakeCas([])
        failing.fails = true
        await openAutocomplete(engine, failing)
        XCTAssertEqual(engine.state.notice, AUTOCOMPLETE_NOTICE_FAILED)
    }

    @MainActor
    func testOnlyOneFormulaBoxIsCompleted() async {
        let engine = engine([formula("hello"), formula("$$1+1$$").with(id: "f2")])
        engine.select(["f1"])
        await openAutocomplete(engine, FakeCas([AutocompleteOption(kind: .calculate, line: "=2")]))
        XCTAssertNil(engine.state.mathAutocomplete)
        engine.select(["f1", "f2"])
        await openAutocomplete(engine, FakeCas([AutocompleteOption(kind: .calculate, line: "=2")]))
        XCTAssertNil(engine.state.mathAutocomplete)
    }

    @MainActor
    func testAChangedFormulaGetsNoResult() async throws {
        let engine = engine([formula()])
        engine.select(["f1"])
        await openAutocomplete(engine, FakeCas([AutocompleteOption(kind: .calculate, line: "=87")]))
        let option = try XCTUnwrap(engine.state.mathAutocomplete?.options?.first)
        var changed = formula()
        changed.text = "$$12\\cdot 7+4=$$"
        engine.commit(Board(images: [], strokes: [], texts: [changed]))
        XCTAssertFalse(applyAutocomplete(engine, option))
        XCTAssertEqual(engine.state.notice, AUTOCOMPLETE_NOTICE_CHANGED)
        XCTAssertEqual(engine.board.texts.count, 1)
    }
}

private extension TextBox {
    func with(id: String) -> TextBox {
        var box = self
        box.id = id
        return box
    }
}
