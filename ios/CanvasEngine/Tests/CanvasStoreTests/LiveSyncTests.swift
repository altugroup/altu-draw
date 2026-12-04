// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import XCTest
@testable import CanvasStore

/// Pushed sync between two accounts through the fake Realtime hub
/// (collaboration §4.3–§4.4). The local stack has no Realtime container yet,
/// so the transport is the fake; the Phoenix framing is RealtimeFrameTests'.
@MainActor
final class LiveSyncTests: XCTestCase {
    override func setUp() {
        Outbox.RETRY_MS = [3_600_000]
    }

    private func pair(configure: (ShareDevice) -> Void = { _ in }) async throws -> (FakeRemote, FakeRealtimeHub, ShareDevice, ShareDevice, String) {
        let server = FakeRemote()
        server.sharing.emails = ["anna": "anna@example.com", "bo": "bo@example.com"]
        server.sharing.profiles = ["anna": Profile(displayName: "Anna", colour: 2), "bo": Profile(displayName: "Bo", colour: 1)]
        let hub = FakeRealtimeHub()
        let anna = await ShareDevice(server, user: "anna", hub: hub)
        let bo = await ShareDevice(server, user: "bo", hub: hub)
        let board = anna.account.library.create(.canvas, "Live", nil)
        await anna.settle()
        _ = try await server.as("anna").inviteToNode(board, "bo@example.com", .editor)
        await anna.sync()
        await bo.sync()
        configure(anna)
        configure(bo)
        // As the board page: opening records it, so node_people lists Bo as a member.
        await bo.account.shared.opened(board)
        try await anna.open(board)
        try await bo.open(board)
        await settle(hub, anna, bo, board)
        return (server, hub, anna, bo, board)
    }

    private func settle(_ hub: FakeRealtimeHub, _ devices: ShareDevice..., board: String? = nil) async {
        for _ in 0..<4 {
            await hub.settle()
            for device in devices { await device.settle(board) }
        }
    }

    private func settle(_ hub: FakeRealtimeHub, _ a: ShareDevice, _ b: ShareDevice, _ board: String) async {
        for _ in 0..<4 {
            await hub.settle()
            await a.settle(board)
            await b.settle(board)
        }
    }

    func testAStoredPatchReachesTheOtherAccountWithoutAPoll() async throws {
        let (_, hub, anna, bo, board) = try await pair()
        XCTAssertTrue(anna.account.live.joined(board))
        XCTAssertTrue(bo.account.live.joined(board))
        let before = await bo.account.boards.mergedSeq(board)
        await anna.edit(board) { $0.strokes.append(stroke(hexId(1))) }
        await settle(hub, anna, bo, board)
        XCTAssertEqual(hub.sent.filter { $0.event == "patch" }.count, 1)
        let message = try XCTUnwrap(hub.sent.last { $0.event == "patch" })
        XCTAssertEqual(message.topic, boardTopic(board, 0))
        XCTAssertNotNil(message.payload["patch_b64"])
        XCTAssertEqual(bo.board.strokes.map(\.id), [hexId(1)])
        let after = await bo.account.boards.mergedSeq(board)
        XCTAssertEqual(after, before + 1)
    }

    func testPatchesSoonerThanTwoSecondsWaitAndGoAsOneWithoutBody() async throws {
        let (_, hub, anna, bo, board) = try await pair()
        await anna.edit(board) { $0.strokes.append(stroke(hexId(1))) }
        await anna.edit(board) { $0.strokes.append(stroke(hexId(2), x: 20)) }
        await anna.edit(board) { $0.strokes.append(stroke(hexId(3), x: 40)) }
        await settle(hub, anna, bo, board)
        XCTAssertEqual(hub.sent.filter { $0.event == "patch" }.count, 1)
        anna.account.live.flushNow()
        await settle(hub, anna, bo, board)
        let patches = hub.sent.filter { $0.event == "patch" }
        XCTAssertEqual(patches.count, 2)
        XCTAssertNil(patches[1].payload["patch_b64"])
        // No body: Bo catches up through board_changes after the gap wait.
        try await Task.sleep(nanoseconds: 400_000_000)
        await settle(hub, anna, bo, board)
        XCTAssertEqual(Set(bo.board.strokes.map(\.id)), [hexId(1), hexId(2), hexId(3)])
    }

