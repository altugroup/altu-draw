// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import Foundation
import XCTest
@testable import CanvasStore

/// The hand-written Phoenix client against the real local Supabase Realtime
/// (collaboration §4.1–§4.3, §4.7): join a private board channel with a
/// user's JWT, broadcast and receive, the heartbeat's reply, a stranger
/// refused, and `rotate` sent by the database on the old topic. Skipped when
/// the local stack (`pnpm db:start`, http://127.0.0.1:44321) is not
/// reachable or has no Realtime. Local only: it never talks to another server.
@MainActor
final class RealtimeLocalTests: XCTestCase {
    private static let base = URL(string: "http://127.0.0.1:44321")!
    /// The Supabase CLI's public demo keys, the same on every machine (ios/Config.xcconfig).
    private static let anon =
        "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZS1kZW1vIiwicm9sZSI6ImFub24iLCJleHAiOjE5ODM4MTI5OTZ9.CRXP1A7WOeoJeXxjNni43kdQwgnWNReilDMblYTn_I0"
    private static let service =
        "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZS1kZW1vIiwicm9sZSI6InNlcnZpY2Vfcm9sZSIsImV4cCI6MTk4MzgxMjk5Nn0.EGIM96RAZx35lJzdJsyH-qQwv8Hdp7fsn3W0YpN81IU"

    private struct User {
        let id: String
        let email: String
        let token: String
        let remote: SupabaseRemote
    }

    /// The socket of the transport, keeping every frame the server sent.
    private final class Recorder: WebSocketConnection {
        var onText: ((String) -> Void)?
        var onClose: ((Error?) -> Void)?
        var received: [[String: Any]] = []
        private let inner: URLSessionWebSocket

        init(url: URL) {
            inner = URLSessionWebSocket(url: url)
            inner.onText = { [weak self] text in
                if let data = text.data(using: .utf8), let frame = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    self?.received.append(frame)
                }
                self?.onText?(text)
            }
            inner.onClose = { [weak self] in self?.onClose?($0) }
        }

