// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import XCTest

/// Twins of web/e2e/safety.mjs (spec/collaboration.md §13): Report board,
/// Report comment, Report user and Block, the rate limit, Settings → Blocked
/// users, and an owner blocking a member. Ann owns a board shared with Vic as
/// an editor; one of them is in the app and the other a `Device` in the test
/// runner. Needs the local stack and its service-role key
/// (`TEST_RUNNER_SERVICE_KEY`, as `node ios/e2e-plan.mjs` passes it) to read
/// what was stored and to age reports; skipped without it.
@MainActor
final class SafetyUITests: AccountTestCase {
    private var sharingWas: Bool?

    override func tearDown() {
        if let was = sharingWas { Service.call("/rest/v1/app_config?id=eq.true", method: "PATCH", body: ["sharing_enabled": was]) }
        sharingWas = nil
        super.tearDown()
    }

    /// Sharing on for the local stack (put back in tearDown).
    private func sharingOn() throws {
        guard Service.key != nil else { throw XCTSkip("no service key of the local stack (TEST_RUNNER_SERVICE_KEY)") }
        let row = Service.call("/rest/v1/app_config?select=sharing_enabled&id=eq.true").rows.first
        sharingWas = row?["sharing_enabled"] as? Bool ?? false
        Service.call("/rest/v1/app_config?id=eq.true", method: "PATCH", body: ["sharing_enabled": true])
    }

    /// Ann's board, shared with Vic as an editor, both profiles set, opened by Vic.
    private func lecture(_ ann: Device, _ vicEmail: String, _ vic: Device) -> String {
        now(60) {
            try await ann.account.remote.saveProfile(Profile(displayName: "Ann Lind", colour: 2))
            try await vic.account.remote.saveProfile(Profile(displayName: "Vic Viewer", colour: 1))
            let id = ann.account.library.create(.canvas, "Lecture", nil)
            await ann.sent()
            _ = try await ann.account.remote.inviteToNode(id, vicEmail, .editor)
            await ann.sync()
            await vic.sync()
            try await vic.account.remote.markNodeOpened(id)
            return id
        }
    }

    /// A comment by `device` on the board, saved.
    @discardableResult
    private func comment(_ device: Device, _ board: String, at point: Point, _ text: String) -> String? {
        now(60) {
            try await device.open(board)
            device.account.comments.open(board)
            await device.account.comments.ensureToken()
            let id = device.account.comments.add(point, text)
            await device.sent()
            device.account.comments.close()
            device.close()
            return id
        }
    }

    private func reports(_ user: String) -> [[String: Any]] {
        Service.call("/rest/v1/abuse_reports?select=*&reporter_id=eq.\(user)&order=created_at.asc").rows
    }

    private func members(_ board: String, _ user: String) -> Int {
        Service.call("/rest/v1/node_members?select=user_id&node_id=eq.\(board)&user_id=eq.\(user)").rows.count
    }

    private func blocks(_ blocker: String) -> [String] {
        Service.call("/rest/v1/user_blocks?select=blocked_id&blocker_id=eq.\(blocker)").rows.compactMap { $0["blocked_id"] as? String }
    }