    func testRotateMovesToTheNewEpochAndARemovedMemberIsLeftOut() async throws {
        let (server, hub, anna, bo, board) = try await pair()
        // Anna lowers Bo to viewer: the server rotates the epoch.
        try await server.as("anna").setMemberRole(board, "bo", .viewer)
        XCTAssertEqual(server.sharing.epochs[board], 1)
        hub.serverSend(topic: boardTopic(board, 0), event: "rotate", payload: ["v": 1, "epoch": 1])
        await settle(hub, anna, bo, board)
        XCTAssertEqual(hub.channels(topic: boardTopic(board, 1)).count, 2)
        XCTAssertTrue(bo.account.shared.isReadOnly(board))
        // Removed: the rotation leaves Bo out and the board goes from the device.
        try await server.as("anna").removeMember(board, "bo")
        hub.deny = { user, topic in user == "bo" && topic == boardTopic(board, 2) }
        hub.serverSend(topic: boardTopic(board, 1), event: "rotate", payload: ["v": 1, "epoch": 2])
        await settle(hub, anna, bo, board)
        XCTAssertFalse(bo.account.live.joined(board))
        XCTAssertEqual(bo.notices, [.accessLost(board)])
        XCTAssertTrue(anna.account.live.joined(board))
    }

    func testAKickMakesTheMemberAskTheServer() async throws {
        let (server, hub, anna, bo, board) = try await pair()
        let asked = server.calls.filter { $0 == "boardAccess" }.count
        hub.serverSend(topic: boardTopic(board, 0), event: "kick", payload: ["v": 1, "userId": "bo", "reason": "role"])
        await settle(hub, anna, bo, board)
        XCTAssertGreaterThan(server.calls.filter { $0 == "boardAccess" }.count, asked)
    }

    func testAnUnsharedBoardOpensNoChannel() async throws {
        let server = FakeRemote()
        let hub = FakeRealtimeHub()
        let anna = await ShareDevice(server, user: "anna", hub: hub)
        let board = anna.account.library.create(.canvas, "Mine", nil)
        await anna.settle()
        try await anna.open(board)
        await hub.settle()
        XCTAssertTrue(hub.channels(topic: boardTopic(board, 0)).isEmpty)
    }

    func testPatchDecisionsAndThrottle() {
        XCTAssertEqual(patchDecision(seq: 3, rowSeq: 3, hasBody: true, decodes: true), .ignore)
        XCTAssertEqual(patchDecision(seq: 4, rowSeq: 3, hasBody: true, decodes: true), .merge)
        XCTAssertEqual(patchDecision(seq: 4, rowSeq: 3, hasBody: false, decodes: false), .catchUp)
        XCTAssertEqual(patchDecision(seq: 4, rowSeq: 3, hasBody: true, decodes: false), .catchUp)
        XCTAssertEqual(patchDecision(seq: 6, rowSeq: 3, hasBody: true, decodes: true), .catchUp)
        var throttle = PatchThrottle(minMs: 2000, maxBody: 4)
        XCTAssertEqual(throttle.stored(seq: 1, body: "abc", now: 0), PatchBroadcast(seq: 1, body: "abc"))
        XCTAssertNil(throttle.stored(seq: 2, body: "abc", now: 500))
        XCTAssertEqual(throttle.due, 2000)
        XCTAssertNil(throttle.flush(now: 1999))
        XCTAssertEqual(throttle.flush(now: 2000), PatchBroadcast(seq: 2, body: "abc"))
        XCTAssertNil(throttle.stored(seq: 3, body: "abc", now: 2100))
        XCTAssertNil(throttle.stored(seq: 4, body: "abc", now: 2200))
        XCTAssertEqual(throttle.flush(now: 4000), PatchBroadcast(seq: 4, body: nil))
        XCTAssertEqual(throttle.stored(seq: 5, body: "too long", now: 9000), PatchBroadcast(seq: 5, body: nil))
    }

    // ── Presence (collaboration §4.6, §6.1, §6.2) ──

    /// Short throttles, so the tests need not wait seconds.
    private func quick(_ device: ShareDevice) {
        device.account.sharingConfig.tuning.presenceMinMs = 20
    }

    func testEachSeesTheOtherWithTheirNameAndTheOutboxGoesFaster() async throws {
        let (_, _, anna, bo, board) = try await pair()
        let seen = anna.account.live.others(board)
        XCTAssertEqual(seen.map(\.userId), ["bo"])
        XCTAssertEqual(seen.first?.displayName, "Bo")
        XCTAssertEqual(seen.first?.role, .editor)
        XCTAssertEqual(bo.account.live.others(board).map(\.userId), ["anna"])
        XCTAssertEqual(avatarStack(anna.account.live.others(board), selfUserId: "anna").shown.map(\.userId), ["bo"])
        XCTAssertTrue(anna.account.live.othersPresent(board))
        XCTAssertEqual(anna.account.boards.uploadDelay?(board), anna.account.sharingConfig.tuning.liveUploadMs)
    }

