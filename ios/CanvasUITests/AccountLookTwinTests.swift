// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import XCTest

/// Twins of the checks of web/e2e/stage3.mjs that need an account: the
/// "All boards" button, the account button's dot and the account panel
/// (spec §14.2, §14.6). Against the local stack (`pnpm db:start`).
@MainActor
final class AccountLookTwinTests: AccountTestCase {
    private static var appSession: StoredSession?
    private static var other: Device?

    private var look: [String: Row] {
        let text = element("look-dump").value as? String ?? "{}"
        return (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Row] ?? [:]
    }

    private func assertColour(_ actual: [Int], _ expected: [Int], _ what: String, tolerance: Int = 3, line: UInt = #line) {
        let near = actual.count == 3 && zip(actual, expected).allSatisfy { abs($0 - $1) <= tolerance }
        XCTAssertTrue(near, "\(what): \(actual) is not \(expected)", line: line)
    }

    private func near(_ actual: Any?, _ expected: Double, _ what: String, line: UInt = #line) {
        XCTAssertEqual((actual as? NSNumber)?.doubleValue ?? .nan, expected, accuracy: 0.01, what, line: line)
    }

    func test_stage3_018_stage3_086_stage3_087_stage3_088_stage3_089_stage3_090_stage3_102_stage3_121_theAccountButtonAndPanel() {
        if Self.appSession == nil {
            let email = AccountTestCase.address("look")
            Self.other = now(60) { try await AccountTestCase.device(email) }
            Self.appSession = now(60) { try await AccountTestCase.session(email) }
        }
        guard let session = Self.appSession, let b = Self.other else { return XCTFail("could not sign in on the local stack") }
        continueAfterFailure = true
        let id: String = now {
            let id = b.account.library.create(.canvas, "Look", nil)
            await b.sent()
            return id
        }
        launchApp(session: session, scripts: ["narrow": "window 420 700", "wide": "window 0 0"])
        openBoard(id)
        appSent()

        // stage3-086: the dot, 7 px, green once everything is saved. Its
        // top-right corner is 2 px above and 3 px right of the 18 px icon's.
        let button = element("toolbar-account")
        XCTAssertTrue(button.isEnabled, "the account button is live on a board of an account")
        XCTAssertEqual(button.value as? String, "saved", "stage3-086")
        near(look["toolbar-account"]?["dotSize"], 7, "stage3-086: 7 px")
        XCTAssertEqual(str(look["toolbar-account"], "dot"), "#3ecf8e", "stage3-086: green")
        var picture = Shot(XCUIScreen.main.screenshot().image) ?? .empty
        assertColour(picture.pixel(button.frame.midX + 8.5, button.frame.midY - 7.5), [62, 207, 142], "stage3-086: the dot on screen")

        // stage3-087 to 090: the panel.
        button.tap()
        let panel = element("account-panel")
        XCTAssertTrue(panel.waitForExistence(timeout: 3))
        settle(0.4)
        var notes = look
        picture = Shot(XCUIScreen.main.screenshot().image) ?? .empty
        let heading = element("account-heading")
        XCTAssertEqual(panel.label, "Account")
        XCTAssertEqual(panel.frame.width, 300, accuracy: 0.5, "stage3-087: min(300, width − 32)")
        XCTAssertEqual(heading.frame.minX - panel.frame.minX, 15, accuracy: 0.5, "stage3-087: 14 px padding inside the 1 px border")
        near(notes["account-panel"]?["padding"], 14, "stage3-087")
        near(notes["account-panel"]?["gap"], 10, "stage3-087")
        XCTAssertEqual(panel.frame.minY - button.frame.maxY, 6, accuracy: 0.5, "§14.8: 6 px under its trigger")

        XCTAssertEqual(heading.label, "Signed in as")
        XCTAssertEqual(str(notes["account-panel"], "heading"), "#eceef7", "stage3-088")
        near(notes["account-panel"]?["headingFont"], 13.6, "stage3-088: 0.85 rem")
        near(notes["account-panel"]?["headingWeight"], 700, "stage3-088")
        assertColour(picture.lightest(in: heading.frame), [236, 238, 247], "stage3-088: #eceef7 on screen", tolerance: 6)

        let out = element("sign-out")
        XCTAssertEqual(out.label, "Sign out…")
        XCTAssertEqual(out.frame.height, 38, accuracy: 0.5, "stage3-089: 38 px")
        XCTAssertEqual(out.frame.width, 300 - 2 * 15, accuracy: 0.5, "the button fills the panel")
        near(notes["sign-out"]?["paddingX"], 14, "stage3-089")
        near(notes["sign-out"]?["radius"], 8, "stage3-089")
        near(notes["sign-out"]?["font"], 13.6, "stage3-089")
        near(notes["sign-out"]?["weight"], 700, "stage3-089")
        XCTAssertEqual(str(notes["sign-out"], "fill"), "#151a30", "stage3-089")
        assertColour(picture.pixel(out.frame.minX + 6, out.frame.midY), [21, 26, 48], "stage3-089: #151a30 on screen")

        let status = element("save-state")
        XCTAssertEqual(status.label, "All changes saved to your account.", "stage3-090")
        XCTAssertEqual(status.value as? String, "saved", "stage3-090")

        // stage3-121: the source code, opened outside the app (the web's new tab).
        let source = element("account-source")
        XCTAssertEqual(source.label, "Source code", "stage3-121")
        let address = source.value as? String ?? ""
        XCTAssertNotNil(address.range(of: #"^https?://[^/]+/.+"#, options: .regularExpression), "stage3-121: \(address)")
        button.tap()
        waitFor("the panel closes") { self.field("menu") == "none" }

        // stage3-102: the panel stays inside a 420 px window.
        run("narrow")
        waitFor("a 420 px window") { self.num(self.look["app"], "windowWidth") == 420 }
        settle(0.5)
        element("board-toolbar").swipeLeft()
        settle(0.8)
        XCTAssertTrue(button.isHittable, "stage3-102: the account button is in view")
        button.tap()
        XCTAssertTrue(panel.waitForExistence(timeout: 3), "stage3-102")
        settle(0.4)
        notes = look
        XCTAssertGreaterThanOrEqual(panel.frame.minX, 7.5, "stage3-102: \(panel.frame)")
        XCTAssertLessThanOrEqual(panel.frame.maxX, 420 - 7.5, "stage3-102: \(panel.frame)")
        XCTAssertEqual(panel.frame.width, 300, accuracy: 0.5, "stage3-102: min(300, 420 − 32)")
        XCTAssertEqual(panel.frame.minY - button.frame.maxY, 6, accuracy: 0.5, "stage3-102: under its trigger")
        button.tap()
        waitFor("the panel closes") { self.field("menu") == "none" }
        run("wide")
        waitFor("the whole screen again") { self.num(self.look["app"], "windowWidth") > 420 }
        settle(0.5)

        // stage3-018: "All boards" leads to the library (the web's link).
        let all = element("toolbar-all-canvases")
        XCTAssertEqual(all.label, "All boards", "stage3-018")
        XCTAssertTrue(all.isEnabled, "stage3-018")
        all.tap()
        until("stage3-018: the library") { self.exists("library-page") }
        XCTAssertEqual(state["route"] as? String, "library", "stage3-018")
    }
}
