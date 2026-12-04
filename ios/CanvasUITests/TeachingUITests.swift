// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import XCTest

/// Twins of web/e2e/teaching.mjs (spec/collaboration.md §7): follow mode,
/// Bring everyone here, the Laser and its ping, reactions and comment pins
/// between Ann (the owner) and Vic (a viewer). Each test puts one of them in
/// the app and the other in the test runner as a `Device` with its own live
/// channel, against the local stack. Skipped when sharing is off there.
@MainActor
final class TeachingUITests: AccountTestCase {
    private func sharingOn(_ device: Device) async -> Bool {
        let rows = await device.rows("/rest/v1/app_config?select=sharing_enabled")
        return rows.first?["sharing_enabled"] as? Bool == true
    }

    /// Ann's board shared with Vic as a viewer; both profiles set.
    private func lecture(_ ann: Device, _ vicEmail: String, _ vic: Device) -> String {
        now(60) {
            try await ann.account.remote.saveProfile(Profile(displayName: "Ann Lind", colour: 2))
            try await vic.account.remote.saveProfile(Profile(displayName: "Vic Berg", colour: 1))
            let id = ann.account.library.create(.canvas, "Lecture", nil)
            await ann.sent()
            _ = try await ann.account.remote.inviteToNode(id, vicEmail, .viewer)
            await ann.sync()
            return id
        }
    }

    /// The runner's device on the board's channel (and, for a member, seen as having opened it).
    private func join(_ device: Device, _ board: String, member: Bool) {
        now(60) {
            await device.sync()
            if member { await device.account.shared.opened(board) }
            try await device.open(board)
            device.account.live.open(board)
            for _ in 0..<100 where !device.account.live.joined(board) { try await Task.sleep(nanoseconds: 100_000_000) }
        }
    }

    private func wait(_ what: String, _ timeout: TimeInterval = 15, _ condition: @escaping @MainActor () -> Bool) {
        let ok: Bool? = now(timeout + 5) {
            let end = Date().addingTimeInterval(timeout)
            while !condition(), Date() < end { try await Task.sleep(nanoseconds: 100_000_000) }
            return condition()
        }
        XCTAssertEqual(ok, true, "timed out waiting for \(what)")
    }

    /// The board point at the middle of the app's view.
    private func appCentre() -> (x: Double, y: Double) {
        let zoom = zoomPercent / 100
        let x = Double(field("x")) ?? .nan, y = Double(field("y")) ?? .nan
        let size = canvas.frame.size
        return ((Double(size.width) / 2 - x) / zoom, (Double(size.height) / 2 - y) / zoom)
    }

    private func centred(on view: BoardView) -> Bool {
        let c = appCentre()
        return abs(c.x - (view.x + view.w / 2)) <= 2 && abs(c.y - (view.y + view.h / 2)) <= 2
    }

    // ── Ann in the app ──────────────────────────────────────────────────

