// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import XCTest
@testable import CanvasStore

/// Comment pins in the store (collaboration §7.6): written through the board
/// store as kind-5 records, never touched by board edits, synced like any
/// item, with author tokens and their names. Mirrors
/// web/src/app/_lib/store/comments.test.ts.
@MainActor
final class CommentsTests: XCTestCase {
    override func setUp() {
        Outbox.RETRY_MS = [3_600_000]
    }

    private func comments(_ remote: FakeRemote, _ id: String) throws -> [BoardComment] {
        guard let board = remote.serverBoard(id) else { return [] }
        var map = RecordMap()
        if let snapshot = board.snapshot { _ = mergeRecords(&map, recordsOf(try unpackSnapshot(snapshot))) }
        for patch in board.patches { _ = mergeRecords(&map, recordsOf(try unpackPatch(patch.body))) }
        return map.values.compactMap { commentRecord($0)?.d }.sorted { $0.at < $1.at }
    }

    private func settleComments(_ device: Device, _ id: String) async {
        await device.account.boards.saveNow().value
        await device.settle(id)
        for _ in 0..<5 { await Task.yield() }
    }

    func testAddReplyResolveEditAndDeleteAWholeThread() async throws {
        let remote = FakeRemote()
        let a = await Device(remote)
        let id = await a.newBoard()
        try await a.open(id)
        let store: CommentsStore = a.account.comments
        store.open(id)
        let root = try XCTUnwrap(store.add(Point(x: 10, y: 20), "  Check this  "))
        let reply = try XCTUnwrap(store.reply(root, "Agreed"))
        XCTAssertEqual(store.threads().count, 1)
        let thread = store.threads()[0]
        XCTAssertEqual(thread.root.d.anchor, Point(x: 10, y: 20))
        XCTAssertEqual(thread.root.d.text, "Check this")
        XCTAssertEqual(thread.root.d.author, "")
        XCTAssertNil(thread.root.d.root)
        XCTAssertEqual(thread.replies.map(\.d.text), ["Agreed"])
        XCTAssertTrue(store.setResolved(root, true))
        XCTAssertTrue(store.threads()[0].resolved)
        XCTAssertFalse(store.setResolved(reply, true))
        XCTAssertTrue(store.edit(reply, "Agreed!"))
        XCTAssertEqual(store.threads()[0].replies[0].d.edited, true)
        XCTAssertEqual(store.threads()[0].replies[0].d.text, "Agreed!")
        await settleComments(a, id)
        XCTAssertEqual(Set(try comments(remote, id).map(\.text)), ["Check this", "Agreed!"])
        XCTAssertTrue(store.remove(root))
        XCTAssertEqual(store.threads(), [])
        await settleComments(a, id)
        XCTAssertEqual(try comments(remote, id), [])
    }

    func testRefusesEmptyAndTooLongText() async throws {
        let remote = FakeRemote()
        let a = await Device(remote)
        let id = await a.newBoard()
        try await a.open(id)
        let store: CommentsStore = a.account.comments
        store.open(id)
        XCTAssertNil(store.add(Point(x: 0, y: 0), "   "))
        XCTAssertNil(store.add(Point(x: 0, y: 0), String(repeating: "x", count: 2001)))
        XCTAssertNotNil(store.add(Point(x: 0, y: 0), String(repeating: "x", count: 2000)))
        // Characters are Unicode scalars: 2000 emoji fit.
        XCTAssertNotNil(store.add(Point(x: 0, y: 0), String(repeating: "😀", count: 2000)))
    }

    func testBoardEditsAndUndoNeverTouchComments() async throws {
        let remote = FakeRemote()
        let a = await Device(remote)
        let id = await a.newBoard()
        try await a.open(id)
        let store: CommentsStore = a.account.comments
        store.open(id)
        store.add(Point(x: 5, y: 5), "Pinned")
        await a.edit(id) { $0.strokes.append(stroke(hexId(1))) }
        await a.edit(id) { $0.strokes = [] }
        XCTAssertEqual(store.threads().map(\.root.d.text), ["Pinned"])
        XCTAssertEqual(try comments(remote, id).map(\.text), ["Pinned"])
        // Not in the engine's lists, so not in the board the page draws.
        XCTAssertTrue(a.board.strokes.isEmpty && a.board.texts.isEmpty && a.board.images.isEmpty)
    }

    func testAnotherDeviceReadsThePinsAndTheirChanges() async throws {
        let remote = FakeRemote()
        let a = await Device(remote)
        let id = await a.newBoard()
        try await a.open(id)
        a.account.comments.open(id)
        let root = try XCTUnwrap(a.account.comments.add(Point(x: 1, y: 2), "Hello"))
        await settleComments(a, id)

        let b = await Device(remote)
        try await b.account.library.refresh()
        try await b.open(id)
        let other: CommentsStore = b.account.comments
        other.open(id)
        for _ in 0..<5 { await Task.yield() }
        XCTAssertEqual(other.threads().map(\.root.id), [root])
        var heard = 0
        let off = other.subscribe { heard += 1 }
        defer { off() }
        a.account.comments.reply(root, "From A")
        await settleComments(a, id)
        try await b.account.boards.check(id)
        XCTAssertEqual(other.threads().first?.replies.map(\.d.text), ["From A"])
        XCTAssertGreaterThan(heard, 0)
    }

