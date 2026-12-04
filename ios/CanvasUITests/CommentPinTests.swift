// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import XCTest

/// Comment pins on the iPad (spec/collaboration.md §7.6.5): the Comment tile
/// in More, a press placing the draft pin, the composer, the pin and its
/// thread (reply, resolve, Show resolved comments, Delete thread). One account
/// against the local stack; a second device of it in the test runner reads
/// what the app wrote. Pins work on every board, so no sharing is needed.
@MainActor
final class CommentPinTests: AccountTestCase {
    private func threads(_ device: Device, _ board: String) -> [CommentThread] {
        now(20) {
            try await device.account.boards.check(board)
            return threadsOf(device.account.boards.commentRecords(board))
        } ?? []
    }

    func testPostAPinReplyResolveAndDeleteTheThread() throws {
        let email = AccountTestCase.address("pins")
        let runner: Device = now(60) { try await AccountTestCase.device(email) }
        let board: String = now(30) {
            let id = runner.account.library.create(.canvas, "Pins", nil)
            await runner.sent()
            try await runner.open(id)
            return id
        }

        launchApp(session: runner.session)
        openBoard(board)

        // More → Comment, then a press on the board: the draft pin and the composer.
        openMoreMenu()
        XCTAssertTrue(element("tile-comment").waitForExistence(timeout: 3), "no Comment tile")
        XCTAssertTrue(exists("tile-show-comments") && exists("tile-show-resolved"))
        element("tile-comment").tap()
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0)).withOffset(CGVector(dx: 400, dy: 420)).tap()
        XCTAssertTrue(element("comment-draft").waitForExistence(timeout: 3), "no draft pin")
        let field = element("comment-composer-field")
        XCTAssertTrue(field.waitForExistence(timeout: 3), "no composer")
        field.tap()
        field.typeText("Check this step")
        element("comment-composer-submit").tap()
        let pin = element("comment-pin")
        XCTAssertTrue(pin.waitForExistence(timeout: 5), "no pin after Post")
        XCTAssertFalse(exists("comment-composer"))
        appSent()

        // The second device reads it: a root with this text and no reply.
        var seen = threads(runner, board)
        XCTAssertEqual(seen.map(\.root.d.text), ["Check this step"])
        XCTAssertEqual(seen.first?.replies.count, 0)

        // The thread: reply, then resolve (the pin hides until Show resolved).
        pin.tap()
        XCTAssertTrue(element("comment-thread").waitForExistence(timeout: 3), "no thread")
        let reply = element("comment-reply-field")
        reply.tap()
        reply.typeText("Done")
        element("comment-reply-submit").tap()
        until("the reply shows") { self.exists("comment-reply") }
        element("comment-resolve").tap()
        until("a resolved pin hides") { !self.exists("comment-pin") }
        appSent()
        seen = threads(runner, board)
        XCTAssertEqual(seen.first?.replies.map(\.d.text), ["Done"])
        XCTAssertEqual(seen.first?.resolved, true)

        openMoreMenu()
        element("tile-show-resolved").tap()
        element("toolbar-more").tap()
        XCTAssertTrue(pin.waitForExistence(timeout: 3), "Show resolved comments brings the pin back")
        XCTAssertEqual(pin.value as? String, "resolved")

        // Delete thread, after the question.
        pin.tap()
        XCTAssertTrue(element("comment-delete").waitForExistence(timeout: 3))
        element("comment-delete").tap()
        element("comment-confirm-delete").tap()
        until("the pin is gone") { !self.exists("comment-pin") }
        appSent()
        XCTAssertEqual(threads(runner, board).count, 0)
        // Comments are never board items: the board itself stayed empty.
        XCTAssertTrue(runner.board.strokes.isEmpty && runner.board.texts.isEmpty)
        now(5) { runner.close() }
    }
}
