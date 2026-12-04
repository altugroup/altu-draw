// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import UIKit
import XCTest

/// The twins of the web's `signin` suite (web/e2e/signin.mjs): what the
/// sign-in page says, its layout in landscape and portrait, and the code
/// step's six boxes, paste, spam hint and resend wait (rebuild-spec §17.1).
/// Dark mode (signin-006) is the web's only: the app is light (Info.plist).
/// Against the local stack (`pnpm db:start`).
@MainActor
final class SignInTwinTests: AccountTestCase {
    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    private func signedOut(_ extra: [String: String] = [:]) {
        environment = extra
        launchApp(session: nil)
        XCTAssertTrue(element("sign-in-page").waitForExistence(timeout: 10), "the sign-in page")
    }

    private var look: String { element("sign-in-look").value as? String ?? "" }
    private var boxes: String { element("sign-code-boxes").value as? String ?? "" }

    private func typeInto(_ identifier: String, _ text: String) {
        let field = element(identifier)
        XCTAssertTrue(field.waitForExistence(timeout: 8), "no \(identifier)")
        if (field.value(forKey: "hasKeyboardFocus") as? Bool) != true { field.tap() }
        field.typeText(text)
    }

    /// Taps a button once it can be pressed (the number pad may float over it).
    private func press(_ identifier: String) {
        let button = element(identifier)
        until("\(identifier) to be enabled") { button.exists && button.isEnabled }
        if !button.isHittable {
            let frame = button.frame
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
            settle(0.8)
            guard button.exists, button.isEnabled, button.isHittable else { return }
        }
        button.tap()
    }