    private func pin(_ label: String) -> XCUIElement {
        app.buttons.matching(identifier: "comment-pin").matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func openReportBoard() {
        openMoreMenu()
        let tile = element("report-board")
        XCTAssertTrue(tile.waitForExistence(timeout: 3), "no Report board… tile")
        tile.tap()
        XCTAssertTrue(element("report-sheet").waitForExistence(timeout: 5), "the report sheet did not open")
    }

    private func sheetTitle() -> String { element("report-sheet").staticTexts["dialog-title"].label }

    // ── Vic in the app: reporting, then blocking Ann ────────────────────

    func test_safety_001_safety_003_to_safety_018_vicReportsAndBlocks() throws {
        try sharingOn()
        let ann: Device = now(60) { try await AccountTestCase.device(AccountTestCase.address("ann")) }
        let vicEmail = AccountTestCase.address("vic")
        let vic: Device = now(60) { try await AccountTestCase.device(vicEmail) }
        let board = lecture(ann, vicEmail, vic)
        let annId = ann.account.user.id, vicId = vic.account.user.id
        let annComment = comment(ann, board, at: Point(x: 260, y: 260), "Rude words")
        comment(vic, board, at: Point(x: 460, y: 260), "My own note")
        XCTAssertNotNil(annComment)
        now(5) { vic.close() }

        launchApp(session: vic.session)
        account("shares")
        until("the share listed") { ((self.state["sharing"] as? Row)?["entries"] as? [Row])?.count == 1 }
        openBoard(board)

        // 001: Report board… in the More menu of a board shared with Vic.
        openReportBoard()
        XCTAssertEqual(sheetTitle(), "Report board", "safety-001")

        // 003: the six reasons, in order.
        let codes = ["spam", "harassment", "sexual", "violence", "illegal", "other"]
        let labels = ["Spam", "Harassment or hate", "Sexual content", "Violence or threats", "Illegal content", "Something else"]
        let rows = codes.map { element("report-reason-\($0)") }
        XCTAssertEqual(rows.map(\.label), labels, "safety-003")
        let ys = rows.map(\.frame.minY)
        XCTAssertEqual(ys, ys.sorted(), "safety-003: in order")

        // 004: Send is disabled until a reason is chosen.
        XCTAssertFalse(element("report-send").isEnabled, "safety-004")
        element("report-reason-harassment").tap()
        XCTAssertTrue(element("report-send").isEnabled, "safety-004")

        // 005: the details field stops at 1000 characters.
        let details = element("report-details")
        details.tap()
        details.typeText(String(repeating: "x", count: 1005))
        until("safety-005: 1000 characters", timeout: 10) { (details.value as? String)?.count == 1000 }

        // 006: sent.
        element("report-send").tap()
        let sent = element("report-sent")
        XCTAssertTrue(sent.waitForExistence(timeout: 10), "safety-006")
        XCTAssertEqual(sent.label, "Thanks. We review reports within 24 hours and may remove content or accounts.", "safety-006")
        XCTAssertFalse(exists("report-also-block"), "a board report names no one")
        element("report-done").tap()

        // 007: stored with its reason and details, by the reporter.
        let first = reports(vicId)
        XCTAssertEqual(first.count, 1, "safety-007")
        XCTAssertEqual(first.first?["board_id"] as? String, board, "safety-007")
        XCTAssertEqual(first.first?["reason"] as? String, "harassment", "safety-007")
        XCTAssertEqual((first.first?["details"] as? String)?.count, 1000, "safety-007")
        XCTAssertTrue(first.first?["item_id"] is NSNull, "safety-007")
        XCTAssertEqual(first.first?["status"] as? String, "open", "safety-007")

        // 008: Report comment… on Ann's comment, not on Vic's own.
        let own = pin("Comment by Vic Viewer")
        XCTAssertTrue(own.waitForExistence(timeout: 15), "Vic's own pin")
        own.tap()
        XCTAssertTrue(element("comment-thread").waitForExistence(timeout: 3))
        XCTAssertFalse(exists("comment-report"), "safety-008: not on his own")
        element("comment-close").tap()
        let annPin = pin("Comment by Ann Lind")
        XCTAssertTrue(annPin.waitForExistence(timeout: 15), "Ann's pin")
        annPin.tap()
        XCTAssertTrue(element("comment-report").waitForExistence(timeout: 5), "safety-008")

        // 009: the comment report names the comment and its author.
        element("comment-report").tap()
        XCTAssertTrue(element("report-sheet").waitForExistence(timeout: 5))
        XCTAssertEqual(sheetTitle(), "Report comment", "safety-009")
        element("report-reason-spam").tap()
        element("report-send").tap()
        XCTAssertTrue(element("report-sent").waitForExistence(timeout: 10), "safety-009")
        element("report-done").tap()
        if exists("comment-close") { element("comment-close").tap() }
        let second = reports(vicId).last
        XCTAssertEqual(second?["item_id"] as? String, annComment, "safety-009")
        XCTAssertEqual(second?["reported_user_id"] as? String, annId, "safety-009")
        XCTAssertEqual(second?["reason"] as? String, "spam", "safety-009")

        // 010: in Swedish.
        account("lang sv")
        until("Swedish") { self.state["lang"] as? String == "sv" }
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        openReportBoard()
        XCTAssertEqual(sheetTitle(), "Rapportera tavlan", "safety-010")
        XCTAssertEqual(element("report-send").label, "Skicka", "safety-010")
        element("report-cancel").tap()
        account("lang en")
        until("English") { self.state["lang"] as? String == "en" }
        // A new language makes the page anew: open the board again, so it is on its live channel.
        account("home")
        until("the library") { self.exists("library-page") }
        openBoard(board)

        // 011: the 21st report in 24 hours.
        for _ in reports(vicId).count..<20 {
            let answer = Service.rest(
                vic.session, "/rest/v1/abuse_reports", method: "POST", body: ["board_id": board, "reason": "other"], prefer: "return=minimal"
            )
            XCTAssertEqual(answer.status, 201, String(decoding: answer.data, as: UTF8.self))
        }
        openReportBoard()
        element("report-reason-spam").tap()
        element("report-send").tap()
        let error = element("report-error")
        XCTAssertTrue(error.waitForExistence(timeout: 10), "safety-011")
        XCTAssertEqual(error.label, "You've sent many reports today. Try again tomorrow.", "safety-011")
        XCTAssertTrue(exists("report-send"), "safety-011: the sheet stays open")
        element("report-cancel").tap()
        Service.call(
            "/rest/v1/abuse_reports?reporter_id=eq.\(vicId)", method: "PATCH",
            body: ["created_at": Service.iso(-25 * 3600)], prefer: "return=minimal"
        )

        // 012: the presence menu: Report user… and Block user beside Ann.
        now(60) {
            await ann.sync()
            try await ann.open(board)
            ann.account.live.open(board)
            for _ in 0..<100 where !ann.account.live.joined(board) { try await Task.sleep(nanoseconds: 100_000_000) }
        }
        until("the app sees Ann on the channel", timeout: 20) { (self.state["sharing"] as? Row)?["peers"] as? Int == 1 }
        element("presence-avatars").tap()
        let person = element("presence-person")
        XCTAssertTrue(person.waitForExistence(timeout: 5), "safety-012")
        XCTAssertTrue(person.buttons["presence-report"].exists, "safety-012")
        XCTAssertTrue(person.buttons["presence-block"].exists, "safety-012")

        // 013: Report user, then "Also block Ann Lind".
        person.buttons["presence-report"].tap()
        XCTAssertTrue(element("report-sheet").waitForExistence(timeout: 5))
        XCTAssertEqual(sheetTitle(), "Report Ann Lind")
        element("report-reason-harassment").tap()
        element("report-send").tap()
        let also = element("report-also-block")
        XCTAssertTrue(also.waitForExistence(timeout: 10), "safety-013")
        XCTAssertEqual(also.label, "Also block Ann Lind", "safety-013")
        XCTAssertEqual(reports(vicId).last?["reported_user_id"] as? String, annId)

        // 014: Also block: Ann's board closes and leaves Shared with me.
        also.tap()
        XCTAssertTrue(element("access-lost").waitForExistence(timeout: 15), "safety-014: the board closes")
        until("safety-014: Shared with me is empty", timeout: 15) { ((self.state["sharing"] as? Row)?["entries"] as? [Row])?.isEmpty == true }

        // 015: the block is stored and the membership is gone.
        XCTAssertEqual(blocks(vicId), [annId], "safety-015")
        XCTAssertEqual(members(board, vicId), 0, "safety-015")

        // 016: an invite from the blocked owner does not make a member.
        now(30) { _ = try await ann.account.remote.inviteToNode(board, vicEmail, .editor) }
        account("sync")
        settle(2)
        XCTAssertEqual(members(board, vicId), 0, "safety-016")
        now(30) { _ = try await vic.account.remote.redeemInvites() }
        XCTAssertEqual(members(board, vicId), 0, "safety-016: redeeming skips it")

        // 017: Settings lists Ann Lind under Blocked users.
        if exists("notice-link") { element("notice-link").tap() }
        account("settings")
        let list = element("blocked-users")
        XCTAssertTrue(list.waitForExistence(timeout: 8), "safety-017")
        let row = element("blocked-user")
        XCTAssertTrue(row.waitForExistence(timeout: 8), "safety-017")
        XCTAssertEqual(row.staticTexts["blocked-name"].label, "Ann Lind", "safety-017")

        // 018: Unblock empties the list.
        row.buttons["blocked-unblock"].tap()
        XCTAssertTrue(element("blocked-empty").waitForExistence(timeout: 8), "safety-018")
        XCTAssertEqual(blocks(vicId), [], "safety-018")
        account("close")
        now(5) {
            ann.account.live.close(board)
            ann.close()
        }
    }

    // ── Ann in the app: her own board, blocking a member ────────────────

    func test_safety_002_safety_019_safety_020_ownerBlocks() throws {
        try sharingOn()
        let ann: Device = now(60) { try await AccountTestCase.device(AccountTestCase.address("ann")) }
        let vicEmail = AccountTestCase.address("vic")
        let vic: Device = now(60) { try await AccountTestCase.device(vicEmail) }
        let board = lecture(ann, vicEmail, vic)
        let annId = ann.account.user.id, vicId = vic.account.user.id
        now(5) { ann.close() }

        launchApp(session: ann.session)
        openBoard(board)

        // 002: no Report board… on her own board.
        openMoreMenu()
        XCTAssertTrue(exists("tile-back-to-start"))
        XCTAssertFalse(exists("report-board"), "safety-002")
        element("toolbar-more").tap()

        // 019: Block asks first.
        element("share-button").tap()
        XCTAssertTrue(element("share-dialog").waitForExistence(timeout: 8))
        let block = element("people-block")
        XCTAssertTrue(block.waitForExistence(timeout: 10), "no Block user in People with access")
        block.tap()
        let confirm = element("block-confirm")
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "safety-019")
        XCTAssertEqual(confirm.staticTexts["dialog-title"].label, "Block Vic Viewer?", "safety-019")
        XCTAssertEqual(members(board, vicId), 1, "nothing happens before Block")

        // 020: blocking a member removes them from the board.
        element("block-confirm-button").tap()
        until("safety-020: the dialog closes") { !self.exists("block-confirm") }
        let gone: Bool? = now(15) {
            for _ in 0..<50 where self.members(board, vicId) != 0 { try await Task.sleep(nanoseconds: 200_000_000) }
            return self.members(board, vicId) == 0
        }
        XCTAssertEqual(gone, true, "safety-020")
        XCTAssertEqual(blocks(annId), [vicId], "safety-020")
    }
}
