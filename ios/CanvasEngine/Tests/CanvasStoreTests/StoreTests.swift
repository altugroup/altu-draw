// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import XCTest
@testable import CanvasStore

/// One device of an account against the fake server: its own local database
/// and a board on "screen" (a plain value the store feeds, as the engine is).
@MainActor
final class Device {
    let account: Account
    let db: MemoryDb
    var board = Board()
    var paywalls: [PaywallReason] = []
    private var release: (() -> Void)?
    private var detach: (() -> Void)?

    init(_ remote: FakeRemote, user: String = "user-1", db: MemoryDb = MemoryDb()) async {
        self.db = db
        let queue = DbQueue(db)
        let device = await acquireDeviceId(queue)
        var paywall: (PaywallReason) -> Void = { _ in }
        account = Account(
            user: SessionUser(email: "a@example.com", id: user), db: queue, remote: remote, device: device, onChange: {},
            openPaywall: { paywall($0) }
        )
        paywall = { [weak self] in self?.paywalls.append($0) }
        await account.load()
    }

    func open(_ id: String) async throws {
        let opened = account.boards.open(id)
        release = opened.release
        board = try await opened.board.value
        detach = account.boards.attach(id, ActiveBoardHandlers(
            applyRemote: { [unowned self] apply in self.board = apply(self.board, true) }, getBoard: { [unowned self] in self.board }
        ))
        await account.boards.idle(id)
    }

    func close() {
        detach?()
        release?()
        detach = nil
        release = nil
    }

    /// A local edit, saved and sent as far as the network allows.
    func edit(_ id: String, _ change: (inout Board) -> Void) async {
        change(&board)
        account.boards.commitLocal(id, board)
        await account.boards.saveNow().value
        await settle(id)
    }

    func settle(_ id: String? = nil) async {
        await account.library.lastCommit?.value
        await account.outbox.flush()
        for _ in 0..<3 {
            await Task.yield()
            if let id { await account.boards.idle(id) }
        }
    }

    func newBoard(_ name: String = "Untitled board", parent: String? = nil) async -> String {
        let id = account.library.create(.canvas, name, parent)
        await settle()
        return id
    }
}

@MainActor
final class StoreTests: XCTestCase {
    override func setUp() {
        Outbox.RETRY_MS = [3_600_000]
    }

    // ── Library ─────────────────────────────────────────────────────────

    func testLibraryChangesReachTheServerAndAnotherDevice() async throws {
        let remote = FakeRemote()
        let a = await Device(remote)
        let b = await Device(remote)
        let board = await a.newBoard("Notes")
        let folder = a.account.library.create(.folder, "Physics", nil)
        a.account.library.update(board, name: "Lecture 1", parentId: .some(folder))
        await a.settle()

        try await b.account.library.refresh()
        let items = b.account.library.getItems()
        XCTAssertEqual(items.first { $0.id == board }?.name, "Lecture 1")
        XCTAssertEqual(items.first { $0.id == board }?.parentId, folder)
        XCTAssertEqual(items.first { $0.id == folder }?.kind, .folder)

        // Delete the folder: both go to the Trash, as one entry with one inside.
        a.account.library.remove(folder)
        await a.settle()
        XCTAssertTrue(a.account.library.getItems().isEmpty)
        XCTAssertEqual(a.account.library.getTrash().map(\.id), [folder])
        XCTAssertEqual(a.account.library.getTrash().first?.inside, 1)
        XCTAssertEqual(remote.node(board)?.deleted, true)
        try await b.account.library.refresh()
        XCTAssertTrue(b.account.library.getItems().isEmpty)

        // Restore brings both back; delete for good removes the rows.
        b.account.library.restore(folder)
        await b.settle()
        XCTAssertEqual(remote.node(board)?.deleted, false)
        b.account.library.remove(board)
        await b.settle()
        b.account.library.purgeNow(board)
        await b.settle()
        XCTAssertNil(remote.node(board))
        XCTAssertNotNil(remote.node(folder))
    }