        func connect() { inner.connect() }
        func send(_ text: String) { inner.send(text) }
        func close() { inner.close() }
    }

    // ── The local stack, by plain HTTP ──────────────────────────────────

    private func http(_ method: String, _ path: String, key: String, token: String? = nil, body: Any? = nil) async throws -> (Int, Any?) {
        var request = URLRequest(url: URL(string: path, relativeTo: Self.base)!)
        request.httpMethod = method
        request.timeoutInterval = 5
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(token ?? key)", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]))
    }

    private func reachable() async throws {
        guard let (status, _) = try? await http("GET", "/auth/v1/health", key: Self.anon), status == 200 else {
            throw XCTSkip("the local Supabase stack is not running at \(Self.base)")
        }
        guard let (realtime, _) = try? await http("GET", "/realtime/v1/api/ping", key: Self.anon), realtime != 0, realtime != 502, realtime != 503
        else { throw XCTSkip("the local stack has no Realtime") }
        // Other suites on the shared local stack turn sharing on and off.
        let (_, config) = try await http("GET", "/rest/v1/app_config?select=sharing_enabled", key: Self.service)
        guard ((config as? [[String: Any]])?.first?["sharing_enabled"] as? Bool) == true else {
            throw XCTSkip("sharing is off on the local stack (app_config.sharing_enabled)")
        }
    }

    private func user(_ name: String) async throws -> User {
        let email = "rt-\(name)-\(UUID().uuidString.prefix(8).lowercased())@example.com"
        let password = "rt-\(UUID().uuidString)"
        let (created, made) = try await http(
            "POST", "/auth/v1/admin/users", key: Self.service, body: ["email": email, "password": password, "email_confirm": true]
        )
        guard created == 200, let id = (made as? [String: Any])?["id"] as? String else {
            throw XCTSkip("the local stack refused the demo service key (\(created))")
        }
        let (_, session) = try await http("POST", "/auth/v1/token?grant_type=password", key: Self.anon, body: ["email": email, "password": password])
        let token = try XCTUnwrap((session as? [String: Any])?["access_token"] as? String)
        let remote = SupabaseRemote(url: Self.base, anonKey: Self.anon, transport: URLSessionTransport()) { token }
        return User(id: id, email: email, token: token, remote: remote)
    }

    private func transport(_ user: User) -> (PhoenixRealtime, () -> [Recorder]) {
        var sockets: [Recorder] = []
        let token = user.token
        let transport = PhoenixRealtime(url: Self.base, apiKey: Self.anon, token: { token }) { url in
            let socket = Recorder(url: url)
            sockets.append(socket)
            return socket
        }
        return (transport, { sockets })
    }

    private func until(_ what: String, timeout: Double = 8, _ condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > end {
                XCTFail("timed out waiting for \(what)")
                throw CancellationError()
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    private final class Inbox {
        var messages: [(event: String, payload: [String: Any])] = []
        var states: [ChannelState] = []
    }

    private func join(_ transport: PhoenixRealtime, _ topic: String, _ key: String, _ inbox: Inbox) -> BoardChannel {
        transport.join(topic: topic, presenceKey: key, presence: nil, handlers: ChannelHandlers(
            onMessage: { inbox.messages.append(($0, $1)) }, onState: { inbox.states.append($0) }
        ))
    }

    // ── The test ────────────────────────────────────────────────────────

    /// Presence (§4.6) and `cursor` (§4.3) through the real Realtime: each
    /// member sees the other's entry from the join, a `track` changes it, and
    /// a cursor with the sender's key reaches the other member.
    func testPresenceAndCursorsOnTheLocalStack() async throws {
        try await reachable()
        let anna = try await user("anna")
        let bo = try await user("bo")
        try await anna.remote.saveProfile(Profile(displayName: "Anna", colour: 2))
        try await bo.remote.saveProfile(Profile(displayName: "Bo", colour: 1))
        let board = createId()
        let now = isoString()
        try await anna.remote.insertNode(NodeRow(
            created_at: now, deleted: false, id: board, kind: .canvas, name: "Presence", parent_id: nil, sort_order: 0, updated_at: now
        ))
        _ = try await anna.remote.inviteToNode(board, bo.email, .editor)
        let access = try await bo.remote.boardAccess(board)
        let epoch = try XCTUnwrap(access.epoch)
        let topic = boardTopic(board, epoch)
        let annaEntry = PresenceEntry(userId: anna.id, deviceId: "a", displayName: "Anna", colourIndex: 2, role: .owner, since: 1)
        var boEntry = PresenceEntry(userId: bo.id, deviceId: "b", displayName: "Bo", colourIndex: 1, role: .editor, since: 2)
        let (annaLive, _) = transport(anna)
        let (boLive, _) = transport(bo)
        var annaSees: [PresenceEntry] = [], boSees: [PresenceEntry] = []
        let annaInbox = Inbox()
        let annaChannel = annaLive.join(topic: topic, presenceKey: annaEntry.key, presence: annaEntry.json, handlers: ChannelHandlers(
            onMessage: { annaInbox.messages.append(($0, $1)) }, onPresence: { annaSees = $0.compactMap(PresenceEntry.init(json:)) }
        ))
        let boChannel = boLive.join(topic: topic, presenceKey: boEntry.key, presence: boEntry.json, handlers: ChannelHandlers(
            onMessage: { _, _ in }, onPresence: { boSees = $0.compactMap(PresenceEntry.init(json:)) }
        ))
        try await until("both joined") { annaChannel.state == .joined && boChannel.state == .joined }
        try await until("each sees the other") { annaSees.map(\.userId) == [bo.id] && boSees.map(\.userId) == [anna.id] }
        XCTAssertEqual(annaSees.first?.displayName, "Bo")
        XCTAssertEqual(boSees.first?.role, .owner)

        // Bo starts typing in a box: Anna sees the soft lock.
        boEntry.editingTextId = "t1"
        boChannel.track(boEntry.json)
        try await until("the lock arrives") { softLock(annaSees, textId: "t1", selfKey: annaEntry.key)?.userId == bo.id }

        // A cursor with Bo's key.
        let message = CursorMessage(key: boEntry.key, x: 10, y: 20, tip: nil, view: BoardView(x: 0, y: 0, w: 800, h: 600))
        boChannel.send("cursor", message.payload)
        try await until("Anna receives the cursor") { annaInbox.messages.contains { $0.event == "cursor" } }
        let received = try XCTUnwrap(annaInbox.messages.first { $0.event == "cursor" }.flatMap { CursorMessage(payload: $0.payload) })
        XCTAssertEqual(received.key, boEntry.key)
        XCTAssertEqual(received.view, message.view)

        // Bo leaves: Anna's presence empties.
        boChannel.leave()
        try await until("Bo is gone") { annaSees.isEmpty }
        annaChannel.leave()
    }


    func testPrivateBoardChannelOnTheLocalStack() async throws {
        try await reachable()
        let anna = try await user("anna")
        let bo = try await user("bo")
        let eve = try await user("eve")
        try await anna.remote.saveProfile(Profile(displayName: "Anna", colour: 2))
        try await bo.remote.saveProfile(Profile(displayName: "Bo", colour: 1))
        let board = createId()
        let now = isoString()
        try await anna.remote.insertNode(NodeRow(
            created_at: now, deleted: false, id: board, kind: .canvas, name: "Live", parent_id: nil, sort_order: 0, updated_at: now
        ))
        _ = try await anna.remote.inviteToNode(board, bo.email, .editor)
        let access = try await bo.remote.boardAccess(board)
        XCTAssertEqual(access.role, .editor)
        let epoch = try XCTUnwrap(access.epoch)
        let topic = boardTopic(board, epoch)

        // Both members join; a stranger is refused.
        let (annaLive, annaSockets) = transport(anna)
        let (boLive, _) = transport(bo)
        let (eveLive, _) = transport(eve)
        let annaInbox = Inbox(), boInbox = Inbox(), eveInbox = Inbox()
        let annaChannel = join(annaLive, topic, "\(anna.id):a", annaInbox)
        let boChannel = join(boLive, topic, "\(bo.id):b", boInbox)
        _ = join(eveLive, topic, "\(eve.id):e", eveInbox)
        try await until("both joined") { annaChannel.state == .joined && boChannel.state == .joined }
        try await until("the stranger refused") { eveInbox.states.contains(.denied) || eveInbox.states.contains(.closed) }
        XCTAssertFalse(eveInbox.states.contains(.joined))

        // A broadcast reaches the other member, not the sender (self: false).
        annaChannel.send("patch", PatchBroadcast(seq: 1, body: nil).payload)
        try await until("Bo receives the patch") { boInbox.messages.contains { $0.event == "patch" } }
        let patch = try XCTUnwrap(boInbox.messages.first { $0.event == "patch" })
        XCTAssertEqual(patch.payload["seq"] as? Int, 1)
        XCTAssertEqual(patch.payload["v"] as? Int, 1)
        XCTAssertFalse(annaInbox.messages.contains { $0.event == "patch" })

        // The heartbeat is answered on the phoenix topic.
        annaLive.reconnectNow()
        try await until("the heartbeat's reply") {
            annaSockets().last?.received.contains { ($0["topic"] as? String) == "phoenix" && ($0["event"] as? String) == "phx_reply" } == true
        }
        XCTAssertEqual(annaChannel.state, .joined)

        // Lowering Bo to viewer rotates the epoch: `rotate` arrives on the old topic.
        try await anna.remote.setMemberRole(board, bo.id, .viewer)
        try await until("rotate on the old topic") { boInbox.messages.contains { $0.event == "rotate" } }
        let rotate = try XCTUnwrap(boInbox.messages.first { $0.event == "rotate" })
        XCTAssertEqual(rotate.payload["v"] as? Int, 1)
        XCTAssertEqual((rotate.payload["epoch"] as? NSNumber)?.intValue, epoch + 1)

        // On the new topic, a viewer may join but cannot broadcast.
        let next = boardTopic(board, epoch + 1)
        annaChannel.leave()
        boChannel.leave()
        let annaNext = Inbox(), boNext = Inbox()
        let annaChannel2 = join(annaLive, next, "\(anna.id):a", annaNext)
        let boChannel2 = join(boLive, next, "\(bo.id):b", boNext)
        try await until("both joined the new epoch") { annaChannel2.state == .joined && boChannel2.state == .joined }
        boChannel2.send("patch", PatchBroadcast(seq: 2, body: nil).payload)
        annaChannel2.send("patch", PatchBroadcast(seq: 3, body: nil).payload)
        try await until("Bo receives Anna's patch") { boNext.messages.contains { $0.event == "patch" } }
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertFalse(annaNext.messages.contains { ($0.payload["seq"] as? Int) == 2 }, "a viewer's broadcast must not arrive")
        annaChannel2.leave()
        boChannel2.leave()
    }

    /// Anna's and Bo's stores on one shared board, both joined through local Realtime.
    @MainActor private final class LocalPair {
        let anna: Account
        let bo: Account
        let board: String
        var annaBoard = Board()
        var boBoard = Board()
        private var cleanup: [() -> Void] = []

        init(anna: Account, bo: Account, board: String) {
            self.anna = anna
            self.bo = bo
            self.board = board
        }

        func open() async throws {
            let annaOpened = anna.boards.open(board)
            annaBoard = try await annaOpened.board.value
            let annaDetach = anna.boards.attach(board, ActiveBoardHandlers(
                applyRemote: { [unowned self] apply in self.annaBoard = apply(self.annaBoard, true) }, getBoard: { [unowned self] in self.annaBoard }
            ))
            let boOpened = bo.boards.open(board)
            boBoard = try await boOpened.board.value
            let boDetach = bo.boards.attach(board, ActiveBoardHandlers(
                applyRemote: { [unowned self] apply in self.boBoard = apply(self.boBoard, true) }, getBoard: { [unowned self] in self.boBoard }
            ))
            anna.live.open(board)
            bo.live.open(board)
            cleanup = [annaDetach, boDetach, annaOpened.release, boOpened.release]
        }

        /// Anna stores a stroke and sends it.
        func annaCommits(_ stroke: Stroke) async {
            annaBoard.strokes.append(stroke)
            anna.boards.commitLocal(board, annaBoard)
            await anna.boards.saveNow().value
            await anna.outbox.flush()
        }

        func close() {
            anna.live.closeAll()
            bo.live.closeAll()
            cleanup.forEach { $0() }
            anna.dispose()
            bo.dispose()
        }
    }

    private func localPair() async throws -> LocalPair {
        try await reachable()
        let anna = try await user("anna")
        let bo = try await user("bo")
        try await anna.remote.saveProfile(Profile(displayName: "Anna", colour: 2))
        func device(_ user: User) async -> Account {
            let queue = DbQueue(MemoryDb())
            let id = await acquireDeviceId(queue)
            let token = user.token
            let live = PhoenixRealtime(url: Self.base, apiKey: Self.anon, token: { token })
            let account = Account(
                user: SessionUser(email: user.email, id: user.id), db: queue, remote: user.remote, device: id, onChange: {}, realtime: live
            )
            await account.load()
            return account
        }
        let annaAccount = await device(anna)
        let boAccount = await device(bo)
        let board = annaAccount.library.create(.canvas, "Live", nil)
        await annaAccount.library.lastCommit?.value
        await annaAccount.outbox.flush()
        _ = try await anna.remote.inviteToNode(board, bo.email, .editor)
        await annaAccount.sync(.front)
        await boAccount.sync(.front)
        let pair = LocalPair(anna: annaAccount, bo: boAccount, board: board)
        try await pair.open()
        try await until("both joined") { annaAccount.live.joined(board) && boAccount.live.joined(board) }
        return pair
    }

    /// Two accounts' stores end to end: Anna's saved stroke reaches Bo's open
    /// board through the channel, without Bo asking the server.
    func testAStoredPatchReachesTheOtherAccountThroughLocalRealtime() async throws {
        let pair = try await localPair()
        defer { pair.close() }
        let id = hexId(Int.random(in: 1...0xffffff))
        await pair.annaCommits(stroke(id))
        try await until("Bo's board has Anna's stroke") { pair.boBoard.strokes.contains { $0.id == id } }
    }

    /// Phase 3 (§4.3 `live`, §6.3): Anna's stroke in progress reaches Bo as
    /// a `live` batch and shows as a ghost; once stored, the merged stroke
    /// replaces the ghost (one copy, no ghost left).
    func testALiveBatchArrivesAndTheGhostTurnsIntoTheStroke() async throws {
        let pair = try await localPair()
        defer { pair.close() }
        let board = pair.board
        try await until("each sees the other in presence", timeout: 10) {
            pair.anna.live.othersPresent(board) && !pair.bo.live.others(board).isEmpty
        }
        let id = hexId(Int.random(in: 1...0xffffff))
        func drawing(_ n: Int) -> Stroke {
            Stroke(color: "#33ccff", geometry: .freehand(points: (0..<n).map { Point(x: Double($0) * 5, y: Double($0) * 3) }), id: id, width: 3, precision: 3)
        }
        pair.anna.live.strokeChanged(board, drawing(2))
        pair.anna.live.strokeChanged(board, drawing(5))
        pair.anna.live.fireLiveNow()
        try await until("Bo has Anna's ghost") { pair.bo.live.ghosts(board).contains { $0.id == id && $0.points.count == 5 } }
        let shown = pair.bo.live.tickGhosts(board, now: pair.bo.live.now() + 1000).strokes
        XCTAssertEqual(shown.map(\.id), [id])
        XCTAssertFalse(pair.boBoard.strokes.contains { $0.id == id }, "a ghost is not a board item")

        await pair.annaCommits(drawing(5))
        pair.anna.live.strokeEnded(board, committed: true)
        try await until("the stroke merged on Bo's board", timeout: 10) { pair.boBoard.strokes.contains { $0.id == id } }
        XCTAssertTrue(pair.bo.live.ghosts(board).isEmpty, "the merged record replaced the ghost")
        XCTAssertEqual(pair.boBoard.strokes.filter { $0.id == id }.count, 1)
    }

    /// Phase 4 (§7.1–§7.4) on the board topic: Anna's "Bring everyone to
    /// me" makes Bo follow her, her laser reaches Bo as a trail and her ping
    /// as a ring.
    func testSummonLaserAndPingThroughLocalRealtime() async throws {
        let pair = try await localPair()
        defer { pair.close() }
        let board = pair.board
        try await until("each sees the other in presence", timeout: 10) {
            pair.anna.live.othersPresent(board) && !pair.bo.live.others(board).isEmpty
        }
        var events: [FollowEvent] = []
        pair.bo.live.onFollow = { events.append($0) }
        XCTAssertTrue(pair.anna.live.summon(board, view: BoardView(x: 0, y: 0, w: 1000, h: 800)))
        try await until("Bo follows Anna") { pair.bo.live.following == pair.anna.live.selfKey }
        guard case .started(let key, _, let summoned, let view)? = events.first else { return XCTFail("no follow event") }
        XCTAssertEqual(key, pair.anna.live.selfKey)
        XCTAssertTrue(summoned)
        XCTAssertEqual(view, BoardView(x: 0, y: 0, w: 1000, h: 800))

        let live: LiveSync = pair.anna.live
        live.laserPress(board, board: Point(x: 1, y: 1), screen: Point(x: 10, y: 10))
        live.laserMove(board, board: Point(x: 5, y: 5), screen: Point(x: 50, y: 50))
        live.laserMove(board, board: Point(x: 9, y: 9), screen: Point(x: 90, y: 90))
        live.laserRelease(board)
        try await until("Bo sees the trail") { !pair.bo.live.teaching(board, now: pair.bo.live.now() + 100).lasers.isEmpty }

        live.laserPress(board, board: Point(x: 40, y: 50), screen: Point(x: 100, y: 100))
        live.firePingNow()
        live.laserRelease(board)
        try await until("Bo sees the ring") { pair.bo.live.teaching(board, now: pair.bo.live.now()).pings.contains { $0.x == 40 } }
    }

    /// Phase 4 (§7.5): a viewer's reaction goes on `board:<id>:<epoch>:audience`.
    /// Skipped until the local stack has the audience topic's policies.
    func testAViewersReactionCrossesTheAudienceTopic() async throws {
        try await reachable()
        let anna = try await user("anna")
        let bo = try await user("bo")
        try await anna.remote.saveProfile(Profile(displayName: "Anna", colour: 2))
        try await bo.remote.saveProfile(Profile(displayName: "Bo", colour: 1))
        let board = createId()
        let now = isoString()
        try await anna.remote.insertNode(NodeRow(
            created_at: now, deleted: false, id: board, kind: .canvas, name: "Audience", parent_id: nil, sort_order: 0, updated_at: now
        ))
        _ = try await anna.remote.inviteToNode(board, bo.email, .viewer)
        let access = try await bo.remote.boardAccess(board)
        let epoch = try XCTUnwrap(access.epoch)
        let topic = audienceTopic(board, epoch)
        let (annaLive, _) = transport(anna)
        let (boLive, _) = transport(bo)
        let annaInbox = Inbox(), boInbox = Inbox()
        let annaChannel = join(annaLive, topic, "", annaInbox)
        let boChannel = join(boLive, topic, "", boInbox)
        let end = Date().addingTimeInterval(8)
        while (annaChannel.state != .joined || boChannel.state != .joined) && Date() < end {
            if annaChannel.state == .denied || boChannel.state == .denied { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        guard annaChannel.state == .joined, boChannel.state == .joined else {
            annaChannel.leave()
            boChannel.leave()
            throw XCTSkip("the local stack has no audience-topic policies yet (\(annaChannel.state), \(boChannel.state))")
        }
        XCTAssertTrue(boChannel.send("react", ReactMessage(key: "\(bo.id):b", reaction: .hand).payload))
        try await until("Anna receives the reaction") { annaInbox.messages.contains { $0.event == "react" } }
        let received = try XCTUnwrap(annaInbox.messages.first { $0.event == "react" }.flatMap { ReactMessage(payload: $0.payload) })
        XCTAssertEqual(received.reaction, .hand)
        // A stranger cannot join it.
        let eve = try await user("eve")
        let (eveLive, _) = transport(eve)
        let eveInbox = Inbox()
        let eveChannel = join(eveLive, topic, "", eveInbox)
        try await until("the stranger is refused") { eveChannel.state == .denied }
        annaChannel.leave()
        boChannel.leave()
    }
}
