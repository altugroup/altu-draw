// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import XCTest

/// Presence on the iPad (spec/collaboration.md §2.1, §6.1, §1.6): the people
/// on a shared board in its header and their menu, leaving a shared board
/// from its account panel, and "Name others see" in Settings. Two accounts
/// against the local stack: one in the app, the other a `Device` in the test
/// runner with its own live channel. Skipped when the stack has sharing off.
@MainActor
final class PresenceTests: AccountTestCase {
    private func sharingOn(_ device: Device) async -> Bool {
        let rows = await device.rows("/rest/v1/app_config?select=sharing_enabled")
        return rows.first?["sharing_enabled"] as? Bool == true
    }

    /// Anna (in the runner) is on the board Bo (the app) opens: her avatar
    /// is in the header with the people menu; then Bo leaves the board.
    func testOthersOnTheBoardAndLeavingIt() throws {
        let anna: Device = now(60) { try await AccountTestCase.device(AccountTestCase.address("anna")) }
        let on: Bool? = now(10) { await self.sharingOn(anna) }
        guard on == true else { throw XCTSkip("sharing is off on the local stack") }
        let boEmail = AccountTestCase.address("bo")
        let bo: Device = now(60) { try await AccountTestCase.device(boEmail) }
        let board: String = now(60) {
            try await anna.account.remote.saveProfile(Profile(displayName: "Anna Lind", colour: 2))
            try await bo.account.remote.saveProfile(Profile(displayName: "Bo Ek", colour: 1))
            let id = anna.account.library.create(.canvas, "Algebra", nil)
            await anna.sent()
            _ = try await anna.account.remote.inviteToNode(id, boEmail, .editor)
            // As coming to the front: the device learns the board is shared now.
            await anna.sync()
            try await anna.open(id)
            anna.account.live.open(id)
            return id
        }

        launchApp(session: bo.session)
        account("shares")
        until("sharing on in the app") { (self.state["sharing"] as? Row)?["on"] as? Bool == true }
        element("open-shared").tap()
        let card = element("shared-board-card")
        XCTAssertTrue(card.waitForExistence(timeout: 15), "the shared board is not listed")
        card.tap()
        until("the shared board open") { self.state["route"] as? String == "board" && self.state["routeId"] as? String == board }
        XCTAssertTrue(canvas.waitForExistence(timeout: 15))

        // Anna in the header, and the people menu.
        let annaJoined: Bool? = now(20) {
            for _ in 0..<100 where !anna.account.live.joined(board) { try await Task.sleep(nanoseconds: 100_000_000) }
            return anna.account.live.joined(board)
        }
        XCTAssertEqual(annaJoined, true, "Anna's device did not join the channel")
        until("the app sees Anna on the channel", timeout: 20) { (self.state["sharing"] as? Row)?["peers"] as? Int == 1 }
        let avatars = element("presence-avatars")
        XCTAssertTrue(avatars.waitForExistence(timeout: 20), "no avatars in the header")
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "presence-avatar").count, 1)
        avatars.tap()
        XCTAssertTrue(element("presence-person").waitForExistence(timeout: 5))
        XCTAssertTrue(element("presence-people-with-access").exists)
        element("presence-overview").tap()
        XCTAssertTrue(element("presence-overview-map").waitForExistence(timeout: 5))
        element("presence-overview-close").tap()
        until("the overview closed") { !self.exists("presence-overview-map") }

        // Anna leaves: her avatar goes.
        now(10) { anna.account.live.close(board) }
        until("Anna gone from the header", timeout: 20) { !self.exists("presence-avatars") }

        // Leave board (§1.6), from the board's account panel.
        element("toolbar-account").tap()
        XCTAssertTrue(element("leave-board").waitForExistence(timeout: 5), "no Leave board")
        element("leave-board").tap()
        XCTAssertTrue(element("leave-board-ask").waitForExistence(timeout: 3))
        element("leave-board-confirm").tap()
        until("back on Shared with me", timeout: 20) { self.state["route"] as? String == "shared" }
        until("the board gone from Shared with me", timeout: 20) { !self.exists("shared-board-card") }
        now(5) { anna.close() }
    }

    /// A stroke Anna (in the runner) is drawing shows on Bo's board as a
    /// ghost before it is stored (§4.3 `live`, §6.3); when it commits the
    /// stroke takes its place: one stroke, no ghost.
    func testAStrokeInProgressShowsAsAGhost() throws {
        let anna: Device = now(60) { try await AccountTestCase.device(AccountTestCase.address("anna")) }
        let on: Bool? = now(10) { await self.sharingOn(anna) }
        guard on == true else { throw XCTSkip("sharing is off on the local stack") }
        let boEmail = AccountTestCase.address("bo")
        let bo: Device = now(60) { try await AccountTestCase.device(boEmail) }
        let board: String = now(60) {
            try await anna.account.remote.saveProfile(Profile(displayName: "Anna Lind", colour: 2))
            try await bo.account.remote.saveProfile(Profile(displayName: "Bo Ek", colour: 1))
            let id = anna.account.library.create(.canvas, "Ghosts", nil)
            await anna.sent()
            _ = try await anna.account.remote.inviteToNode(id, boEmail, .editor)
            await anna.sync()
            try await anna.open(id)
            anna.account.live.open(id)
            return id
        }

        launchApp(session: bo.session)
        account("shares")
        until("sharing on in the app") { (self.state["sharing"] as? Row)?["on"] as? Bool == true }
        element("open-shared").tap()
        let card = element("shared-board-card")
        XCTAssertTrue(card.waitForExistence(timeout: 15), "the shared board is not listed")
        card.tap()
        until("the shared board open") { self.state["route"] as? String == "board" && self.state["routeId"] as? String == board }
        XCTAssertTrue(canvas.waitForExistence(timeout: 15))
        until("the app sees Anna on the channel", timeout: 20) { (self.state["sharing"] as? Row)?["peers"] as? Int == 1 }
        let annaSeesBo: Bool? = now(20) {
            for _ in 0..<100 where anna.account.live.others(board).isEmpty { try await Task.sleep(nanoseconds: 100_000_000) }
            return !anna.account.live.others(board).isEmpty
        }
        XCTAssertEqual(annaSeesBo, true, "Anna's device does not see Bo")

        // Anna draws: batches stream while the stroke is open.
        let id = randomId()
        func stroke(_ n: Int) -> Stroke {
            Stroke(color: "#ff6600", geometry: .freehand(points: (0..<n).map { Point(x: 100 + Double($0) * 12, y: 100 + Double($0) * 6) }), id: id, width: 4, precision: 3)
        }
        now(10) {
            anna.account.live.strokeChanged(board, stroke(4))
            anna.account.live.fireLiveNow()
            anna.account.live.strokeChanged(board, stroke(9))
            anna.account.live.fireLiveNow()
        }
        let ghostIds = { (self.dump["ghosts"] as? [Row] ?? []).compactMap { $0["id"] as? String } }
        until("Anna's ghost on Bo's board", timeout: 20) { ghostIds() == [id] }
        XCTAssertFalse(strokes.contains { $0["id"] as? String == id }, "a ghost is not stored")

        // She lifts the pen: the stroke replaces the ghost.
        now(30) {
            await anna.change { $0.strokes.append(stroke(9)) }
            anna.account.live.strokeEnded(board, committed: true)
        }
        until("the stroke on Bo's board", timeout: 30) { self.strokes.filter { $0["id"] as? String == id }.count == 1 }
        until("the ghost gone", timeout: 10) { ghostIds().isEmpty }
        now(5) {
            anna.account.live.close(board)
            anna.close()
        }
    }

    /// Settings → Account shows "Name others see" while sharing is on, and Change edits it.
    func testNameOthersSeeInSettings() throws {
        let email = AccountTestCase.address("name")
        let device: Device = now(60) { try await AccountTestCase.device(email) }
        let on: Bool? = now(10) { await self.sharingOn(device) }
        guard on == true else { throw XCTSkip("sharing is off on the local stack") }
        now(30) { try await device.account.remote.saveProfile(Profile(displayName: "Anna", colour: 0)) }

        launchApp(session: device.session)
        account("shares")
        until("sharing on in the app") { (self.state["sharing"] as? Row)?["on"] as? Bool == true }
        element("account-button").tap()
        XCTAssertTrue(element("open-settings").waitForExistence(timeout: 5))
        element("open-settings").tap()
        XCTAssertTrue(element("settings").waitForExistence(timeout: 8))
        let name = element("settings-profile-name")
        XCTAssertTrue(name.waitForExistence(timeout: 10), "no Name others see")
        until("the profile read") { name.label == "Anna" }
        element("settings-profile-change").tap()
        XCTAssertTrue(element("profile-dialog").waitForExistence(timeout: 5))
        let field = element("profile-name")
        field.tap()
        field.typeText(" Lind")
        element("profile-continue").tap()
        until("the dialog closed") { !self.exists("profile-dialog") }
        until("the new name shown") { name.label == "Anna Lind" }
        until("the profile saved") { (self.state["sharing"] as? Row)?["profile"] as? String == "Anna Lind" }
    }
}
