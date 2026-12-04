// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import XCTest
@testable import CanvasStore

/// Live strokes (collaboration §4.3 `live`, §6.3): the batches a stroke in
/// progress sends, ghost playback and removal, and the device's one token
/// bucket. The shared vectors (realtime.liveBatches, realtime.tokenBucket,
/// presence.ghostSchedule) cover the same rules case by case; these name the
/// behaviour the iPad relies on.
final class LiveStrokeTests: XCTestCase {
    private let style = LiveStyle(brush: .pen, color: "#ff0000", opacity: 1, width: 3)
    private let id = "00000000000000a1"

    private func freehand(_ n: Int) -> StrokeGeometry {
        .freehand(points: (0..<n).map { Point(x: Double($0), y: Double($0) / 2) })
    }

    // ── Batching ──

    func testBatchesEvery250msWithTimesSinceTheStart() {
        var batcher = LiveBatcher(key: "u:d")
        var sent: [LiveMessage] = []
        batcher.setGate(true, now: 0)
        batcher.start(id: id, style: style, geometry: freehand(1), tip: nil, now: 1000)
        batcher.update(geometry: freehand(2), tip: CursorTip(x: 1, y: 0.5, hover: false), now: 1100)
        batcher.update(geometry: freehand(3), tip: nil, now: 1200)
        XCTAssertEqual(batcher.timerAt, 1250)
        batcher.fire(now: 1250) { sent.append($0); return true }
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent[0].n, 0)
        XCTAssertEqual(sent[0].t0, 1000)
        XCTAssertEqual(sent[0].points.map(\.t), [0, 100, 200])
        XCTAssertEqual(sent[0].end, .none)
        XCTAssertNil(batcher.timerAt, "nothing new: no timer")
        batcher.update(geometry: freehand(4), tip: nil, now: 1600)
        XCTAssertEqual(batcher.timerAt, 1750, "on the grid from the start")
        batcher.fire(now: 1750) { sent.append($0); return true }
        XCTAssertEqual(sent[1].n, 1)
        XCTAssertNil(sent[1].t0, "t0 in batch 0 only")
        XCTAssertEqual(sent[1].points.map(\.t), [600])
    }

    func testAtMost512PointsABatchAndTheRestWait() {
        var tuning = RealtimeTuning()
        tuning.liveMaxPoints = 2
        var batcher = LiveBatcher(key: "u:d", tuning: tuning)
        var sent: [LiveMessage] = []
        batcher.setGate(true, now: 0)
        batcher.start(id: id, style: style, geometry: freehand(5), tip: nil, now: 0)
        batcher.fire(now: 250) { sent.append($0); return true }
        batcher.fire(now: 500) { sent.append($0); return true }
        batcher.fire(now: 750) { sent.append($0); return true }
        XCTAssertEqual(sent.map(\.points.count), [2, 2, 1])
    }

    func testAStrokeShorterThanABatchSendsNothing() {
        var batcher = LiveBatcher(key: "u:d")
        batcher.setGate(true, now: 0)
        batcher.start(id: id, style: style, geometry: freehand(3), tip: nil, now: 0)
        XCTAssertNil(batcher.finish(.commit, now: 200), "the committed patch alone draws it")
    }

    func testTheEndBatchCarriesNoPointsAndAbandonIsSent() {
        var batcher = LiveBatcher(key: "u:d")
        batcher.setGate(true, now: 0)
        batcher.start(id: id, style: style, geometry: freehand(3), tip: nil, now: 0)
        batcher.fire(now: 250) { _ in true }
        batcher.update(geometry: freehand(6), tip: nil, now: 300)
        let end = batcher.finish(.abandon, now: 320)
        XCTAssertEqual(end?.end, .abandon)
        XCTAssertEqual(end?.points, [])
        XCTAssertNil(end?.shape)
        XCTAssertEqual(end?.payload["end"] as? String, "abandon")
    }

    func testNoTokenKeepsThePointsForTheNextBatch() {
        var batcher = LiveBatcher(key: "u:d")
        var sent: [LiveMessage] = []
        batcher.setGate(true, now: 0)
        batcher.start(id: id, style: style, geometry: freehand(3), tip: nil, now: 0)
        batcher.fire(now: 250) { _ in false }
        XCTAssertEqual(batcher.timerAt, 500)
        batcher.update(geometry: freehand(4), tip: nil, now: 400)
        batcher.fire(now: 500) { sent.append($0); return true }
        XCTAssertEqual(sent.first?.points.count, 4)
        XCTAssertEqual(sent.first?.n, 0)
    }

    func testAClosedGateOrLiveStrokesOffSendsNothing() {
        var batcher = LiveBatcher(key: "u:d")
        batcher.start(id: id, style: style, geometry: freehand(3), tip: nil, now: 0)
        XCTAssertNil(batcher.timerAt, "the gate starts closed")
        var tuning = RealtimeTuning()
        tuning.liveStrokes = false
        var off = LiveBatcher(key: "u:d", tuning: tuning)
        off.setGate(true, now: 0)
        off.start(id: id, style: style, geometry: freehand(3), tip: nil, now: 0)
        XCTAssertNil(off.timerAt)
        XCTAssertFalse(off.streaming, "the cursor goes as `cursor` then")
    }

    func testAShapeSendsItsRoundedGeometryAndNoPoints() throws {
        var batcher = LiveBatcher(key: "u:d")
        var sent: [LiveMessage] = []
        batcher.setGate(true, now: 0)
        batcher.start(id: id, style: style, geometry: .circle(cx: 1.23456, cy: 2, r: 3), tip: nil, now: 0)
        batcher.fire(now: 250) { sent.append($0); return true }
        XCTAssertEqual(sent.first?.shape, .circle(cx: 1.235, cy: 2, r: 3))
        XCTAssertEqual(sent.first?.points, [])
        let json = try XCTUnwrap(sent.first?.payload["shape"] as? [String: Any])
        XCTAssertEqual(json["kind"] as? String, "circle")
    }

    func testAPayloadReadsBackAndABadOneIsRefused() throws {
        let message = LiveMessage(
            key: "u:d", id: id, n: 0, t0: 5, style: style, shape: nil, points: [LivePoint(x: 1, y: 2, t: 0)],
            tip: CursorTip(x: 1, y: 2, hover: false), end: .none
        )
        let back = try XCTUnwrap(LiveMessage(payload: message.payload))
        XCTAssertEqual(back, message)
        var bad = message.payload
        bad["id"] = "not-an-item-id"
        XCTAssertNil(LiveMessage(payload: bad))
        bad = message.payload
        bad["end"] = "later"
        XCTAssertNil(LiveMessage(payload: bad))
    }

    // ── Ghosts: playback and removal ──

    private func batch(_ n: Int, _ points: [(Double, Double, Double)], key: String = "anna:d", end: LiveEnd = .none) -> LiveMessage {
        LiveMessage(
            key: key, id: id, n: n, t0: n == 0 ? 0 : nil, style: style, shape: nil, points: points.map { LivePoint(x: $0.0, y: $0.1, t: $0.2) },
            tip: nil, end: end
        )
    }

    private func shownPoints(_ ghosts: GhostStrokes) -> Int {
        guard let stroke = ghosts.strokes.first, case .freehand(let points) = stroke.geometry else { return 0 }
        return points.count
    }

    func testPointsPlayAtTheirOwnPaceAboutThePlaybackDelayBehind() {
        var ghosts = GhostStrokes()
        ghosts.receive(batch(0, [(0, 0, 0), (1, 1, 100), (2, 2, 200)]), now: 1000)
        ghosts.tick(now: 1049)
        XCTAssertTrue(ghosts.strokes.isEmpty, "a0 + t + (300 − 250): nothing before 1050")
        ghosts.tick(now: 1050)
        XCTAssertEqual(shownPoints(ghosts), 1)
        ghosts.tick(now: 1150)
        XCTAssertEqual(shownPoints(ghosts), 2)
        XCTAssertTrue(ghosts.playing(now: 1150))
        ghosts.tick(now: 1250)
        XCTAssertEqual(shownPoints(ghosts), 3)
        XCTAssertFalse(ghosts.playing(now: 1250))
        XCTAssertEqual(ghosts.strokes.first?.color, "#ff0000", "in the sender's style")
    }

    func testAGhostStartedFromALaterBatchCountsFromItsFirstPoint() {
        var ghosts = GhostStrokes()
        ghosts.receive(batch(2, [(5, 5, 600), (6, 6, 700)]), now: 2000)
        ghosts.tick(now: 2050)
        XCTAssertEqual(shownPoints(ghosts), 1, "a0 = 2000 − 600")
        ghosts.tick(now: 2150)
        XCTAssertEqual(shownPoints(ghosts), 2)
    }

    func testAGhostGoesOnMergeAbandonAndTimeout() {
        var ghosts = GhostStrokes()
        ghosts.receive(batch(0, [(0, 0, 0)]), now: 0)
        XCTAssertTrue(ghosts.merged([id]))
        XCTAssertTrue(ghosts.isEmpty)

        ghosts.receive(batch(0, [(0, 0, 0)]), now: 0)
        ghosts.receive(batch(1, [], end: .abandon), now: 100)
        XCTAssertTrue(ghosts.isEmpty, "at once on abandon")

        ghosts.receive(batch(0, [(0, 0, 0)]), now: 0)
        ghosts.receive(batch(1, [], end: .commit), now: 1000)
        ghosts.tick(now: 5999)
        XCTAssertFalse(ghosts.isEmpty, "commit only refreshes the timeout")
        ghosts.tick(now: 6000)
        XCTAssertTrue(ghosts.isEmpty, "GHOST_TIMEOUT_MS after its last message")
    }

    func testAnotherKeysBatchAndDuplicatesAreIgnored() {
        var ghosts = GhostStrokes()
        ghosts.receive(batch(0, [(0, 0, 0)]), now: 0)
        ghosts.receive(batch(1, [(9, 9, 100)], key: "eve:x"), now: 10)
        ghosts.receive(batch(0, [(8, 8, 50)]), now: 20)
        XCTAssertEqual(ghosts.ghosts.first?.points.count, 1)
        ghosts.receive(batch(1, [], key: "eve:x", end: .abandon), now: 30)
        XCTAssertFalse(ghosts.isEmpty, "only the sender abandons its ghost")
    }

    // ── The device's one bucket ──

    func testOneBucketForEveryBroadcast() {
        var bucket = BroadcastBucket<String>(rate: 6, burst: 2)
        XCTAssertTrue(bucket.now(0), "a cursor")
        XCTAssertTrue(bucket.now(0), "a live batch")
        XCTAssertFalse(bucket.now(0), "empty: a cursor is dropped, a batch keeps its points")
        XCTAssertTrue(BroadcastBucket<String>.waits("patch", [:]))
        XCTAssertTrue(BroadcastBucket<String>.waits("kick", [:]))
        XCTAssertTrue(BroadcastBucket<String>.waits("live", ["end": "commit"]))
        XCTAssertFalse(BroadcastBucket<String>.waits("live", ["end": false]))
        XCTAssertFalse(BroadcastBucket<String>.waits("cursor", [:]))
        bucket.queue("kick")
        XCTAssertEqual(bucket.waitMs(now: 0), 167, "whole ms, as the web")
        XCTAssertNil(bucket.release(now: 100))
        XCTAssertEqual(bucket.release(now: 167), "kick")
        XCTAssertNil(bucket.waitMs(now: 167))
    }
}