    func test_teaching_001_teaching_002_teaching_004_teaching_007_teaching_010_to_teaching_013_teaching_015_teaching_016_teaching_020_annLeads() throws {
        let annEmail = AccountTestCase.address("ann")
        let ann: Device = now(60) { try await AccountTestCase.device(annEmail) }
        let on: Bool? = now(10) { await self.sharingOn(ann) }
        guard on == true else { throw XCTSkip("sharing is off on the local stack") }
        let vicEmail = AccountTestCase.address("vic")
        let vic: Device = now(60) { try await AccountTestCase.device(vicEmail) }
        let board = lecture(ann, vicEmail, vic)
        let annId = ann.account.user.id
        now(5) { ann.close() }

        launchApp(session: ann.session)
        openBoard(board)
        join(vic, board, member: true)

        // 001, 002: both on the board's channel and the audience topic, the viewer too.
        until("the app sees Vic on the channel", timeout: 20) { (self.state["sharing"] as? Row)?["peers"] as? Int == 1 }
        XCTAssertTrue(vic.account.live.joined(board), "teaching-001")
        XCTAssertTrue(element("react-button").waitForExistence(timeout: 10), "teaching-002: the app on the audience topic")
        wait("teaching-002: the viewer on the audience topic") { vic.account.live.canReact(board) }

        // 004: Vic follows Ann: "1 following you".
        now(5) { vic.account.live.follow(board, userId: annId) }
        let leader = element("leader-chip")
        XCTAssertTrue(leader.waitForExistence(timeout: 10), "teaching-004")
        XCTAssertEqual(leader.label, "1 following you")
        now(5) { vic.account.live.stopFollowing(.stop) }
        until("the leader chip goes", timeout: 10) { !self.exists("leader-chip") }

        // 007: Bring everyone here: "Everyone is following you".
        element("presence-avatars").tap()
        XCTAssertTrue(element("presence-bring-everyone").waitForExistence(timeout: 5))
        element("presence-bring-everyone").tap()
        XCTAssertTrue(element("notice-text").waitForExistence(timeout: 5), "teaching-007")
        XCTAssertEqual(element("notice-text").label, "Everyone is following you")
        wait("Vic follows Ann after the summon") { vic.account.live.following?.hasPrefix(annId) == true }
        now(5) { vic.account.live.stopFollowing(.stop) }
        if exists("notice-dismiss") { element("notice-dismiss").tap() }

        // 010, 011: a laser trail reaches Vic, ends with "commit", and stores nothing.
        openMoreMenu()
        XCTAssertTrue(element("tile-laser").waitForExistence(timeout: 3), "no Laser tile")
        element("tile-laser").tap()
        let start = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.55)))
        wait("teaching-010: the trail ends at Vic with commit") { vic.account.live.laserTrailsEnded >= 1 }
        XCTAssertEqual(field("strokes"), "0", "teaching-011")
        XCTAssertTrue(vic.board.strokes.isEmpty, "teaching-011")

        // 012: a press held still pings, and the ping reaches Vic.
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).press(forDuration: 1.0)
        wait("teaching-012") { vic.pingsReceived(board) >= 1 }

        // Two fingers while the Laser is on: the board zooms (the second finger takes over).
        let zoom = zoomPercent
        canvas.pinch(withScale: 2, velocity: 2)
        waitFor("a pinch zooms while the Laser is on") { self.zoomPercent > zoom * 1.2 }
        XCTAssertEqual(field("strokes"), "0", "two fingers draw nothing")

        // 013, 015: Vic's 👍 on his avatar, gone after REACTION_MS.
        now(5) { vic.account.live.react(board, .thumbs) }
        let bubble = element("reaction-bubble")
        XCTAssertTrue(bubble.waitForExistence(timeout: 10), "teaching-013")
        until("teaching-015: the bubble goes", timeout: 8) { !self.exists("reaction-bubble") }

        // 016, 020: Ann posts a pin; Vic gets it, and it is no board stroke or text.
        openMoreMenu()
        element("tile-comment").tap()
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.45)).tap()
        let field = element("comment-composer-field")
        XCTAssertTrue(field.waitForExistence(timeout: 3), "teaching-016: the composer")
        field.tap()
        field.typeText("Look at the second line")
        element("comment-composer-submit").tap()
        XCTAssertTrue(element("comment-pin").waitForExistence(timeout: 5), "teaching-016")
        appSent()
        let texts: [String]? = now(20) {
            try await vic.account.boards.check(board)
            return threadsOf(vic.account.boards.commentRecords(board)).map(\.root.d.text)
        }
        XCTAssertEqual(texts, ["Look at the second line"], "teaching-020")
        XCTAssertTrue(vic.board.strokes.isEmpty && vic.board.texts.isEmpty, "teaching-020")
        XCTAssertEqual(self.field("strokes"), "0", "teaching-020")
        XCTAssertEqual(self.field("texts"), "0", "teaching-020")
        now(5) {
            vic.account.live.close(board)
            vic.close()
        }
    }

    // ── Vic in the app ──────────────────────────────────────────────────

    func test_teaching_003_teaching_005_teaching_006_teaching_008_teaching_009_teaching_014_teaching_017_to_teaching_019_teaching_021_teaching_022_vicFollows() throws {
        let ann: Device = now(60) { try await AccountTestCase.device(AccountTestCase.address("ann")) }
        let on: Bool? = now(10) { await self.sharingOn(ann) }
        guard on == true else { throw XCTSkip("sharing is off on the local stack") }
        let vicEmail = AccountTestCase.address("vic")
        let vic: Device = now(60) { try await AccountTestCase.device(vicEmail) }
        let board = lecture(ann, vicEmail, vic)
        join(ann, board, member: false)

        launchApp(session: vic.session)
        account("shares")
        until("sharing on in the app") { (self.state["sharing"] as? Row)?["on"] as? Bool == true }
        element("open-shared").tap()
        let card = element("shared-board-card")
        XCTAssertTrue(card.waitForExistence(timeout: 15), "the shared board is not listed")
        card.tap()
        until("the shared board open") { self.state["route"] as? String == "board" && self.state["routeId"] as? String == board }
        until("the app sees Ann on the channel", timeout: 20) { (self.state["sharing"] as? Row)?["peers"] as? Int == 1 }

        // 003: Follow from the people menu: "Following Ann Lind · Stop".
        element("presence-avatars").tap()
        XCTAssertTrue(element("presence-follow").waitForExistence(timeout: 5), "no Follow")
        element("presence-follow").tap()
        let chip = element("follow-chip-label")
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "teaching-003")
        XCTAssertEqual(chip.label, "Following Ann Lind ·")
        XCTAssertTrue(exists("follow-stop"), "teaching-003")

        // 005: Ann leads; her view moves Vic's camera (centre within 2 units).
        wait("Ann leads", 20) { ann.account.live.leading(board) }
        let view = BoardView(x: 1000, y: 500, w: 800, h: 600)
        now(5) { ann.account.live.camera(board, view: view) }
        until("teaching-005: Vic's camera on Ann's view", timeout: 10) { self.centred(on: view) }

        // 006: panning stops following, and Ann's chip goes.
        canvas.swipeLeft()
        until("teaching-006: the chip goes", timeout: 5) { !self.exists("follow-chip") }
        wait("teaching-006: Ann has no followers", 20) { ann.account.live.followers(board).isEmpty }

        // 008, 009: Ann brings everyone here: Vic follows with the toast, and moves to her view.
        let summoned = BoardView(x: -2000, y: -1000, w: 800, h: 600)
        // A summon carries the summoner's own view, which her camera messages then keep sending.
        let sent: Bool? = now(5) {
            ann.account.live.camera(board, view: summoned)
            return ann.account.live.summon(board, view: summoned)
        }
        XCTAssertEqual(sent, true)
        XCTAssertTrue(element("follow-chip").waitForExistence(timeout: 10), "teaching-008")
        XCTAssertTrue(element("notice-text").waitForExistence(timeout: 5), "teaching-008: the toast")
        XCTAssertEqual(element("notice-text").label, "Ann Lind brought everyone here. Pan to look around on your own.")
        until("teaching-009: Vic's view on the summoned view", timeout: 10) { self.centred(on: summoned) }
        element("follow-stop").tap()
        until("following stopped") { !self.exists("follow-chip") }
        if exists("notice-dismiss") { element("notice-dismiss").tap() }

        // 014: Vic's own reaction on the button.
        element("react-button").tap()
        XCTAssertTrue(element("react-thumbs").waitForExistence(timeout: 3))
        element("react-thumbs").tap()
        XCTAssertTrue(element("own-reaction").waitForExistence(timeout: 3), "teaching-014")

        // 017, 018, 019: Ann's pin, named for her; its thread; a viewer only reads.
        let root: String? = now(30) {
            ann.account.comments.open(board)
            await ann.account.comments.ensureToken()
            let id = ann.account.comments.add(Point(x: summoned.x + 400, y: summoned.y + 300), "Why is this zero?")
            await ann.sent()
            return id
        }
        let pin = element("comment-pin")
        XCTAssertTrue(pin.waitForExistence(timeout: 20), "teaching-017")
        until("teaching-017: named for Ann", timeout: 10) { pin.label == "Comment by Ann Lind" }
        pin.tap()
        XCTAssertTrue(element("comment-thread").waitForExistence(timeout: 3), "teaching-018")
        XCTAssertEqual(element("comment-text").label, "Why is this zero?", "teaching-018")
        XCTAssertEqual(element("comment-author").label, "Ann Lind", "teaching-018")
        for control in ["comment-reply-field", "comment-resolve", "comment-edit", "comment-delete"] {
            XCTAssertFalse(exists(control), "teaching-019: \(control)")
        }
        element("comment-close").tap()

        // 021: resolved, the pin is hidden for Vic.
        now(20) {
            ann.account.comments.setResolved(root ?? "", true)
            await ann.sent()
        }
        until("teaching-021", timeout: 20) { !self.exists("comment-pin") }

        // 022: Show resolved comments shows it, marked resolved; turned off, it hides it again.
        openMoreMenu()
        element("tile-show-resolved").tap()
        element("toolbar-more").tap()
        XCTAssertTrue(pin.waitForExistence(timeout: 5), "teaching-022")
        XCTAssertEqual(pin.value as? String, "resolved", "teaching-022")
        openMoreMenu()
        element("tile-show-resolved").tap()
        element("toolbar-more").tap()
        until("teaching-022: hidden again") { !self.exists("comment-pin") }
        now(5) {
            ann.account.live.close(board)
            ann.close()
        }
    }
}

private extension Device {
    func pingsReceived(_ board: String) -> Int { account.live.pingsReceived }
}