    /// Long-presses a text field where it is once it has stopped moving, and
    /// says whether `item` of its edit menu came. After a test that typed
    /// hardware keys (ShellLookTwinTests' shortcut hints), the software
    /// keyboard is down until the first press, which brings it up and scrolls
    /// the page by 133 pt mid-press, so no edit menu comes. A press that
    /// missed is tried again where the field now is (at most three in all).
    private func pressForEditMenu(_ identifier: String, until item: XCUIElement) -> Bool {
        let field = element(identifier)
        for _ in 0 ..< 3 {
            var frame = field.frame
            var still = 0
            let end = Date().addingTimeInterval(6)
            while still < 3, Date() < end {
                settle(0.25)
                let now = field.frame
                still = now == frame ? still + 1 : 0
                frame = now
            }
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).press(forDuration: 1.2)
            if item.waitForExistence(timeout: 4) { return true }
        }
        return false
    }

    /// To the code step for a new address; returns the address.
    @discardableResult
    private func toCodeStep() -> String {
        let email = AccountTestCase.address("code")
        typeInto("sign-email", email + "\n")
        until("the code step") { self.element("sign-title").label == "Enter the code" }
        return email
    }

    private func mails(_ address: String) -> [String] {
        var query = URLComponents(url: LocalStack.mail.appendingPathComponent("api/v1/search"), resolvingAgainstBaseURL: false)!
        query.queryItems = [URLQueryItem(name: "query", value: "to:\(address)")]
        let found = (LocalStack.get(query.url!) as? [String: Any])?["messages"] as? [[String: Any]] ?? []
        return found.compactMap { $0["ID"] as? String }
    }

    // ── What the page says, and where ───────────────────────────────────

    func test_signin_001_signin_002_signin_003_whatThePageSays() {
        signedOut(["UITEST_ALTU_HOSTED": "0"])
        XCTAssertEqual(element("sign-headline").label, "Your infinite notebook for lectures and problem sets", "signin-001")
        let benefits = element("sign-in-benefits").label
        for benefit in ["Write by hand on lecture slides and PDFs", "Keeps working offline", "The same boards on your iPad and in the browser"] {
            XCTAssertTrue(benefits.contains(benefit), "signin-001: \(benefits)")
        }
        let trust = element("sign-in-trust")
        XCTAssertTrue(trust.staticTexts["Free to start"].exists, "signin-002")
        XCTAssertTrue(trust.staticTexts["Altu Draw is open source."].exists, "signin-002")
        XCTAssertTrue(element("sign-source").exists, "signin-002: the Source code link")
        // A self-hosted build (no altu.se terms) states neither where it is made nor where it keeps data.
        XCTAssertFalse(trust.staticTexts["Made at Chalmers in Gothenburg"].exists)
        XCTAssertEqual(element("sign-text").label, "New here? Signing in creates your free account.", "signin-003")
    }

    func test_signin_004_signin_005_splitInLandscapeStackedInPortrait() {
        XCUIDevice.shared.orientation = .landscapeLeft
        signedOut()
        until("signin-004: the split") { self.look.hasSuffix("split") }
        let pitch = element("sign-in-pitch").frame, title = element("sign-title").frame
        XCTAssertLessThanOrEqual(pitch.maxX, title.minX + 1, "signin-004: \(pitch) \(title)")
        XCTAssertLessThan(title.minY, pitch.maxY, "signin-004")

        XCUIDevice.shared.orientation = .portrait
        until("signin-005: stacked") { self.look.hasSuffix("stacked") }
        settle(1.5)
        let above = element("sign-in-pitch").frame, below = element("sign-title").frame
        XCTAssertLessThanOrEqual(above.maxY, below.minY + 1, "signin-005: \(above) \(below)")
    }

    // ── The code step ───────────────────────────────────────────────────

    func test_signin_007_to_signin_014_theCodeBoxes() {
        signedOut()
        toCodeStep()
        let firstWait = element("sign-resend").label
        XCTAssertEqual(boxes, "0 ", "signin-007")
        typeInto("sign-code", "12")
        until("signin-008: two boxes filled") { self.boxes == "2 12" }
        typeInto("sign-code", XCUIKeyboardKey.delete.rawValue)
        until("signin-009: Backspace takes one back") { self.boxes == "1 1" }
        element("sign-code").typeText("x")
        settle(0.5)
        XCTAssertEqual(boxes, "1 1", "signin-010: a letter is not taken")

        // signin-011: paste a sentence with the code over the half-typed "1".
        UIPasteboard.general.string = "Your code: 482 913."
        let paste = app.menuItems["Paste"]
        XCTAssertTrue(pressForEditMenu("sign-code", until: paste), "signin-011: no Paste in the edit menu")
        paste.tap()
        until("signin-011: the pasted code") { self.boxes == "6 482913" }
        XCTAssertTrue(element("sign-submit").isEnabled, "signin-012")

        XCTAssertEqual(element("sign-spam-hint").label, "Can't find it? Check your spam folder.", "signin-013")
        let resend = element("sign-resend")
        XCTAssertFalse(resend.isEnabled, "signin-014")
        XCTAssertNotNil(firstWait.range(of: #"^Send a new code in (5[89]|60) s$"#, options: .regularExpression), "signin-014: \(firstWait)")
        XCTAssertNotNil(resend.label.range(of: #"^Send a new code in \d+ s$"#, options: .regularExpression), "signin-014: still waiting, \(resend.label)")
    }

    /// The wait is 60 s; this launch makes it 6 s (UITEST_RESEND_SECONDS) to see the rest.
    func test_signin_015_to_signin_019_aNewCode() {
        signedOut(["UITEST_RESEND_SECONDS": "6"])
        let email = toCodeStep()
        let resend = element("sign-resend")
        until("the first email") { self.mails(email).count == 1 }
        let first = resend.label
        settle(2.2)
        XCTAssertNotEqual(resend.label, first, "signin-015: the count goes down")
        XCTAssertNotNil(resend.label.range(of: #"^Send a new code in [1-5] s$"#, options: .regularExpression), "signin-015: \(resend.label)")
        until("signin-016: the wait is over", timeout: 10) { resend.isEnabled && resend.label == "Send a new code" }
        typeInto("sign-code", "12")
        press("sign-resend")
        until("signin-017: a second email") { self.mails(email).count == 2 }
        XCTAssertTrue(element("sign-resent").waitForExistence(timeout: 5), "signin-017")
        until("signin-018: the boxes cleared and the wait again") { self.boxes == "0 " && !resend.isEnabled && resend.label.hasPrefix("Send a new code in") }

        guard let mail = LocalStack.email(to: email), let code = LocalStack.code(in: mail.text) else { return XCTFail("signin-019: no code") }
        typeInto("sign-code", code)
        press("sign-submit")
        XCTAssertTrue(element("library-empty").waitForExistence(timeout: 15), "signin-019")
    }

    func test_signin_020_inSwedish() {
        environment = [:]
        launchApp(session: nil, arguments: ["-altu-draw.lang", "sv"])
        XCTAssertTrue(element("sign-in-page").waitForExistence(timeout: 10))
        XCTAssertEqual(element("sign-headline").label, "Din oändliga anteckningsbok för föreläsningar och övningsuppgifter", "signin-020")
        XCTAssertEqual(element("sign-title").label, "Logga in", "signin-020")
        XCTAssertTrue(element("sign-in-trust").staticTexts["Gratis att börja"].exists, "signin-020")
        XCTAssertEqual(element("sign-submit").label, "Mejla mig en kod", "signin-020")
    }

    // ── Pictures for the issue (not a check): SIGNIN_SHOTS=<folder> ──────

    func test_signinPictures() throws {
        guard let folder = ProcessInfo.processInfo.environment["SIGNIN_SHOTS"], !folder.isEmpty else { throw XCTSkip("SIGNIN_SHOTS not set") }
        let hosted = ["UITEST_AUTH_PROVIDERS": "apple,google", "UITEST_ALTU_HOSTED": "1"]
        func shoot(_ name: String) throws {
            settle(2)
            try XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
        for (orientation, name) in [(UIDeviceOrientation.landscapeLeft, "landscape"), (.portrait, "portrait")] {
            XCUIDevice.shared.orientation = orientation
            signedOut(hosted)
            try shoot("ipad-\(name)")
            toCodeStep()
            typeInto("sign-code", "123")
            try shoot("ipad-\(name)-code")
            app.terminate()
        }
    }
}
