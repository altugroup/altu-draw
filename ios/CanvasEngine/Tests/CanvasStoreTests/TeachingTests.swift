// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import XCTest
@testable import CanvasStore

/// Follow mode and the teaching tools between two accounts through the fake
/// Realtime hub (collaboration §7.1–§7.5): summon, follow and its stops,
/// laser, ping and reactions on the audience topic.
@MainActor
final class TeachingTests: XCTestCase {
    override func setUp() {
        Outbox.RETRY_MS = [3_600_000]
    }

    private func pair(bo role: ShareRole = .editor) async throws -> (FakeRemote, FakeRealtimeHub, ShareDevice, ShareDevice, String) {
        let server = FakeRemote()
        server.sharing.emails = ["anna": "anna@example.com", "bo": "bo@example.com"]
        server.sharing.profiles = ["anna": Profile(displayName: "Anna", colour: 2), "bo": Profile(displayName: "Bo", colour: 1)]
        let hub = FakeRealtimeHub()
        let anna = await ShareDevice(server, user: "anna", hub: hub)
        let bo = await ShareDevice(server, user: "bo", hub: hub)
        let board = anna.account.library.create(.canvas, "Teach", nil)
        await anna.settle()
        _ = try await server.as("anna").inviteToNode(board, "bo@example.com", role)
        await anna.sync()
        await bo.sync()
        await bo.account.shared.opened(board)
        try await anna.open(board)
        try await bo.open(board)
        await settle(hub, anna, bo, board)
        return (server, hub, anna, bo, board)
    }

    private func settle(_ hub: FakeRealtimeHub, _ a: ShareDevice, _ b: ShareDevice, _ board: String) async {
        for _ in 0..<4 {
            await hub.settle()
            await a.settle(board)
            await b.settle(board)
        }
    }

    private func key(_ device: ShareDevice) -> String { device.account.live.selfKey }

    func testBothDevicesJoinTheAudienceTopic() async throws {
        let (_, hub, anna, bo, board) = try await pair()
        XCTAssertEqual(hub.channels(topic: audienceTopic(board, 0)).count, 2)
        XCTAssertEqual(audienceTopic(board, 0), boardTopic(board, 0) + ":audience")
        XCTAssertTrue(anna.account.live.canReact(board))
        XCTAssertTrue(bo.account.live.canTeach(board))
    }

    func testSummonMakesTheOthersFollowAndTheLeaderLeads() async throws {
        let (_, hub, anna, bo, board) = try await pair()
        var events: [FollowEvent] = []
        bo.account.live.onFollow = { events.append($0) }
        let view = BoardView(x: 10, y: 20, w: 800, h: 600)
        XCTAssertTrue(anna.account.live.summon(board, view: view))
        await settle(hub, anna, bo, board)
        XCTAssertEqual(events, [.started(leaderKey: key(anna), name: "Anna", summoned: true, view: view)])
        XCTAssertEqual(bo.account.live.following, key(anna))
        // Bo's presence says whom it follows (tracked at the PRESENCE_MIN_MS mark); Anna now leads (§7.1).
        try await Task.sleep(nanoseconds: 2_100_000_000)
        await settle(hub, anna, bo, board)
        XCTAssertTrue(anna.account.live.leading(board))
        XCTAssertEqual(anna.account.live.followers(board).map(\.userId), ["bo"])
        // A leader's camera change goes as a cursor before any pointer; the follower gets the view.
        anna.account.live.camera(board, view: BoardView(x: 0, y: 0, w: 1000, h: 800))
        await settle(hub, anna, bo, board)
        XCTAssertEqual(events.last, .view(BoardView(x: 0, y: 0, w: 1000, h: 800)))
    }

    func testFollowingStopsOnOwnMoveAndWhenTheLeaderLeaves() async throws {
        let (_, hub, anna, bo, board) = try await pair()
        var events: [FollowEvent] = []
        bo.account.live.onFollow = { events.append($0) }
        bo.account.live.follow(board, userId: "anna")
        XCTAssertEqual(bo.account.live.following, key(anna))
        bo.account.live.stopFollowing(.pan)
        XCTAssertNil(bo.account.live.following)
        XCTAssertEqual(events.last, .stopped(left: false, name: "Anna"))
        bo.account.live.follow(board, userId: "anna")
        anna.close()
        await settle(hub, anna, bo, board)
        XCTAssertNil(bo.account.live.following)
        XCTAssertEqual(events.last, .stopped(left: true, name: "Anna"))
    }

