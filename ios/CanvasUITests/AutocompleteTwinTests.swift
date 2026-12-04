// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import XCTest

/// "Autocomplete" on a formula (spec §9.7). Twin of web/e2e/autocomplete.mjs:
/// a typed $$…$$ box, selected, offers its results (worked out on the
/// device), and the chosen one is added in a box under it as one undo step.
final class AutocompleteTwinTests: BoardTestCase {
    private var editing: Bool { field("editing") != "none" }

    private func typeBox(_ x: Double, _ y: Double, _ text: String) {
        escape()
        key("d")
        pointer(x, y)
        key("t")
        waitFor("a box") { self.editing }
        type(text)
        escape()
        waitFor("stopped") { !self.editing }
    }

    private func select(_ x: Double, _ y: Double) {
        key("v")
        waitFor("the Select tool") { self.field("tool") == "select" }
        tap(x, y)
        waitFor("selected") { self.int("selection") == 1 }
    }

    func test_autocomplete_001_to_autocomplete_010_aFormulaIsCompletedUnderItAsOneStep() {
        launch()
        typeBox(200, 400, "hello")
        select(230, 420)
        XCTAssertFalse(element("autocomplete-pill").exists, "plain text: no Autocomplete pill")

        typeBox(200, 150, "$$12\\cdot 7+3=$$")
        select(230, 170)
        let pill = element("autocomplete-pill")
        XCTAssertTrue(pill.waitForExistence(timeout: 3), "a formula box shows the Autocomplete pill")
        XCTAssertEqual(pill.label, "Autocomplete")
        pill.tap()
        let option = element("autocomplete-option-0")
        XCTAssertTrue(option.waitForExistence(timeout: 30), "the results are offered")
        XCTAssertFalse(element("autocomplete-option-1").exists, "one result")
        XCTAssertEqual(option.label, "Calculate, =87")
        waitFor("autocomplete-005: the result is shown with KaTeX", timeout: 15) { (option.value as? String) == "katex" }
        snap("autocomplete-offered")

        let source = texts.first { str($0, "text") == "$$12\\cdot 7+3=$$" }
        option.tap()
        waitFor("choosing it adds $$=87$$") { self.texts.contains { self.str($0, "text") == "$$=87$$" } }
        let added = texts.first { str($0, "text") == "$$=87$$" }
        XCTAssertEqual(num(added, "x"), num(source, "x"), accuracy: 0.01, "under the formula")
        XCTAssertGreaterThanOrEqual(num(added, "y"), num(source, "y") + num(source, "height") - 0.01, "under the formula")
        XCTAssertEqual(num(added, "width"), num(source, "width"), "in its style")
        XCTAssertEqual(num(added, "fontSize"), num(source, "fontSize"), "in its style")
        XCTAssertEqual(str(added, "color"), str(source, "color"), "in its style")
        XCTAssertFalse(element("autocomplete-menu").exists, "the menu closes")
        XCTAssertTrue(texts.contains { str($0, "text") == "$$12\\cdot 7+3=$$" }, "the formula is left as it was")

        element("toolbar-undo").tap()
        waitFor("one undo removes the result") { !self.texts.contains { self.str($0, "text") == "$$=87$$" } && self.int("texts") == 2 }
    }

    func test_autocomplete_011_to_autocomplete_014_solveAndNothingToDo() {
        launch()
        typeBox(600, 150, "$$x^2-5x+6=0$$")
        select(630, 170)
        element("autocomplete-pill").tap()
        let option = element("autocomplete-option-0")
        XCTAssertTrue(option.waitForExistence(timeout: 30), "the results are offered")
        XCTAssertTrue(option.label.hasPrefix("Solve for x"), option.label)
        escape()
        waitFor("Escape closes the results") { !self.exists("autocomplete-menu") }
        select(630, 170)
        element("autocomplete-pill").tap()
        XCTAssertTrue(option.waitForExistence(timeout: 10))
        option.tap()
        waitFor("solving adds x=2, x=3") { self.texts.contains { self.str($0, "text") == "$$x=2,\\quad x=3$$" } }

        typeBox(200, 600, "$$x+y$$")
        select(230, 620)
        element("autocomplete-pill").tap()
        waitFor("nothing to calculate: a notice") {
            self.int("notice") == 1 && self.app.staticTexts["There's nothing to calculate in this formula."].exists
        }
        XCTAssertFalse(exists("autocomplete-menu"), "no menu")
    }
}