    func testOfflineLibraryChangesWaitAndSurviveARestart() async throws {
        let remote = FakeRemote()
        let db = MemoryDb()
        var a = await Device(remote, db: db)
        remote.setOffline(true)
        let id = await a.newBoard("Offline")
        XCTAssertEqual(a.account.outbox.state.pending, 1)
        XCTAssertEqual(a.account.outbox.blocked, .offline)
        XCTAssertNil(remote.node(id))

        // The app is closed and opened again: the board and the queue are still there.
        a.account.dispose()
        a = await Device(remote, db: db)
        XCTAssertEqual(a.account.library.getItems().map(\.id), [id])
        XCTAssertEqual(a.account.outbox.state.pending, 1)

        remote.setOffline(false)
        await a.account.sync(.front)
        XCTAssertEqual(a.account.outbox.state.pending, 0)
        XCTAssertEqual(remote.node(id)?.name, "Offline")
    }

    func testPurgeOfOldTrashIsBatchedAndLeavesFoldersWithContent() async throws {
        let remote = FakeRemote()
        let old = isoString(nowMs() - 31 * DAY_MS)
        let fresh = isoString(nowMs() - 2 * DAY_MS)
        func row(_ id: String, _ kind: NodeKind, _ at: String, parent: String? = nil) -> NodeRow {
            NodeRow(created_at: at, deleted: true, deleted_at: at, id: id, kind: kind, name: id, parent_id: parent, sort_order: 1, updated_at: at)
        }
        let rows = [row("old-board", .canvas, old), row("fresh", .canvas, fresh), row("folder", .folder, old), row("inside", .canvas, fresh, parent: "folder")]
        for item in rows { remote.nodes[item.id] = item }
        try await LibraryStore.purge(remote, rows)
        XCTAssertNil(remote.node("old-board"))
        XCTAssertNotNil(remote.node("fresh"))
        XCTAssertNotNil(remote.node("folder"), "a folder with something inside stays")
    }

    // ── Boards ──────────────────────────────────────────────────────────

    func testAStrokeDrawnOnOneDeviceOpensOnAnother() async throws {
        let remote = FakeRemote()
        let a = await Device(remote)
        let id = await a.newBoard()
        try await a.open(id)
        await a.edit(id) { $0.strokes.append(stroke(hexId(1))) }
        XCTAssertEqual(remote.patchCount(id), 1)

        let b = await Device(remote)
        try await b.account.library.refresh()
        try await b.open(id)
        XCTAssertEqual(b.board.strokes.map(\.id), [hexId(1)])

        // A's next stroke reaches B on its next change check, in the same order.
        await a.edit(id) { $0.strokes.append(stroke(hexId(2), x: 20)) }
        await b.account.boards.checkActive()
        XCTAssertEqual(b.board.strokes.map(\.id), [hexId(1), hexId(2)])
        XCTAssertEqual(b.board, a.board)
        XCTAssertEqual(try remote.merged(id), a.board)
    }

    func testStrokesDrawnOnBothDevicesAtOnceAllSurviveInTheSameOrder() async throws {
        let remote = FakeRemote()
        let a = await Device(remote)
        let id = await a.newBoard()
        try await a.open(id)
        let b = await Device(remote)
        try await b.account.library.refresh()
        try await b.open(id)

        remote.setOffline(true)
        await a.edit(id) { $0.strokes.append(stroke(hexId(0xa1))) }
        await b.edit(id) { $0.strokes.append(stroke(hexId(0xb1), x: 30)) }
        remote.setOffline(false)
        await a.account.sync(.front)
        await b.account.sync(.front)
        await a.account.sync(.front)
        await a.settle(id)
        await b.settle(id)
        XCTAssertEqual(Set(a.board.strokes.map(\.id)), [hexId(0xa1), hexId(0xb1)])
        XCTAssertEqual(a.board.strokes.map(\.id), b.board.strokes.map(\.id))
    }

