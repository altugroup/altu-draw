// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import XCTest
@testable import CanvasStore

private func json(_ text: String) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
}

private func same(_ a: Any?, _ b: Any) -> Bool {
    guard let a else { return false }
    return NSDictionary(dictionary: ["x": a]).isEqual(to: ["x": b])
}

private let BOARD = "3f2e8a10-1b2c-4d5e-8f90-a1b2c3d4e5f6"

/// Frames, topics and the token bucket: the pure parts of Realtime.swift.
/// Frames are written from realtime-js 2.x with `vsn: "1.0.0"` (whose
/// encoder is `JSON.stringify({topic, event, payload, ref, join_ref})`) and
/// the Realtime server's replies.
final class RealtimeFrameTests: XCTestCase {
    // ── Frames out ──

    func testJoinFrame() {
        let frame = PhoenixFrame.join(topic: boardTopic(BOARD, 7), presenceKey: "u1:d1", accessToken: "jwt", ref: "1")
        let object = json(frame.encode())
        XCTAssertEqual(Set(object.keys), ["topic", "event", "payload", "ref", "join_ref"])
        XCTAssertEqual(object["topic"] as? String, "realtime:board:\(BOARD):7")
        XCTAssertEqual(object["event"] as? String, "phx_join")
        XCTAssertEqual(object["ref"] as? String, "1")
        XCTAssertEqual(object["join_ref"] as? String, "1")
        let expected: [String: Any] = [
            "config": [
                "broadcast": ["ack": false, "self": false],
                "presence": ["key": "u1:d1", "enabled": true],
                "postgres_changes": [Any](),
                "private": true,
            ],
            "access_token": "jwt",
        ]
        XCTAssertTrue(same(object["payload"], expected), "\(object)")
        // Booleans stay booleans on the wire.
        XCTAssertTrue(frame.encode().contains("\"private\":true"))
        XCTAssertTrue(frame.encode().contains("\"self\":false"))
        XCTAssertEqual(PhoenixFrame.decode(frame.encode()), frame)
    }