    func testWorksOfflineWithNoShareApiCommentsGoWithoutAnAuthor() async throws {
        let remote = FakeRemote()
        let a = await Device(remote)
        let id = await a.newBoard()
        try await a.open(id)
        let store: CommentsStore = a.account.comments
        store.open(id)
        for _ in 0..<5 { await Task.yield() }
        XCTAssertNil(store.token)
        store.add(Point(x: 0, y: 0), "Offline")
        XCTAssertEqual(store.threads()[0].root.d.author, "")
        // On an unshared board, a comment with no author is this account's.
        XCTAssertEqual(store.author("").kind, .self)
        XCTAssertTrue(store.allowed(.edit, writable: true, author: ""))
    }

    // ── Shared boards: author tokens and names (§7.6.2, §7.6.4) ──

    private func pair(bo role: ShareRole = .editor) async throws -> (FakeRemote, ShareDevice, ShareDevice, String) {
        let server = FakeRemote()
        server.sharing.emails = ["anna": "anna@example.com", "bo": "bo@example.com"]
        server.sharing.profiles = ["anna": Profile(displayName: "Anna", colour: 2), "bo": Profile(displayName: "Bo", colour: 1)]
        let anna = await ShareDevice(server, user: "anna")
        let bo = await ShareDevice(server, user: "bo")
        let board = anna.account.library.create(.canvas, "Pins", nil)
        await anna.settle()
        _ = try await server.as("anna").inviteToNode(board, "bo@example.com", role)
        await anna.sync()
        await bo.sync()
        await bo.account.shared.opened(board)
        try await anna.open(board)
        try await bo.open(board)
        return (server, anna, bo, board)
    }

    private func flush(_ devices: ShareDevice..., board: String) async {
        for _ in 0..<3 {
            for device in devices {
                await device.account.boards.saveNow().value
                await device.settle(board)
                try? await device.account.boards.check(board)
                for _ in 0..<5 { await Task.yield() }
            }
        }
    }

    func testAuthorsGetATokenAndAreNamedWhileOnTheBoard() async throws {
        let (server, anna, bo, board) = try await pair()
        let mine: CommentsStore = anna.account.comments
        let theirs: CommentsStore = bo.account.comments
        mine.open(board)
        theirs.open(board)
        await flush(anna, bo, board: board)
        let annaToken = try XCTUnwrap(mine.token)
        let boToken = try XCTUnwrap(theirs.token)
        XCTAssertNotEqual(annaToken, boToken)
        XCTAssertNil(annaToken.range(of: "anna"), "a token is never the account id")

        let root = try XCTUnwrap(theirs.add(Point(x: 3, y: 4), "Bo's question"))
        await flush(bo, anna, board: board)
        await mine.loadAuthors(force: true)
        let thread = try XCTUnwrap(mine.threads().first)
        XCTAssertEqual(thread.root.id, root)
        XCTAssertEqual(thread.root.d.author, boToken)
        XCTAssertEqual(mine.author(boToken), AuthorShown(colour: 1, kind: .person, name: "Bo"))
        XCTAssertEqual(theirs.author(boToken).kind, .self)
        XCTAssertEqual(mine.author("").kind, .former, "no author on a shared board")

        // Permissions: anyone who edits adds, replies, resolves; the author edits; the author or the owner deletes.
        XCTAssertTrue(mine.allowed(.resolve, writable: true, author: boToken))
        XCTAssertFalse(mine.allowed(.edit, writable: true, author: boToken))
        XCTAssertTrue(mine.allowed(.delete, writable: true, author: boToken))
        XCTAssertTrue(theirs.allowed(.edit, writable: true, author: boToken))
        XCTAssertFalse(theirs.allowed(.delete, writable: true, author: annaToken))
        XCTAssertFalse(theirs.allowed(.add, writable: false))

        // Bo leaves the board: Bo's comments stay, by a Former member.
        server.sync { server.sharing.members.removeAll { $0.user == "bo" } }
        await mine.loadAuthors(force: true)
        XCTAssertEqual(mine.author(boToken), AuthorShown(colour: nil, kind: .former, name: nil))
        XCTAssertEqual(mine.threads().map(\.root.id), [root])
    }

    func testAViewerGetsNoToken() async throws {
        let (_, anna, bo, board) = try await pair(bo: .viewer)
        let theirs: CommentsStore = bo.account.comments
        theirs.open(board)
        await flush(anna, bo, board: board)
        XCTAssertNil(theirs.token)
        XCTAssertFalse(theirs.allowed(.add, writable: false))
    }
}