    func testTheLaterWriteWinsDeleteAgainstEdit() async throws {
        let remote = FakeRemote()
        let a = await Device(remote)
        let id = await a.newBoard()
        try await a.open(id)
        await a.edit(id) { $0.strokes = [stroke(hexId(1)), stroke(hexId(2), x: 20)] }
        let b = await Device(remote)
        try await b.account.library.refresh()
        try await b.open(id)

        // A deletes stroke 1; B, later (more edits, so a higher clock), recolours it: the edit wins.
        remote.setOffline(true)
        await a.edit(id) { $0.strokes.removeAll { $0.id == hexId(1) } }
        await b.edit(id) { $0.strokes[0].color = "#ff0000" }
        await b.edit(id) { $0.strokes[0].color = "#00ff00" }
        // B deletes stroke 2; A edited it earlier: the delete wins.
        await a.edit(id) { board in
            if let index = board.strokes.firstIndex(where: { $0.id == hexId(2) }) { board.strokes[index].width = 9 }
        }
        await b.edit(id) { $0.strokes.removeAll { $0.id == hexId(2) } }
        await b.edit(id) { $0.strokes.append(stroke(hexId(3), x: 60)) }
        await b.edit(id) { $0.strokes.removeAll { $0.id == hexId(3) } }
        remote.setOffline(false)
        await a.account.sync(.front)
        await b.account.sync(.front)
        await a.account.sync(.front)
        await a.settle(id)
        await b.settle(id)

        XCTAssertEqual(a.board, b.board)
        XCTAssertEqual(a.board.strokes.map(\.id), [hexId(1)])
        XCTAssertEqual(a.board.strokes.first?.color, "#00ff00")
    }

    func testPast100PatchesTheBoardIsWrittenBackAsOneSnapshot() async throws {
        let remote = FakeRemote()
        let a = await Device(remote)
        let id = await a.newBoard()
        try await a.open(id)
        for index in 1..<COMPACT_PATCHES {
            await a.edit(id) { $0.strokes.append(stroke(hexId(index), x: Double(index))) }
        }
        XCTAssertNil(remote.serverBoard(id)?.snapshot, "before 100 patches the board has no snapshot")
        XCTAssertEqual(remote.patchCount(id), COMPACT_PATCHES - 1)
        await a.edit(id) { $0.strokes.append(stroke(hexId(1000), x: 500)) }
        for _ in 0..<20 where remote.serverBoard(id)?.snapshot == nil {
            try await Task.sleep(nanoseconds: 20_000_000)
            await a.settle(id)
        }
        XCTAssertNotNil(remote.serverBoard(id)?.snapshot)
        XCTAssertEqual(remote.serverBoard(id)?.snapshotSeq, COMPACT_PATCHES)
        XCTAssertEqual(remote.patchCount(id), 0)

        // Saving goes on after it, and a device that has never seen the board opens it complete.
        await a.edit(id) { $0.strokes.append(stroke(hexId(1001), x: 600)) }
        XCTAssertEqual(remote.patchCount(id), 1)
        let b = await Device(remote)
        try await b.account.library.refresh()
        try await b.open(id)
        XCTAssertEqual(b.board, a.board)
        XCTAssertEqual(b.board.strokes.count, COMPACT_PATCHES + 1)
    }

    func testABoardNeverOpenedOnThisDeviceNeedsTheNetwork() async throws {
        let remote = FakeRemote()
        let a = await Device(remote)
        let id = await a.newBoard()
        let b = await Device(remote)
        try await b.account.library.refresh()
        remote.setOffline(true)
        do {
            try await b.open(id)
            XCTFail("opened without a copy and without the server")
        } catch let error as BoardUnavailable {
            XCTAssertEqual(error.reason, .offline)
        }
        // A board this device made opens offline.
        let own = await b.newBoard()
        try await b.open(own)
        await b.edit(own) { $0.strokes.append(stroke(hexId(7))) }
        b.close()
        try await b.open(own)
        XCTAssertEqual(b.board.strokes.map(\.id), [hexId(7)])
    }

