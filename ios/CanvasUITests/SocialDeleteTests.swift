// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasStore
import CommonCrypto
import CryptoKit
import XCTest

/// Account deletion of an account that uses Sign in with Apple: it confirms
/// with Apple, and the deletion carries Apple's authorization code for the
/// web server to revoke with. Runs with the plan tests (`node ios/e2e-plan.mjs
/// CanvasUITests/SocialDeleteTests`): it needs the web server on :3011.
///
/// Simulated: Apple's sheet (its identity token and code are given) and the
/// id-token grant's answer (a fresh session of the same account, made by
/// emailed code). Real: the deletion route of the local web server, which has
/// no Sign in with Apple key, so it skips the revocation with a warning and
/// deletes the account.
@MainActor
final class SocialDeleteTests: PlanTestCase {
    func test_social_033_social_039_social_043_deletingAnAppleAccountConfirmsWithApple() throws {
        let ann = newUser("apple-delete")
        let fresh = try XCTUnwrap(now(60) { try await AccountTestCase.session(ann.email) })
        environment["UITEST_AUTH_PROVIDERS"] = "apple,google"
        environment["UITEST_IDENTITIES"] = #"[{"provider":"email","email":"\#(ann.email)"},{"provider":"apple","email":"\#(ann.email)"}]"#
        environment["UITEST_SOCIAL"] = #"{"apple":{"idToken":"test-apple-id-token","code":"c.native-test"}}"#
        environment["UITEST_ID_TOKEN_GRANT"] = SocialSignInTests.grant(fresh)
        launchApp(session: ann.session)
        account("settings delete")
        XCTAssertEqual(
            label("delete-apple-step"),
            "To confirm it's you, sign in with Apple once more. We then also ask Apple to end Sign in with Apple for Altu Draw on your Apple Account.",
            "social-033"
        )
        XCTAssertFalse(exists("delete-send-code"), "social-033: no emailed code")
        XCTAssertFalse(exists("delete-apple-manual"), "social-033")
        press("delete-apple")
        XCTAssertEqual(label("delete-apple-ready"), "Confirmed with Apple. Press Delete my account to finish.", "social-033")
        XCTAssertFalse(exists("delete-code"), "social-033")
        press("delete-confirm")
        XCTAssertTrue(element("sign-in-page").waitForExistence(timeout: 30), "social-043: deleted (the server has no Sign in with Apple key, so it skips the revocation)")
        let sent = (state["social"] as? Row)?["deleteBody"] as? Row ?? [:]
        XCTAssertEqual(sent["apple"] as? [String: String], ["client": "native", "code": "c.native-test"], "social-039: \(sent)")
        XCTAssertEqual(sent["confirm"] as? Bool, true, "social-039")
        XCTAssertNil(sent["skip_apple_revoke"], "social-039")
        XCTAssertEqual(Service.call("/auth/v1/admin/users/\(ann.id)").status, 404, "social-043: the account is gone")
    }

    /// Apple out of reach (the server's answer for that is given in its place
    /// twice, `UITEST_APPLE_UNREACHABLE`); the third request goes to the real
    /// :3011 server.
    func test_social_038_social_040_social_041_social_042_appleOutOfReachThenDeleteAnyway() throws {
        let ann = newUser("apple-unreachable")
        let fresh = try XCTUnwrap(now(60) { try await AccountTestCase.session(ann.email) })
        environment["UITEST_AUTH_PROVIDERS"] = "apple,google"
        environment["UITEST_IDENTITIES"] = #"[{"provider":"apple","email":"\#(ann.email)"}]"#
        environment["UITEST_SOCIAL"] = #"{"apple":{"idToken":"test-apple-id-token","code":"c.native-down"}}"#
        environment["UITEST_ID_TOKEN_GRANT"] = SocialSignInTests.grant(fresh)
        environment["UITEST_APPLE_UNREACHABLE"] = "2"
        launchApp(session: ann.session)
        account("settings delete")
        press("delete-apple")
        XCTAssertTrue(element("delete-apple-ready").waitForExistence(timeout: 10))
        press("delete-confirm")
        XCTAssertEqual(label("delete-apple-retry"), "Apple couldn't be reached, so nothing was deleted. Press Delete my account to try again.", "social-038")
        XCTAssertFalse(exists("delete-anyway"), "social-038: not yet")
        XCTAssertEqual(Service.call("/auth/v1/admin/users/\(ann.id)").status, 200, "social-038: nothing deleted")
        press("delete-confirm")
        XCTAssertEqual(
            label("delete-apple-unreachable"),
            "Apple still can't be reached, so we can't end Sign in with Apple for Altu Draw right now. You can delete your account anyway: afterwards, remove Altu Draw under Sign in with Apple in your Apple Account settings.",
            "social-040"
        )
        XCTAssertTrue(exists("delete-anyway"), "social-040")
        press("delete-anyway")
        XCTAssertTrue(element("sign-in-page").waitForExistence(timeout: 30), "social-042: deleted")
        let sent = (state["social"] as? Row)?["deleteBodies"] as? [Row] ?? []
        XCTAssertEqual(sent.count, 3, "social-041: \(sent)")
        XCTAssertNil(sent.first?["skip_apple_revoke"], "social-041: the first two do not skip")
        XCTAssertEqual(sent.last?["skip_apple_revoke"] as? Bool, true, "social-041: Delete anyway asks to skip the revoke")
        XCTAssertEqual(Service.call("/auth/v1/admin/users/\(ann.id)").status, 404, "social-042: the account is gone")
    }

    func test_social_035_anotherAccountAtAppleIsRefused() throws {
        let ann = newUser("apple-mine")
        let other = newUser("apple-other")
        environment["UITEST_AUTH_PROVIDERS"] = "apple,google"
        environment["UITEST_IDENTITIES"] = #"[{"provider":"apple","email":"\#(ann.email)"}]"#
        environment["UITEST_SOCIAL"] = #"{"apple":{"idToken":"test-apple-id-token","code":"c.other"}}"#
        // Apple vouches for someone else: the grant answers with the other account's session.
        environment["UITEST_ID_TOKEN_GRANT"] = SocialSignInTests.grant(other.session)
        launchApp(session: ann.session)
        account("settings delete")
        press("delete-apple")
        XCTAssertEqual(label("delete-error"), "That was a different account from the one signed in here. Nothing was changed.", "social-035")
        XCTAssertFalse(exists("delete-apple-ready"), "social-035")
        XCTAssertFalse(exists("delete-confirm"), "social-035: nothing to press")
        XCTAssertEqual(state["user"] as? String, ann.id, "social-035: still signed in as before")
        XCTAssertTrue(((state["social"] as? Row)?["deleteBody"] as? Row ?? ["?": 1]).isEmpty, "social-035: no deletion was asked for")
        XCTAssertEqual(Service.call("/auth/v1/admin/users/\(ann.id)").status, 200, "social-035: nothing deleted")
    }

    func test_appleNotOfferedKeepsTheEmailedCode() {
        let bob = newUser("apple-manual")
        environment["UITEST_IDENTITIES"] = #"[{"provider":"apple","email":"\#(bob.email)"}]"#
        launchApp(session: bob.session)
        account("settings delete")
        XCTAssertEqual(
            label("delete-apple-manual"),
            "This account uses Sign in with Apple. After deleting it, you can remove Altu Draw under Sign in with Apple in your Apple Account settings.",
            "Apple not offered"
        )
        XCTAssertTrue(exists("delete-send-code"), "Apple not offered")
        XCTAssertFalse(exists("delete-apple"), "Apple not offered")
    }
}