    func testTypingInABoxLocksItForTheOther() async throws {
        let (_, hub, anna, bo, board) = try await pair(configure: quick)
        try await Task.sleep(nanoseconds: 60_000_000)
        bo.account.live.setLocal(tool: "text", editingTextId: "t1")
        try await Task.sleep(nanoseconds: 60_000_000)
        await settle(hub, anna, bo, board)
        XCTAssertEqual(anna.account.live.textLock(board, "t1")?.userId, "bo")
        XCTAssertNil(anna.account.live.textLock(board, "t2"))
        XCTAssertNil(bo.account.live.textLock(board, "t1"), "one's own box is not locked")
        bo.account.live.setLocal(tool: "text", editingTextId: nil)
        try await Task.sleep(nanoseconds: 60_000_000)
        await settle(hub, anna, bo, board)
        XCTAssertNil(anna.account.live.textLock(board, "t1"))
    }

    func testPastTheLiveEditorLimitTheLaterEditorWatches() async throws {
        let (_, _, anna, bo, board) = try await pair { $0.account.sharingConfig.shareMaxLiveEditors = 1 }
        XCTAssertFalse(anna.account.live.overLimit(board), "the owner always edits")
        XCTAssertTrue(bo.account.live.overLimit(board))
        XCTAssertTrue(bo.account.isReadOnlyBoard(board))
        XCTAssertEqual(bo.account.live.editors(board), 1)
    }

    func testACursorReachesTheOtherWithTheSendersKey() async throws {
        let (_, hub, anna, bo, board) = try await pair()
        bo.account.live.camera(board, view: BoardView(x: 0, y: 0, w: 800, h: 600))
        bo.account.live.pointer(board, screen: (x: 100, y: 100), board: (x: 50, y: 60), tip: nil)
        await settle(hub, anna, bo, board)
        let sent = hub.sent.filter { $0.event == "cursor" }
        XCTAssertFalse(sent.isEmpty)
        XCTAssertEqual(sent.last?.payload["key"] as? String, bo.account.live.selfKey)
        let cursors = anna.account.live.cursors(board)
        XCTAssertEqual(cursors.map(\.entry.userId), ["bo"])
        XCTAssertEqual(anna.account.live.viewOf(board, userId: "bo"), BoardView(x: 0, y: 0, w: 800, h: 600))
        XCTAssertLessThanOrEqual(sent.count, 2, "at most 2 Hz: one at once, the next waits")
    }

    // ── Live strokes (collaboration §4.3 `live`, §6.3) ──

    private func drawing(_ id: String, _ n: Int, x: Double = 0) -> Stroke {
        Stroke(
            color: "#00ff00", geometry: .freehand(points: (0..<n).map { Point(x: x + Double($0) * 4, y: Double($0) * 2) }), id: id, width: 3, precision: 3
        )
    }

    /// Bo's ghost of Anna's stroke, drawn as late as it can be without timing out.
    private func ghostStrokes(_ device: ShareDevice, _ board: String) -> [Stroke] {
        device.account.live.tickGhosts(board, now: device.account.live.now() + 1000).strokes
    }

    func testAGhostAppearsBeforeTheCommitAndTheStrokeReplacesIt() async throws {
        let (_, hub, anna, bo, board) = try await pair()
        let id = hexId(0xa1)
        anna.account.live.strokeChanged(board, drawing(id, 3))
        anna.account.live.strokeChanged(board, drawing(id, 6))
        anna.account.live.fireLiveNow()
        await settle(hub, anna, bo, board)
        let live = hub.sent.filter { $0.event == "live" }
        XCTAssertEqual(live.count, 1)
        XCTAssertEqual(live.first?.payload["key"] as? String, anna.account.live.selfKey)
        XCTAssertEqual(live.first?.payload["n"] as? Int, 0)
        XCTAssertEqual(bo.account.live.ghosts(board).map(\.id), [id], "a ghost before the commit")
        XCTAssertEqual(ghostStrokes(bo, board).first?.color, "#00ff00")
        XCTAssertTrue(bo.board.strokes.isEmpty, "a ghost is never a board item")

        // The commit: the end batch, then the patch merges and replaces the ghost.
        await anna.edit(board) { $0.strokes.append(self.drawing(id, 6)) }
        anna.account.live.strokeEnded(board, committed: true)
        await settle(hub, anna, bo, board)
        XCTAssertEqual(hub.sent.last { $0.event == "live" }?.payload["end"] as? String, "commit")
        XCTAssertEqual(bo.board.strokes.map(\.id), [id])
        XCTAssertTrue(bo.account.live.ghosts(board).isEmpty, "the merged record replaces the ghost")
        XCTAssertTrue(ghostStrokes(bo, board).isEmpty, "no second copy")
    }