    func testOfflineSavesAreFoldedIntoOnePatch() async throws {
        let remote = FakeRemote()
        let a = await Device(remote)
        let id = await a.newBoard()
        try await a.open(id)
        remote.setOffline(true)
        // The first save is tried (and fails); the next ones fold into one behind it.
        for index in 1...5 { await a.edit(id) { $0.strokes.append(stroke(hexId(index), x: Double(index))) } }
        XCTAssertEqual(a.account.outbox.state.pending, 2)
        remote.setOffline(false)
        await a.account.sync(.front)
        await a.settle(id)
        XCTAssertEqual(a.account.outbox.state.pending, 0)
        XCTAssertEqual(remote.patchCount(id), 2)
        XCTAssertEqual(try remote.merged(id), a.board)
    }

    func testAPictureIsUploadedOnceByItsHashAndDownloadedOnTheOtherDevice() async throws {
        let remote = FakeRemote()
        let a = await Device(remote)
        let id = await a.newBoard()
        try await a.open(id)
        let bytes = Data([0xff, 0xd8, 0xff, 1, 2, 3])
        let file = try a.account.files.put(bytes, format: .jpeg, width: 4, height: 3)
        XCTAssertEqual(file.hash, sha256Hex(bytes))
        await a.edit(id) { board in
            board.images.append(BoardImage(file: file, height: 3, id: hexId(0x11), layer: .behind, order: 1, width: 4, x: 0, y: 0))
            board.images.append(BoardImage(file: file, height: 3, id: hexId(0x12), layer: .behind, order: 2, width: 4, x: 10, y: 0))
        }
        let path = "user-1/\(file.hash).jpg"
        XCTAssertEqual(remote.files[path], bytes)
        XCTAssertEqual(remote.calls.filter { $0 == "uploadFile" }.count, 1)
        XCTAssertEqual(remote.boardFiles[id], [file.hash])

        let b = await Device(remote)
        try await b.account.library.refresh()
        try await b.open(id)
        XCTAssertNil(b.account.files.cached(file.hash))
        let loaded = await b.account.files.load(file)
        XCTAssertEqual(loaded, bytes)
        XCTAssertEqual(b.account.files.cached(file.hash), bytes, "kept in the device's cache")
    }

    // ── Plan limits (the paywall itself is Phase 7b) ────────────────────

