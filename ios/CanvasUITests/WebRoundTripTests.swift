// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import XCTest

/// The iPad half of `node ios/e2e-web.mjs`: the account, a board and its
/// stroke come from the web app (named in the environment); the iPad opens
/// the board, draws on it, and makes a board of its own for the web to open.
/// Skipped unless the script runs it.
@MainActor
final class WebRoundTripTests: AccountTestCase {
    func test_web_aBoardFromTheWebOpensAndGoesBack() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let email = environment["WEB_EMAIL"], let board = environment["WEB_BOARD"], let stroke = environment["WEB_STROKE"], !email.isEmpty
        else { throw XCTSkip("run by node ios/e2e-web.mjs") }
        let session = now(60) { try await AccountTestCase.session(email) }!
        launchApp(session: session)
        until("the web's board in the library") { self.appItems.contains { self.str($0, "id") == board } }
        // By its card, as a person would.
        let card = app.descendants(matching: .any).matching(identifier: "board-card").firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        until("the card shows the web's stroke") { card.value as? String == "1 strokes" }
        card.tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 15))
        waitFor("the web's stroke") { self.int("strokes") == 1 }
        XCTAssertEqual(strokeIds, [stroke], "the stroke drawn on the web")

        drag((500, 500), (640, 560))
        waitFor("a stroke of the iPad's") { self.int("strokes") == 2 }
        appSent()
        element("toolbar-all-canvases").tap()
        until("the library") { self.exists("library-page") }

        // The web's board gets a name, so the new one is the only "Untitled board".
        rename("Untitled board", to: "From the web")
        element("new-board").tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 15))
        let made = state["routeId"] as? String ?? ""
        drag((300, 300), (500, 420))
        drag((300, 420), (500, 300))
        waitFor("two strokes") { self.int("strokes") == 2 }
        element("toolbar-all-canvases").tap()
        until("the library") { self.exists("library-page") }
        rename("Untitled board", to: "From the iPad")
        appSent()
        print("ROUNDTRIP board \(made)")
        print("ROUNDTRIP strokes 2")
    }

    private func rename(_ name: String, to next: String) {
        let menu = app.descendants(matching: .any).matching(identifier: "card-menu").matching(NSPredicate(format: "value == %@", name)).firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 8), "no card named \(name)")
        menu.tap()
        element("menu-rename").tap()
        let field = element("rename-field")
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(next + "\n")
        until("the name \(next)") { self.appItems.contains { self.str($0, "name") == next } }
    }
}