    func testHeartbeatFrame() {
        let text = PhoenixFrame.heartbeat(ref: "5").encode()
        XCTAssertEqual(text, #"{"event":"heartbeat","join_ref":null,"payload":{},"ref":"5","topic":"phoenix"}"#)
    }

    func testBroadcastOut() {
        let frame = PhoenixFrame.broadcast(topic: "board:\(BOARD):0", event: "patch", payload: ["v": 1, "seq": 12], ref: "9", joinRef: "3")
        let object = json(frame.encode())
        XCTAssertEqual(object["event"] as? String, "broadcast")
        XCTAssertEqual(object["join_ref"] as? String, "3")
        XCTAssertTrue(same(object["payload"], ["type": "broadcast", "event": "patch", "payload": ["v": 1, "seq": 12]]))
    }

    func testPresenceTrackAndAccessTokenAndLeave() {
        let track = json(PhoenixFrame.presenceTrack(topic: "board:\(BOARD):0", presence: ["v": 1, "userId": "u"], ref: "4", joinRef: "1").encode())
        XCTAssertEqual(track["event"] as? String, "presence")
        XCTAssertTrue(same(track["payload"], ["type": "presence", "event": "track", "payload": ["v": 1, "userId": "u"]]))

        let token = json(PhoenixFrame.accessToken(topic: "board:\(BOARD):0", token: "new", ref: "6", joinRef: "1").encode())
        XCTAssertEqual(token["event"] as? String, "access_token")
        XCTAssertEqual(token["topic"] as? String, "realtime:board:\(BOARD):0")
        XCTAssertTrue(same(token["payload"], ["access_token": "new"]))

        let leave = json(PhoenixFrame.leave(topic: "board:\(BOARD):0", ref: "7", joinRef: "1").encode())
        XCTAssertEqual(leave["event"] as? String, "phx_leave")
        XCTAssertEqual(leave["join_ref"] as? String, "1")
    }

    // ── Frames in ──

    func testReplyOkAndError() {
        let ok = PhoenixFrame.decode(#"{"event":"phx_reply","payload":{"response":{"postgres_changes":[]},"status":"ok"},"ref":"1","topic":"realtime:board:x:0","join_ref":"1"}"#)!
        XCTAssertEqual(ok.replyStatus, "ok")
        XCTAssertEqual(ok.channelTopic, "board:x:0")
        XCTAssertFalse(ok.isAuthorisationError)

        let denied = PhoenixFrame.decode(#"{"event":"phx_reply","payload":{"response":{"reason":"Unauthorized: You do not have permissions to read from this Channel topic: board:x:0"},"status":"error"},"ref":"1","topic":"realtime:board:x:0","join_ref":"1"}"#)!
        XCTAssertEqual(denied.replyStatus, "error")
        XCTAssertTrue(denied.isAuthorisationError)

        let expired = PhoenixFrame.decode(#"{"event":"system","payload":{"channel":"board:x:0","extension":"system","message":"Token has expired 3 seconds ago","status":"error"},"ref":null,"topic":"realtime:board:x:0"}"#)!
        XCTAssertNil(expired.ref)
        XCTAssertNil(expired.joinRef)
        XCTAssertFalse(expired.isAuthorisationError)
        XCTAssertEqual(expired.errorText, "Token has expired 3 seconds ago")
    }

    func testBroadcastIn() {
        let frame = PhoenixFrame.decode(#"{"event":"broadcast","payload":{"event":"rotate","payload":{"v":1,"epoch":8},"type":"broadcast"},"ref":null,"topic":"realtime:board:x:7"}"#)!
        let message = frame.broadcastMessage!
        XCTAssertEqual(message.event, "rotate")
        XCTAssertEqual(message.payload["epoch"] as? Int, 8)
        XCTAssertNil(PhoenixFrame.decode(#"{"event":"phx_close","payload":{},"ref":"3","topic":"realtime:board:x:7"}"#)!.broadcastMessage)
    }

    func testPhxCloseAndNumericRefsAndJunk() {
        let close = PhoenixFrame.decode(#"{"event":"phx_close","payload":{},"ref":"3","join_ref":"3","topic":"realtime:board:x:7"}"#)!
        XCTAssertEqual(close, PhoenixFrame(topic: "realtime:board:x:7", event: "phx_close", ref: "3", joinRef: "3"))
        XCTAssertEqual(PhoenixFrame.decode(#"{"event":"phx_reply","payload":null,"ref":12,"topic":"phoenix"}"#)?.ref, "12")
        XCTAssertNil(PhoenixFrame.decode("not json"))
        XCTAssertNil(PhoenixFrame.decode(#"["1","1","phoenix","heartbeat",{}]"#)) // a 2.0.0 frame
    }

    func testPresenceStateAndDiff() {
        var table = PresenceTable()
        table.applyState(json(#"{"u1:d1":{"metas":[{"phx_ref":"A","userId":"u1"}]},"u2:d1":{"metas":[{"phx_ref":"B","userId":"u2","tool":"draw"}]}}"#))
        XCTAssertEqual(table.peers(exceptKey: "u1:d1").map { $0["userId"] as? String }, ["u2"])
        XCTAssertNil(table.peers(exceptKey: "u1:d1")[0]["phx_ref"])

        // u2 re-tracks (new meta replaces the old ref), u3 joins.
        table.applyDiff(json(#"{"joins":{"u2:d1":{"metas":[{"phx_ref":"C","phx_ref_prev":"B","userId":"u2","tool":"text"}]},"u3:d9":{"metas":[{"phx_ref":"D","userId":"u3"}]}},"leaves":{"u2:d1":{"metas":[{"phx_ref":"B","userId":"u2","tool":"draw"}]}}}"#))
        let peers = table.peers(exceptKey: "u1:d1")
        XCTAssertEqual(peers.map { $0["userId"] as? String }, ["u2", "u3"])
        XCTAssertEqual(peers[0]["tool"] as? String, "text")
        XCTAssertNil(peers[0]["phx_ref_prev"])

        table.applyDiff(json(#"{"joins":{},"leaves":{"u3:d9":{"metas":[{"phx_ref":"D"}]}}}"#))
        XCTAssertEqual(table.peers(exceptKey: "u1:d1").count, 1)
        XCTAssertEqual(table.peers(exceptKey: "nobody").count, 2)
    }

    // ── Topics ──

    func testTopics() {
        XCTAssertEqual(boardTopic(BOARD.uppercased(), 7), "board:\(BOARD):7")
        XCTAssertTrue(parseBoardTopic("board:\(BOARD):7")! == (BOARD, 7))
        XCTAssertTrue(parseBoardTopic("board:\(BOARD):0")! == (BOARD, 0))
        XCTAssertNotNil(parseBoardTopic("board:\(BOARD):123456789012345678"))
        for bad in [
            "board:\(BOARD.uppercased()):7", "board:\(BOARD)", "board:\(BOARD):", "board:\(BOARD):x",
            "board:\(BOARD):07", "board:\(BOARD):-1", "board:\(BOARD):+1", "board:\(BOARD):1.0",
            "board:\(BOARD):7:audience", "realtime:board:\(BOARD):7", "boards:\(BOARD):7",
            "board:3f2e8a101b2c4d5e8f90a1b2c3d4e5f6:7", "board:3f2e8a10-1b2c-4d5e-8f90-a1b2c3d4e5fg:7",
            "board:\(BOARD):1234567890123456789",
        ] {
            XCTAssertNil(parseBoardTopic(bad), bad)
        }
    }

    // ── Token bucket ──

    func testTokenBucket() {
        var bucket = TokenBucket(rate: 6, burst: 10)
        for _ in 0..<10 { XCTAssertTrue(bucket.take(now: 1000)) }
        XCTAssertFalse(bucket.take(now: 1000))
        // Whole milliseconds, rounded up (the web's `waitMs`).
        XCTAssertEqual(bucket.wait(now: 1000), 167)
        XCTAssertEqual(bucket.wait(now: 1100), 67)
        XCTAssertTrue(bucket.take(now: 1000 + 1000.0 / 6))
        XCTAssertFalse(bucket.take(now: 1000 + 1000.0 / 6))
        // A long pause refills to the burst, not beyond.
        XCTAssertEqual(bucket.wait(now: 100_000), 0)
        for _ in 0..<10 { XCTAssertTrue(bucket.take(now: 100_000)) }
        XCTAssertFalse(bucket.take(now: 100_000))
        // A clock that goes back is ignored.
        XCTAssertFalse(bucket.take(now: 50_000))
    }
}

// ── PhoenixRealtime against a fake socket ───────────────────────────────

@MainActor private final class FakeSocket: WebSocketConnection {
    var onText: ((String) -> Void)?
    var onClose: ((Error?) -> Void)?
    var connected = false
    var closed = false
    var frames: [PhoenixFrame] = []

    func connect() { connected = true }
    func send(_ text: String) { frames.append(PhoenixFrame.decode(text)!) }
    func close() { closed = true }

    func events(_ name: String) -> [PhoenixFrame] { frames.filter { $0.event == name } }
    func receive(_ frame: PhoenixFrame) { onText?(frame.encode()) }
    func drop() { onClose?(URLError(.networkConnectionLost)) }
}

/// Sleeps that wait until the test lets them go.
@MainActor private final class Sleeper {
    var asked: [Double] = []
    private var waiting: [(seconds: Double, go: CheckedContinuation<Void, Never>)] = []

    func sleep(_ seconds: Double) async {
        asked.append(seconds)
        await withCheckedContinuation { waiting.append((seconds, $0)) }
    }

    var pending: [Double] { waiting.map(\.seconds) }

    /// Lets the first sleep of `seconds` end.
    func fire(_ seconds: Double) {
        guard let i = waiting.firstIndex(where: { abs($0.seconds - seconds) < 1e-9 }) else {
            XCTFail("no sleep of \(seconds) s waiting (have \(pending))")
            return
        }
        waiting.remove(at: i).go.resume()
    }

    func releaseAll() {
        let all = waiting
        waiting = []
        for item in all { item.go.resume() }
    }
}

@MainActor private func turn() async {
    for _ in 0..<30 { await Task.yield() }
}

@MainActor final class PhoenixRealtimeTests: XCTestCase {
    private var sockets: [FakeSocket] = []
    private var sleeper = Sleeper()
    private var clock = 0.0
    private var realtime: PhoenixRealtime!
    private var states: [ChannelState] = []
    private var messages: [(String, [String: Any])] = []
    private var presences: [[[String: Any]]] = []
    private let topic = boardTopic(BOARD, 3)

    override func setUp() async throws {
        sockets = []
        sleeper = Sleeper()
        clock = 0
        states = []
        messages = []
        presences = []
        realtime = PhoenixRealtime(
            url: URL(string: "https://abc.supabase.co")!,
            apiKey: "anon",
            token: { "jwt-1" },
            makeSocket: { [unowned self] url in
                XCTAssertEqual(url.absoluteString, "wss://abc.supabase.co/realtime/v1/websocket?apikey=anon&vsn=1.0.0")
                let socket = FakeSocket()
                self.sockets.append(socket)
                return socket
            },
            now: { [unowned self] in self.clock },
            sleep: { [unowned self] in await self.sleeper.sleep($0) }
        )
    }

    override func tearDown() async throws {
        sleeper.releaseAll()
        await turn()
        realtime = nil
    }

    private var socket: FakeSocket { sockets.last! }

    private func handlers() -> ChannelHandlers {
        ChannelHandlers(
            onMessage: { [unowned self] in self.messages.append(($0, $1)) },
            onPresence: { [unowned self] in self.presences.append($0) },
            onState: { [unowned self] in self.states.append($0) }
        )
    }

    private func joinFrame() -> PhoenixFrame { socket.events("phx_join").last! }

    private func reply(_ status: String, _ response: [String: Any] = [:], to join: PhoenixFrame? = nil) {
        let join = join ?? joinFrame()
        socket.receive(PhoenixFrame(topic: join.topic, event: "phx_reply", payload: ["status": status, "response": response], ref: join.ref, joinRef: join.joinRef))
    }

    private func joined() async -> BoardChannel {
        let channel = realtime.join(topic: topic, presenceKey: "u1:d1", presence: ["v": 1, "userId": "u1"], handlers: handlers())
        await turn()
        reply("ok")
        return channel
    }

    func testSocketURL() {
        XCTAssertEqual(PhoenixRealtime.socketURL(URL(string: "http://127.0.0.1:54321")!, apiKey: "k").absoluteString,
                       "ws://127.0.0.1:54321/realtime/v1/websocket?apikey=k&vsn=1.0.0")
        XCTAssertEqual(PhoenixRealtime.socketURL(URL(string: "https://x.supabase.co/")!, apiKey: "k").absoluteString,
                       "wss://x.supabase.co/realtime/v1/websocket?apikey=k&vsn=1.0.0")
    }

    func testJoinReplyOkJoinsAndTracks() async {
        let channel = realtime.join(topic: topic, presenceKey: "u1:d1", presence: ["v": 1, "userId": "u1"], handlers: handlers())
        XCTAssertEqual(sockets.count, 1)
        XCTAssertTrue(socket.connected)
        XCTAssertEqual(channel.state, .joining)
        await turn()
        let join = joinFrame()
        XCTAssertEqual(join.topic, "realtime:\(topic)")
        XCTAssertEqual(join.payload["access_token"] as? String, "jwt-1")
        XCTAssertEqual((join.payload["config"] as? [String: Any])?["private"] as? Bool, true)
        reply("ok", ["postgres_changes": [Any]()])
        XCTAssertEqual(channel.state, .joined)
        XCTAssertEqual(states, [.joined])
        let track = socket.events("presence").last!
        XCTAssertEqual(track.joinRef, join.ref)
        XCTAssertEqual((track.payload["payload"] as? [String: Any])?["userId"] as? String, "u1")
        // A second channel shares the socket.
        _ = realtime.join(topic: boardTopic(BOARD, 4), presenceKey: "u1:d1", presence: nil, handlers: handlers())
        XCTAssertEqual(sockets.count, 1)
        XCTAssertEqual(socket.events("phx_join").count, 2)
    }

    func testUnauthorizedIsDeniedAndNotRetried() async {
        let channel = realtime.join(topic: topic, presenceKey: "u1:d1", presence: nil, handlers: handlers())
        await turn()
        reply("error", ["reason": "Unauthorized: You do not have permissions to read from this Channel topic: \(topic)"])
        XCTAssertEqual(channel.state, .denied)
        XCTAssertEqual(states, [.denied])
        XCTAssertTrue(socket.closed, "no channel left, so the socket closes")
        XCTAssertEqual(sleeper.pending.filter { $0 != 25 }, [], "nothing scheduled (the old heartbeat wait only ends)")
        realtime.reconnectNow()
        await turn()
        XCTAssertEqual(sockets.count, 1)
        XCTAssertEqual(socket.events("phx_join").count, 1)
    }

    func testOtherJoinErrorRejoinsAfterBackOff() async {
        let channel = realtime.join(topic: topic, presenceKey: "u1:d1", presence: nil, handlers: handlers())
        await turn()
        reply("error", ["reason": "Too many joins per second"])
        XCTAssertEqual(channel.state, .joining)
        await turn()
        XCTAssertTrue(sleeper.pending.contains(1))
        sleeper.fire(1)
        await turn()
        XCTAssertEqual(socket.events("phx_join").count, 2)
        reply("ok")
        XCTAssertEqual(channel.state, .joined)
    }

    func testSystemPermissionErrorDenies() async {
        let channel = await joined()
        socket.receive(PhoenixFrame(topic: "realtime:\(topic)", event: "system",
                                    payload: ["status": "error", "extension": "system", "message": "You do not have permission to access this topic"]))
        XCTAssertEqual(channel.state, .denied)
        XCTAssertEqual(states, [.joined, .denied])
    }

    func testDropReconnectsWithBackOffAndRejoins() async {
        let channel = await joined()
        for (i, delay) in [1.0, 2, 5, 10, 30, 30].enumerated() {
            socket.drop()
            XCTAssertEqual(channel.state, .joining)
            await turn()
            XCTAssertEqual(sleeper.pending.filter { $0 != 25 }, [delay], "attempt \(i + 1)")
            sleeper.fire(delay)
            await turn()
            XCTAssertEqual(sockets.count, i + 2)
            XCTAssertEqual(socket.events("phx_join").count, 1, "rejoined on the new socket")
        }
        reply("ok")
        XCTAssertEqual(channel.state, .joined)
        XCTAssertEqual(states.filter { $0 == .joined }.count, 2, "each successful join is reported")
        XCTAssertEqual(socket.events("presence").count, 1, "presence tracked again")
        XCTAssertEqual(sleeper.asked.filter { $0 != 25 }, [1, 2, 5, 10, 30, 30])

        // A frame from the server proves the link: the next drop starts at 1 s again.
        socket.drop()
        await turn()
        XCTAssertEqual(sleeper.pending.filter { $0 != 25 }, [1])
        // Coming to the front reconnects at once.
        realtime.reconnectNow()
        await turn()
        XCTAssertEqual(socket.events("phx_join").count, 1)
    }

    func testMissedHeartbeatIsADrop() async {
        let channel = await joined()
        await turn()
        sleeper.fire(25)
        await turn()
        let beat = socket.events("heartbeat").last!
        XCTAssertEqual(beat.topic, "phoenix")
        socket.receive(PhoenixFrame(topic: "phoenix", event: "phx_reply", payload: ["status": "ok", "response": [String: Any]()], ref: beat.ref))
        sleeper.fire(25)
        await turn()
        XCTAssertEqual(socket.events("heartbeat").count, 2)
        XCTAssertEqual(channel.state, .joined)
        sleeper.fire(25) // the second one was never answered
        await turn()
        XCTAssertEqual(channel.state, .joining)
        XCTAssertTrue(socket.closed)
        XCTAssertTrue(sleeper.pending.contains(1))
    }

    func testRefreshTokenSendsAccessToken() async {
        let channel = await joined()
        realtime.refreshToken("jwt-2")
        let frame = socket.events("access_token").last!
        XCTAssertEqual(frame.payload["access_token"] as? String, "jwt-2")
        XCTAssertEqual(frame.joinRef, joinFrame().ref)
        realtime.refreshToken("jwt-2")
        XCTAssertEqual(socket.events("access_token").count, 1, "the same token is not sent twice")
        channel.refreshToken("jwt-3")
        XCTAssertEqual(socket.events("access_token").count, 2)
    }

    func testRefreshedTokenUsedForLaterJoins() async {
        realtime = PhoenixRealtime(
            url: URL(string: "https://abc.supabase.co")!, apiKey: "anon", token: { nil },
            makeSocket: { [unowned self] _ in let s = FakeSocket(); self.sockets.append(s); return s },
            now: { 0 }, sleep: { [unowned self] in await self.sleeper.sleep($0) }
        )
        realtime.refreshToken("jwt-9")
        _ = realtime.join(topic: topic, presenceKey: "u1:d1", presence: nil, handlers: handlers())
        await turn()
        XCTAssertEqual(joinFrame().payload["access_token"] as? String, "jwt-9")
    }

    func testIncomingBroadcastAndPresence() async {
        _ = await joined()
        socket.receive(PhoenixFrame(topic: "realtime:\(topic)", event: "broadcast",
                                    payload: ["type": "broadcast", "event": "patch", "payload": ["v": 1, "seq": 4]]))
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages[0].0, "patch")
        XCTAssertEqual(messages[0].1["seq"] as? Int, 4)
        // Another topic's broadcast is not ours.
        socket.receive(PhoenixFrame(topic: "realtime:board:\(BOARD):9", event: "broadcast",
                                    payload: ["type": "broadcast", "event": "patch", "payload": [String: Any]()]))
        XCTAssertEqual(messages.count, 1)

        socket.receive(PhoenixFrame(topic: "realtime:\(topic)", event: "presence_state", payload: [
            "u1:d1": ["metas": [["phx_ref": "a", "userId": "u1"]]],
            "u2:d1": ["metas": [["phx_ref": "b", "userId": "u2"]]],
        ]))
        XCTAssertEqual(presences.last?.map { $0["userId"] as? String }, ["u2"])
        socket.receive(PhoenixFrame(topic: "realtime:\(topic)", event: "presence_diff", payload: [
            "joins": [String: Any](), "leaves": ["u2:d1": ["metas": [["phx_ref": "b"]]]],
        ]))
        XCTAssertEqual(presences.last?.count, 0)
    }

    func testSendDroppedBeforeJoinedAndRateLimited() async {
        let channel = realtime.join(topic: topic, presenceKey: "u1:d1", presence: nil, handlers: handlers())
        channel.send("cursor", ["v": 1])
        await turn()
        channel.send("patch", ["v": 1, "seq": 1])
        XCTAssertEqual(socket.events("broadcast").count, 0, "not joined yet")
        reply("ok")
        for i in 0..<10 { channel.send("cursor", ["v": 1, "i": i]) }
        XCTAssertEqual(socket.events("broadcast").count, 10)
        channel.send("cursor", ["v": 1])
        XCTAssertEqual(socket.events("broadcast").count, 10, "cursor dropped when the bucket is empty")
        channel.send("patch", ["v": 1, "seq": 2])
        channel.send("kick", ["v": 1, "userId": "*"])
        XCTAssertEqual(socket.events("broadcast").count, 10, "patch waits")
        await turn()
        XCTAssertEqual(sleeper.pending.filter { $0 != 25 }.count, 1)
        clock += 1000.0 / 6
        sleeper.fire(sleeper.pending.first { $0 != 25 }!)
        await turn()
        XCTAssertEqual(socket.events("broadcast").count, 11)
        clock += 1000.0 / 6
        sleeper.fire(sleeper.pending.first { $0 != 25 }!)
        await turn()
        let sent = socket.events("broadcast").map { $0.payload["event"] as? String }
        XCTAssertEqual(Array(sent.suffix(2)), ["patch", "kick"])
    }

    func testLeaveClosesTheSocket() async {
        let channel = await joined()
        let join = joinFrame()
        channel.leave()
        XCTAssertEqual(channel.state, .closed)
        let leave = socket.events("phx_leave").last!
        XCTAssertEqual(leave.joinRef, join.ref)
        XCTAssertTrue(socket.closed)
        XCTAssertEqual(states, [.joined], "leave does not call onState")
        // A later join opens a new socket.
        _ = realtime.join(topic: topic, presenceKey: "u1:d1", presence: nil, handlers: handlers())
        XCTAssertEqual(sockets.count, 2)
    }
}

// ── The fake hub the store tests use ────────────────────────────────────

@MainActor final class FakeRealtimeHubTests: XCTestCase {
    func testDeliveryPresenceDenyAndReconnect() async {
        let hub = FakeRealtimeHub()
        let topic = boardTopic(BOARD, 0)
        var got: [String] = []
        var states: [ChannelState] = []
        let a = hub.transport(user: "anna").join(topic: topic, presenceKey: "anna:1", presence: ["userId": "anna"], handlers: ChannelHandlers(onMessage: { _, _ in }))
        let b = hub.transport(user: "bo").join(topic: topic, presenceKey: "bo:1", presence: ["userId": "bo"],
                                               handlers: ChannelHandlers(onMessage: { e, _ in got.append(e) }, onState: { states.append($0) }))
        XCTAssertEqual(a.state, .joining)
        a.send("patch", ["v": 1])
        await hub.settle()
        XCTAssertEqual(got, [], "not joined: dropped")
        XCTAssertEqual(a.state, .joined)
        XCTAssertEqual(a.peers().map { $0["userId"] as? String }, ["bo"])
        a.send("patch", ["v": 1])
        b.send("cursor", ["v": 1])
        XCTAssertEqual(got, [], "delivered on a later turn")
        await hub.settle()
        XCTAssertEqual(got, ["patch"], "never one's own")
        XCTAssertEqual(hub.sent.map(\.event), ["patch", "cursor"])
        hub.serverSend(topic: topic, event: "rotate", payload: ["v": 1, "epoch": 1])
        await hub.settle()
        XCTAssertEqual(got, ["patch", "rotate"])

        hub.deny = { user, _ in user == "bo" }
        hub.reconnect(user: "bo")
        await hub.settle()
        XCTAssertEqual(states, [.joined, .joining, .denied])
        XCTAssertEqual(a.peers().count, 0)
    }
}
