// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import XCTest

/// Shared boards on the iPad (spec/collaboration.md §1.6, §1.9): the Shared
/// with me page, opening a shared board after the profile prompt, and the
/// owner's share dialog. Two accounts against the local stack: one in the
/// app, the other a `Device` in the test runner. Skipped when the stack has
/// sharing off (`app_config.sharing_enabled`).
@MainActor
final class SharingTests: AccountTestCase {
    private func sharingOn(_ device: Device) async -> Bool {
        let rows = await device.rows("/rest/v1/app_config?select=sharing_enabled")
        return rows.first?["sharing_enabled"] as? Bool == true
    }

    private func type(_ identifier: String, _ text: String) {
        let field = element(identifier)
        XCTAssertTrue(field.waitForExistence(timeout: 8), "no \(identifier)")
        if (field.value(forKey: "hasKeyboardFocus") as? Bool) != true { field.tap() }
        field.typeText(text)
    }

    /// Anna (in the runner) shares a board with Bo (the app); Bo finds it on
    /// Shared with me, says who he is, and opens it.
    func testSharedWithMeAndOpeningASharedBoard() throws {
        let annaEmail = AccountTestCase.address("anna")
        let boEmail = AccountTestCase.address("bo")
        let anna: Device = now(60) { try await AccountTestCase.device(annaEmail) }
        let on: Bool? = now(10) { await self.sharingOn(anna) }
        guard on == true else { throw XCTSkip("sharing is off on the local stack") }
        let bo: StoredSession = now(60) { try await AccountTestCase.session(boEmail) }
        let board: String = now(30) {
            try await anna.account.remote.saveProfile(Profile(displayName: "Anna Lind", colour: 2))
            let id = anna.account.library.create(.canvas, "Algebra", nil)
            await anna.sent()
            _ = try await anna.account.remote.inviteToNode(id, boEmail, .editor)
            return id
        }

        launchApp(session: bo)
        account("shares")
        until("sharing on in the app") { (self.state["sharing"] as? Row)?["on"] as? Bool == true }
        let link = element("open-shared")
        XCTAssertTrue(link.waitForExistence(timeout: 10), "no Shared with me link")
        until("the new share counted") { self.exists("shared-new-count") }
        link.tap()
        XCTAssertTrue(element("shared-page").waitForExistence(timeout: 10))
        let card = element("shared-board-card")
        XCTAssertTrue(card.waitForExistence(timeout: 15), "the shared board is not listed")
        XCTAssertEqual(card.label, "Algebra")
        XCTAssertEqual(element("role-badge").label, "Can edit")
        XCTAssertTrue(element("shared-mark").exists, "a new share is marked")

        // Opening asks for a display name first (§1.4 step 2).
        card.tap()
        XCTAssertTrue(element("profile-dialog").waitForExistence(timeout: 8))
        type("profile-name", "Bo Ek")
        element("profile-continue").tap()
        until("the shared board open") { self.state["route"] as? String == "board" && self.state["routeId"] as? String == board }
        XCTAssertTrue(canvas.waitForExistence(timeout: 15))
        XCTAssertTrue(element("share-button").waitForExistence(timeout: 8), "no Share button on the board")
        until("the profile saved") { (self.state["sharing"] as? Row)?["profile"] as? String == "Bo Ek" }

        // Back to the page: the card is no longer new.
        element("toolbar-all-canvases").tap()
        until("back on Shared with me") { self.state["route"] as? String == "shared" }
        account("shares")
        until("the share opened") {
            ((self.state["sharing"] as? Row)?["entries"] as? [Row])?.first?["new"] as? Bool == false
        }
    }

    /// The owner opens the share dialog from the card's menu and invites someone.
    func testTheOwnersShareDialog() throws {
        let annaEmail = AccountTestCase.address("owner")
        let device: Device = now(60) { try await AccountTestCase.device(annaEmail) }
        let on: Bool? = now(10) { await self.sharingOn(device) }
        guard on == true else { throw XCTSkip("sharing is off on the local stack") }
        let session: StoredSession = now(60) { try await AccountTestCase.session(annaEmail) }
        now(30) {
            try await device.account.remote.saveProfile(Profile(displayName: "Anna", colour: 0))
            _ = device.account.library.create(.canvas, "Geometry", nil)
            await device.sent()
        }

        launchApp(session: session)
        account("sync")
        until("sharing on in the app") { (self.state["sharing"] as? Row)?["on"] as? Bool == true }
        let menu = app.descendants(matching: .any).matching(identifier: "card-menu").matching(NSPredicate(format: "value == %@", "Geometry")).firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 15))
        menu.tap()
        element("share-item").tap()
        XCTAssertTrue(element("share-dialog").waitForExistence(timeout: 8))
        XCTAssertEqual(element("dialog-title").label, "Share “Geometry”")
        XCTAssertTrue(element("share-owner").waitForExistence(timeout: 8))
        let invitee = AccountTestCase.address("invitee")
        type("share-email", invitee)
        element("share-invite").tap()
        until("the invite listed") { self.app.descendants(matching: .any).matching(identifier: "share-person").count == 1 }
        XCTAssertEqual(element("share-person").value as? String, "invited")
        XCTAssertTrue(element("share-count").label.hasPrefix("1 of"))
        element("share-close").tap()
        until("the dialog closed") { !self.exists("share-dialog") }
        // The card now carries the people mark.
        account("shares")
        until("the shared badge") { self.exists("shared-badge") }
    }
}