    func testAViewerCannotLeadOrUseTheLaserButCanFollowAndReact() async throws {
        let (_, hub, anna, bo, board) = try await pair(bo: .viewer)
        XCTAssertFalse(bo.account.live.canTeach(board))
        XCTAssertFalse(bo.account.live.summon(board, view: BoardView(x: 0, y: 0, w: 1, h: 1)))
        bo.account.live.laserPress(board, board: Point(x: 0, y: 0), screen: Point(x: 0, y: 0))
        XCTAssertFalse(bo.account.live.laserPressing(board))
        XCTAssertFalse(anna.account.live.canFollow(board, userId: "bo"))
        XCTAssertTrue(bo.account.live.canFollow(board, userId: "anna"))
        XCTAssertTrue(bo.account.live.canReact(board))
        XCTAssertTrue(bo.account.live.react(board, .hand))
        // At most one reaction per REACTION_MIN_MS; the sender sees its own on the button.
        XCTAssertTrue(bo.account.live.reactionsResting(board))
        XCTAssertFalse(bo.account.live.react(board, .party))
        XCTAssertEqual(bo.account.live.ownReaction(board), .hand)
        await settle(hub, anna, bo, board)
        let sent = try XCTUnwrap(hub.sent.last { $0.event == "react" })
        XCTAssertEqual(sent.topic, audienceTopic(board, 0))
        XCTAssertEqual(anna.account.live.reaction(board, userId: "bo"), .hand)
        XCTAssertFalse(hub.sent.contains { $0.user == "bo" && ["summon", "ping", "laser"].contains($0.event) })
    }

    func testALaserPressBecomesAFadingTrail() async throws {
        let (_, hub, anna, bo, board) = try await pair()
        let live: LiveSync = anna.account.live
        live.laserPress(board, board: Point(x: 1, y: 2), screen: Point(x: 10, y: 10))
        // Less than CURSOR_MIN_MOVE_PX: nothing yet.
        live.laserMove(board, board: Point(x: 1.1, y: 2), screen: Point(x: 12, y: 10))
        XCTAssertTrue(live.teaching(board, now: live.now()).lasers.isEmpty)
        live.laserMove(board, board: Point(x: 3, y: 4), screen: Point(x: 30, y: 30))
        // The trail starts with every sample since the press, shown here at once.
        XCTAssertEqual(live.teaching(board, now: live.now()).lasers.first?.dots.count, 3)
        live.laserRelease(board)
        await settle(hub, anna, bo, board)
        // A trail shorter than one batch goes as one batch with end "commit".
        let lasers = hub.sent.filter { $0.event == "laser" }
        XCTAssertEqual(lasers.count, 1)
        XCTAssertEqual(lasers[0].payload["end"] as? String, "commit")
        XCTAssertEqual((lasers[0].payload["points"] as? [Any])?.count, 3)
        XCTAssertEqual(lasers[0].payload["key"] as? String, key(anna))
        let now = bo.account.live.now()
        let shown = bo.account.live.teaching(board, now: now + 100).lasers
        XCTAssertEqual(shown.first?.dots.count, 3)
        XCTAssertTrue(bo.account.live.teaching(board, now: now + 2000).lasers.isEmpty)
    }

    /// Every laser message goes through the device's bucket (§4.8): a trail
    /// left with more than LIVE_MAX_POINTS unsent at release sends its extra
    /// batches only if a token is there now (else they are dropped), and its
    /// end batch waits for one.
    func testExtraLaserBatchesAtTheEndAreDroppedWithoutATokenAndTheEndBatchWaits() async throws {
        let (_, hub, anna, bo, board) = try await pair()
        let live: LiveSync = anna.account.live
        func longTrail() {
            live.laserPress(board, board: Point(x: 0, y: 0), screen: Point(x: 0, y: 0))
            // 1200 samples, none sent yet: two full batches and an end batch at release.
            for i in 1...1200 {
                live.laserMove(board, board: Point(x: Double(i), y: 0), screen: Point(x: Double(i) * 10, y: 0))
            }
            live.laserRelease(board)
        }

        hub.refuse = { _, event in event == "laser" }
        longTrail()
        await settle(hub, anna, bo, board)
        var lasers = hub.sent.filter { $0.event == "laser" }
        XCTAssertEqual(lasers.count, 1, "the extra batches were dropped, not sent")
        XCTAssertEqual(lasers.first?.payload["end"] as? String, "commit", "the end batch waited for its token and went")
        XCTAssertEqual(lasers.first?.payload["n"] as? Int, 2, "numbered after the two dropped batches")

        hub.refuse = { _, _ in false }
        let before = hub.sent.count
        longTrail()
        await settle(hub, anna, bo, board)
        lasers = hub.sent[before...].filter { $0.event == "laser" }
        XCTAssertEqual(lasers.map { $0.payload["end"] as? String ?? "-" }, ["-", "-", "commit"])
        XCTAssertEqual(lasers.map { ($0.payload["points"] as? [Any])?.count ?? 0 }.reduce(0, +), 1201)
    }