    func testABoardOverTheFreeLimitIsHeldAndAsksForThePaywall() async throws {
        let remote = FakeRemote()
        remote.maxCanvases = 1
        let a = await Device(remote)
        _ = await a.newBoard("One")
        let second = await a.newBoard("Two")
        await a.settle()
        XCTAssertEqual(a.paywalls, [.canvases])
        XCTAssertNil(remote.node(second))
        XCTAssertEqual(a.account.outbox.state.failed, 1)
        XCTAssertEqual(a.account.outbox.failedEntries().first?.code, PLAN_LIMIT_CODE)
        XCTAssertNotNil(a.account.library.get(second), "it stays on this device")

        // Subscribed: what was held back is sent.
        remote.maxCanvases = nil
        try await a.account.billing.refresh()
        for _ in 0..<20 where remote.node(second) == nil { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertNotNil(remote.node(second))
        XCTAssertEqual(a.account.outbox.state.failed, 0)
    }

    func testASaveToAReadOnlyBoardStaysOnThisDevice() async throws {
        let remote = FakeRemote()
        remote.maxCanvases = 3
        let a = await Device(remote)
        let id = await a.newBoard()
        try await a.open(id)
        remote.readOnly = [id]
        await a.edit(id) { $0.strokes.append(stroke(hexId(1))) }
        await a.settle(id)
        XCTAssertEqual(remote.patchCount(id), 0)
        XCTAssertTrue(a.account.unsyncedReadOnly(id))
        XCTAssertEqual(a.board.strokes.count, 1)
        try await a.account.billing.refresh()
        XCTAssertTrue(a.account.billing.isReadOnly(id))
        XCTAssertTrue(a.paywalls.isEmpty)

        // It stops being read-only: the save is sent.
        remote.readOnly = []
        try await a.account.billing.refresh()
        for _ in 0..<20 where remote.patchCount(id) == 0 { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(remote.patchCount(id), 1)
        XCTAssertFalse(a.account.unsyncedReadOnly(id))
    }

    // ── Stickers ────────────────────────────────────────────────────────

    func testStickersSyncAndTakeTheLowestFreeNumber() async throws {
        let remote = FakeRemote()
        let a = await Device(remote)
        let b = await Device(remote)
        let sticker = Sticker(createdAt: 0, height: 10, id: hexId(0x51), images: [], number: 0, strokes: [stroke(hexId(1))], texts: [], width: 10)
        XCTAssertEqual(a.account.stickers.add(sticker), 1)
        var second = sticker
        second.id = hexId(0x52)
        XCTAssertEqual(a.account.stickers.add(second), 2)
        await a.account.stickers.lastCommit?.value
        await a.settle()
        try await b.account.stickers.refresh()
        XCTAssertEqual(b.account.stickers.list().map(\.number), [1, 2])
        XCTAssertEqual(b.account.stickers.list().first?.strokes, [stroke(hexId(1))])
        b.account.stickers.remove(hexId(0x51))
        await b.account.stickers.lastCommit?.value
        await b.settle()
        try await a.account.stickers.refresh()
        XCTAssertEqual(a.account.stickers.list().map(\.id), [hexId(0x52)])
    }

    // ── The device's copy ───────────────────────────────────────────────

    /// The server's `stickers.id` is a uuid: a sticker made from a selection
    /// must get one, not a 16-hex item id (which the server refuses).
    func testAStickerMadeFromASelectionHasAUuid() {
        let engine = BoardEngine(Board(images: [], strokes: [stroke(hexId(1))], texts: []))
        engine.select([hexId(1)])
        let sticker = stickerOfSelection(engine, number: 1)
        XCTAssertNotNil(sticker)
        XCTAssertNotNil(
            sticker?.id.range(of: "^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$", options: .regularExpression),
            sticker?.id ?? ""
        )
        XCTAssertEqual(sticker?.strokes.count, 1)
    }

    func testSqliteKeepsWritesAtomicallyAndDestroyRemovesTheFolder() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("altu-store-\(UUID().uuidString)")
        let db = try SqliteDb(folder: folder)
        try db.write([.put(.nodes, "b", 2), .put(.nodes, "a", 1), .put(.files, "h", CachedFile(bytes: Data([1, 2, 3]), ext: "png", uploaded: false))])
        XCTAssertEqual(try db.keys(.nodes), ["a", "b"])
        XCTAssertEqual(decodeValue(Int.self, try db.get(.nodes, "b")), 2)
        XCTAssertEqual(decodeValue(CachedFile.self, try db.get(.files, "h"))?.bytes, Data([1, 2, 3]))
        try db.write([.delete(.nodes, "a")])
        XCTAssertEqual(try db.all(.nodes).map(\.key), ["b"])

        // Opened again: still there.
        let again = try SqliteDb(folder: folder)
        XCTAssertEqual(decodeValue(Int.self, try again.get(.nodes, "b")), 2)
        try again.destroy()
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testADeviceIdBelongsToOneAccountDatabase() async {
        let first = DbQueue(MemoryDb())
        let id = await acquireDeviceId(first)
        XCTAssertTrue(isId(id))
        let same = await acquireDeviceId(first)
        XCTAssertEqual(id, same)
        await first.destroy()
        let afterSignOut = await acquireDeviceId(first)
        XCTAssertNotEqual(afterSignOut, id, "a new sign-in starts with a fresh id")
        let other = await acquireDeviceId(DbQueue(MemoryDb()))
        XCTAssertNotEqual(other, id)
    }

    func testRemoteFailuresAreClassifiedAsOnTheWeb() {
        XCTAssertEqual(classify(code: nil, message: "x", status: nil).failure, .offline)
        XCTAssertEqual(classify(code: nil, message: "x", status: 503).failure, .offline)
        XCTAssertEqual(classify(code: nil, message: "x", status: 429).failure, .offline)
        XCTAssertEqual(classify(code: nil, message: "JWT expired", status: 400).failure, .auth)
        XCTAssertEqual(classify(code: "PGRST301", message: "x", status: 400).failure, .auth)
        XCTAssertEqual(classify(code: nil, message: "x", status: 401).failure, .auth)
        XCTAssertEqual(classify(code: "PT402", message: "plan_limit_canvases", status: 402), RemoteError(.rejected, "plan_limit_canvases", "PT402"))
        XCTAssertEqual(classify(code: "PT403", message: "board_read_only", status: 403).failure, .rejected)
    }

    func testNodePatchKeepsAMoveToTheTopLevelThroughTheOutbox() {
        let patch = NodePatch(parent_id: .some(nil))
        let entry = OutboxEntry(op: .nodeUpdate(id: "x", patch: patch))
        let back = decodeValue(OutboxEntry.self, encodeValue(entry))
        XCTAssertEqual(back, entry)
        XCTAssertTrue(patch.json["parent_id"] is NSNull)
        XCTAssertNil(NodePatch(name: "n").json["parent_id"])
    }
}

@MainActor
final class SignOutTests: XCTestCase {
    /// Auth and data over a transport that plays GoTrue and an empty PostgREST.
    final class Server: HTTPTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var seen: [String] = []
        var requests: [String] { lock.withLock { seen } }
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let path = request.url?.path ?? ""
            lock.withLock { seen.append(path) }
            var body = "[]"
            if path.hasSuffix("/auth/v1/verify") {
                body = #"{"access_token":"t","refresh_token":"r","expires_in":3600,"user":{"id":"u-1","email":"a@example.com"}}"#
            } else if path.hasSuffix("get_billing_state") {
                body = #"{"billing_enabled":false,"entitled":true,"limits":{"max_bytes":null,"max_canvases":null},"trial_eligible":false,"usage":{"bytes":0,"canvases":0},"will_renew":false}"#
            } else if path.contains("/auth/v1/") {
                body = "{}"
            }
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }

    func testSignInOpensTheAccountAndSignOutRemovesEverything() async throws {
        let server = Server()
        let sessions = MemorySessionStorage()
        var databases: [String: MemoryDb] = [:]
        var wiped = 0
        let app = AppStore(AppStore.Config(
            url: URL(string: "http://server.test")!, anonKey: "anon", transport: server, sessions: sessions,
            openDb: { user in
                let db = MemoryDb()
                databases[user] = db
                return db
            },
            wipeDevice: { wiped += 1 }
        ))
        app.start()
        XCTAssertTrue(app.state.ready)
        XCTAssertNil(app.state.user)
        let problem = await app.auth.verifyCode("a@example.com", "123456")
        XCTAssertNil(problem)
        for _ in 0..<100 where app.account == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        let account = try XCTUnwrap(app.account)
        XCTAssertEqual(app.state.user?.id, "u-1")
        XCTAssertNotNil(sessions.load())
        let device = account.device

        account.library.create(.canvas, "Untitled board", nil)
        await account.library.lastCommit?.value
        XCTAssertFalse(try databases["u-1"]!.keys(.boards).isEmpty)

        await app.signOut()
        XCTAssertNil(app.account)
        XCTAssertNil(app.state.user)
        XCTAssertNil(sessions.load())
        XCTAssertEqual(wiped, 1)
        for store in StoreName.allCases { XCTAssertTrue(try databases["u-1"]!.keys(store).isEmpty, store.rawValue) }
        XCTAssertTrue(server.requests.contains { $0.hasSuffix("/auth/v1/logout") })

        // The next sign-in on this device — the same person or not — gets a new device id.
        _ = await app.auth.verifyCode("a@example.com", "123456")
        for _ in 0..<100 where app.account == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertNotEqual(try XCTUnwrap(app.account).device, device)
    }
}