    func testAnAbandonedStrokeLeavesNoGhost() async throws {
        let (_, hub, anna, bo, board) = try await pair()
        let id = hexId(0xa2)
        anna.account.live.strokeChanged(board, drawing(id, 4))
        anna.account.live.fireLiveNow()
        await settle(hub, anna, bo, board)
        XCTAssertEqual(bo.account.live.ghosts(board).count, 1)
        anna.account.live.strokeEnded(board, committed: false)
        await settle(hub, anna, bo, board)
        let end = try XCTUnwrap(hub.sent.last { $0.event == "live" })
        XCTAssertEqual(end.payload["end"] as? String, "abandon")
        XCTAssertEqual((end.payload["points"] as? [Any])?.count, 0)
        XCTAssertTrue(bo.account.live.ghosts(board).isEmpty)
        XCTAssertTrue(bo.board.strokes.isEmpty)
    }

    func testAShortStrokeSendsOnlyThePatch() async throws {
        let (_, hub, anna, bo, board) = try await pair()
        let id = hexId(0xa3)
        anna.account.live.strokeChanged(board, drawing(id, 2))
        anna.account.live.strokeEnded(board, committed: true)
        await settle(hub, anna, bo, board)
        XCTAssertTrue(hub.sent.filter { $0.event == "live" }.isEmpty)
        XCTAssertTrue(bo.account.live.ghosts(board).isEmpty)
    }

    func testAnEmptyBucketKeepsThePointsAndWhileDrawingNoCursorGoes() async throws {
        let (_, hub, anna, bo, board) = try await pair()
        let id = hexId(0xa4)
        anna.account.live.camera(board, view: BoardView(x: 0, y: 0, w: 800, h: 600))
        await settle(hub, anna, bo, board)
        let cursorsBefore = hub.sent.filter { $0.event == "cursor" }.count
        hub.refuse = { _, event in event == "live" }
        anna.account.live.strokeChanged(board, drawing(id, 3))
        anna.account.live.pointer(board, screen: (x: 300, y: 300), board: (x: 150, y: 150), tip: nil)
        anna.account.live.fireLiveNow()
        await settle(hub, anna, bo, board)
        XCTAssertTrue(hub.sent.filter { $0.event == "live" }.isEmpty)
        XCTAssertEqual(hub.sent.filter { $0.event == "cursor" }.count, cursorsBefore, "the cursor rides in `live`")
        hub.refuse = { _, _ in false }
        anna.account.live.strokeChanged(board, drawing(id, 5))
        anna.account.live.fireLiveNow()
        await settle(hub, anna, bo, board)
        let batch = try XCTUnwrap(hub.sent.last { $0.event == "live" })
        XCTAssertEqual((batch.payload["points"] as? [Any])?.count, 5, "the kept points go with the next batch")
        XCTAssertEqual(batch.payload["n"] as? Int, 0)
        XCTAssertNotNil(bo.account.live.cursors(board).first { $0.entry.userId == "anna" }, "Bo sees Anna's arrow at the tip")
    }

    func testLiveStrokesOffSendsNoBatches() async throws {
        let (_, hub, anna, bo, board) = try await pair { $0.account.sharingConfig.tuning.liveStrokes = false }
        anna.account.live.strokeChanged(board, drawing(hexId(0xa5), 4))
        anna.account.live.fireLiveNow()
        await settle(hub, anna, bo, board)
        XCTAssertTrue(hub.sent.filter { $0.event == "live" }.isEmpty)
        XCTAssertTrue(anna.account.live.joined(board), "live_enabled stays the channel's switch")
    }

    func testNoGhostFromSomeoneOutsidePresence() async throws {
        let (_, hub, anna, bo, board) = try await pair()
        let payload = LiveMessage(
            key: "eve:0000000000000001", id: hexId(0xa6), n: 0, t0: 0, style: LiveStyle(brush: .pen, color: "#fff", opacity: 1, width: 2),
            shape: nil, points: [LivePoint(x: 1, y: 1, t: 0)], tip: nil, end: .none
        ).payload
        hub.serverSend(topic: boardTopic(board, 0), event: "live", payload: payload)
        await settle(hub, anna, bo, board)
        XCTAssertTrue(bo.account.live.ghosts(board).isEmpty)
    }
}