    func testAHeldLaserPressPingsHereAndThere() async throws {
        let (_, hub, anna, bo, board) = try await pair()
        let live: LiveSync = anna.account.live
        live.laserPress(board, board: Point(x: 40, y: 50), screen: Point(x: 100, y: 100))
        live.firePingNow()
        // The rest of the press draws nothing.
        live.laserMove(board, board: Point(x: 90, y: 90), screen: Point(x: 300, y: 300))
        live.laserRelease(board)
        await settle(hub, anna, bo, board)
        XCTAssertEqual(hub.sent.filter { $0.event == "ping" }.count, 1)
        XCTAssertFalse(hub.sent.contains { $0.event == "laser" })
        let now = bo.account.live.now()
        XCTAssertEqual(bo.account.live.teaching(board, now: now).pings.map(\.x), [40])
        XCTAssertEqual(live.teaching(board, now: now).pings.map(\.y), [50])
        XCTAssertTrue(bo.account.live.teaching(board, now: now + 1000).pings.isEmpty)
    }

    func testMessagesWithAKeyNotInPresenceAreIgnored() async throws {
        let (_, hub, anna, bo, board) = try await pair()
        var events: [FollowEvent] = []
        bo.account.live.onFollow = { events.append($0) }
        hub.serverSend(topic: boardTopic(board, 0), event: "ping", payload: ["v": 1, "key": "eve:x", "x": 1, "y": 1])
        hub.serverSend(topic: boardTopic(board, 0), event: "summon", payload: ["v": 1, "key": "eve:x", "view": ["x": 0, "y": 0, "w": 1, "h": 1]])
        hub.serverSend(topic: audienceTopic(board, 0), event: "react", payload: ["v": 1, "key": "eve:x", "r": "party"])
        await settle(hub, anna, bo, board)
        XCTAssertTrue(bo.account.live.teaching(board, now: bo.account.live.now()).pings.isEmpty)
        XCTAssertTrue(events.isEmpty)
        XCTAssertNil(bo.account.live.reaction(board, userId: "eve"))
    }

    func testPayloadsRoundTrip() {
        let summon = SummonMessage(key: "u:d", view: BoardView(x: 1.0004, y: 2, w: 3, h: 4))
        XCTAssertEqual(SummonMessage(payload: summon.payload)?.view, BoardView(x: 1, y: 2, w: 3, h: 4))
        XCTAssertEqual(PingMessage(payload: PingMessage(key: "u:d", x: 1, y: 2).payload), PingMessage(key: "u:d", x: 1, y: 2))
        XCTAssertEqual(ReactMessage(payload: ["v": 1, "key": "u:d", "r": "thumbs"])?.reaction, .thumbs)
        XCTAssertNil(ReactMessage(payload: ["v": 1, "key": "u:d", "r": "heart"]))
        XCTAssertNil(LaserMessage(payload: ["v": 1, "key": "u:d", "id": "0123456789abcdef", "n": 0, "points": [], "end": "abandon"]))
        let laser = LaserMessage(key: "u:d", id: "0123456789abcdef", n: 1, t0: nil, points: [LivePoint(x: 1, y: 2, t: 3)], end: true)
        XCTAssertEqual(LaserMessage(payload: laser.payload), laser)
        XCTAssertTrue(BroadcastBucket<Int>.waits("summon", [:]))
        XCTAssertTrue(BroadcastBucket<Int>.waits("laser", ["end": "commit"]))
        XCTAssertFalse(BroadcastBucket<Int>.waits("laser", ["end": false]))
        XCTAssertFalse(BroadcastBucket<Int>.waits("ping", [:]))
        XCTAssertFalse(BroadcastBucket<Int>.waits("react", [:]))
        XCTAssertEqual(parseAudienceTopic(audienceTopic("3F2E0000-0000-4000-8000-000000000001", 7))?.epoch, 7)
        XCTAssertNil(parseAudienceTopic(boardTopic("3f2e0000-0000-4000-8000-000000000001", 7)))
        let ring = pingRing(elapsed: 500, duration: 1000, reducedMotion: false)
        XCTAssertEqual(ring?.radius, 30)
        XCTAssertEqual(pingRing(elapsed: 500, duration: 1000, reducedMotion: true)?.radius, 24)
    }
}
