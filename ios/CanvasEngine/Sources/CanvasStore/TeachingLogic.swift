// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import Foundation

/// The teaching tools (spec/collaboration.md §7.0–7.5), the pure part: the
/// follow state and easing, the Laser press (trail or ping), the `laser`
/// batches a device sends, the trails it plays back, and the `summon`,
/// `laser`, `ping` and `react` payloads. The twin of the web's
/// sync/teaching.ts; vectors presence.followState, presence.followEase,
/// presence.leadingDevice, presence.pingHold, presence.laserFade and
/// realtime.laserBatches. Times are passed in (ms); owners run timers.

/// `Math.round`: halves go up.
private func jsRound(_ value: Double) -> Double { (value + 0.5).rounded(.down) }

private func teachNumber(_ value: Any?) -> Double? {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { return nil }
    return n.doubleValue
}

private func isTrailId(_ id: String) -> Bool {
    id.count == 16 && id.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
}

// ── The audience topic (§7.5) ───────────────────────────────────────────

/// `board:<lower-case uuid>:<epoch>:audience`: reactions, which viewers send too.
public func audienceTopic(_ boardId: String, _ epoch: Int) -> String {
    boardTopic(boardId, epoch) + ":audience"
}

/// The SQL `board_audience_topic`: a main topic followed by `:audience`; nil otherwise.
public func parseAudienceTopic(_ topic: String) -> (boardId: String, epoch: Int)? {
    let suffix = ":audience"
    guard topic.hasSuffix(suffix) else { return nil }
    return parseBoardTopic(String(topic.dropLast(suffix.count)))
}

// ── Follow (§7.1, §7.2) ─────────────────────────────────────────────────

/// A trusted presence entry as follow sees it.
public struct FollowEntry: Equatable, Sendable {
    public var key: String
    public var userId: String
    public var role: ShareRole

    public init(key: String, userId: String, role: ShareRole) {
        self.key = key
        self.userId = userId
        self.role = role
    }
}

public enum FollowInput: Equatable, Sendable {
    /// Follow this presence key (the avatar menu).
    case follow(String)
    /// A summon from this key arrived (§7.2).
    case summon(String)
    /// The follower panned, zoomed, pressed on the board or chose Stop.
    case pan, zoom, press, stop
    /// The trusted presence entries now (this device's own left out).
    case presence([FollowEntry])
    case channel(joined: Bool)
    case teaching(on: Bool)
}

public enum FollowToast: Equatable, Sendable {
    case left(String)
    case summoned(String)
}

/// What one event does to following (§7.1 "Stopping", §7.2; the web's
/// `followReduce`). `entries` is the trusted presence seen last: a leader
/// not among them, or a viewer there, cannot be followed.
public func followReduce(
    _ following: String?, _ event: FollowInput, entries: [FollowEntry], joined: Bool, selfKey: String, teaching: Bool
) -> (following: String?, toast: FollowToast?) {
    func canLead(_ key: String) -> Bool {
        guard let entry = entries.first(where: { $0.key == key }) else { return false }
        return entry.role != .viewer && key != selfKey
    }
    switch event {
    case .follow(let key):
        guard teaching, joined, canLead(key) else { return (following, nil) }
        return (key, nil)
    case .summon(let key):
        guard teaching, joined, canLead(key) else { return (following, nil) }
        return (key, .summoned(key))
    case .pan, .zoom, .press, .stop:
        return (nil, nil)
    case .presence(let now):
        guard let following else { return (nil, nil) }
        guard let entry = now.first(where: { $0.key == following }) else { return (nil, .left(following)) }
        return entry.role == .viewer ? (nil, nil) : (following, nil)
    case .channel(let joined):
        return joined ? (following, nil) : (nil, nil)
    case .teaching(let on):
        return on ? (following, nil) : (nil, nil)
    }
}

/// The device to follow when someone chooses Follow on a person (§7.1): of
/// their entries, the one whose view arrived last (`viewAt`: key → local
/// time; ties: key); failing that, the earliest `since` (ties: key).
public func leadingDevice(_ entries: [(key: String, since: Double, userId: String)], userId: String, viewAt: [String: Double]) -> String? {
    let mine = entries.filter { $0.userId == userId }
    guard !mine.isEmpty else { return nil }
    var best: String?
    for entry in mine {
        guard let at = viewAt[entry.key] else { continue }
        if let b = best, let bAt = viewAt[b] {
            if at > bAt || (at == bAt && entry.key < b) { best = entry.key }
        } else {
            best = entry.key
        }
    }
    if let best { return best }
    return mine.sorted { $0.since != $1.since ? $0.since < $1.since : $0.key < $1.key }.first?.key
}

/// The camera at `now` while moving from `from` to `to` over `duration` ms from `start`: every field linear.
public func followEase(from: Camera, to: Camera, start: Double, duration: Double, now: Double) -> Camera {
    if duration <= 0 || now >= start + duration { return to }
    let f = max(0, (now - start) / duration)
    return Camera(x: from.x + (to.x - from.x) * f, y: from.y + (to.y - from.y) * f, zoom: from.zoom + (to.zoom - from.zoom) * f)
}

/// Whether this device leads: a trusted entry follows its key (§7.1).
public func isLeading(_ others: [PresenceEntry], selfKey: String) -> Bool {
    others.contains { $0.following == selfKey }
}

// ── Messages (§7.2–7.5) ─────────────────────────────────────────────────

/// "Bring everyone here": every receiver follows the sender.
public struct SummonMessage: Equatable, Sendable {
    public var key: String
    public var view: BoardView

    public init(key: String, view: BoardView) {
        self.key = key
        self.view = view
    }

    public var payload: [String: Any] {
        let v = view.rounded
        return ["v": 1, "key": key, "view": ["x": v.x, "y": v.y, "w": v.w, "h": v.h]]
    }

    public init?(payload: [String: Any]) {
        guard (payload["v"] as? NSNumber)?.intValue == 1, let key = payload["key"] as? String,
              let view = payload["view"] as? [String: Any], let x = teachNumber(view["x"]), let y = teachNumber(view["y"]),
              let w = teachNumber(view["w"]), let h = teachNumber(view["h"]), w >= 0, h >= 0
        else { return nil }
        self.init(key: key, view: BoardView(x: x, y: y, w: w, h: h))
    }
}

public struct PingMessage: Equatable, Sendable {
    public var key: String
    public var x: Double
    public var y: Double

    public init(key: String, x: Double, y: Double) {
        self.key = key
        self.x = x
        self.y = y
    }

    public var payload: [String: Any] { ["v": 1, "key": key, "x": round3(x), "y": round3(y)] }

    public init?(payload: [String: Any]) {
        guard (payload["v"] as? NSNumber)?.intValue == 1, let key = payload["key"] as? String,
              let x = teachNumber(payload["x"]), let y = teachNumber(payload["y"])
        else { return nil }
        self.init(key: key, x: x, y: y)
    }
}

/// The reactions: 👍 ❓ 🎉 ✋.
public enum Reaction: String, CaseIterable, Sendable {
    case thumbs, question, party, hand

    public var emoji: String {
        switch self {
        case .thumbs: return "👍"
        case .question: return "❓"
        case .party: return "🎉"
        case .hand: return "✋"
        }
    }
}

public struct ReactMessage: Equatable, Sendable {
    public var key: String
    public var reaction: Reaction

    public init(key: String, reaction: Reaction) {
        self.key = key
        self.reaction = reaction
    }

    public var payload: [String: Any] { ["v": 1, "key": key, "r": reaction.rawValue] }

    public init?(payload: [String: Any]) {
        guard (payload["v"] as? NSNumber)?.intValue == 1, let key = payload["key"] as? String,
              let reaction = (payload["r"] as? String).flatMap(Reaction.init(rawValue:))
        else { return nil }
        self.init(key: key, reaction: reaction)
    }
}

/// One `laser` batch: `[x, y, t]` points (board units, ms since `t0`); `end` false or `"commit"`.
public struct LaserMessage: Equatable, Sendable {
    public var key: String
    public var id: String
    public var n: Int
    public var t0: Double?
    public var points: [LivePoint]
    public var end: Bool

    public init(key: String, id: String, n: Int, t0: Double?, points: [LivePoint], end: Bool) {
        self.key = key
        self.id = id
        self.n = n
        self.t0 = t0
        self.points = points
        self.end = end
    }

    public var payload: [String: Any] {
        var out: [String: Any] = [
            "v": 1, "key": key, "id": id, "n": n, "points": points.map { [$0.x, $0.y, $0.t] },
            "end": end ? "commit" as Any : false as Any,
        ]
        if let t0 { out["t0"] = t0 }
        return out
    }

    public init?(payload: [String: Any]) {
        guard (payload["v"] as? NSNumber)?.intValue == 1, let key = payload["key"] as? String,
              let id = payload["id"] as? String, isTrailId(id),
              let n = teachNumber(payload["n"]), n >= 0, n == n.rounded(), n <= 9_007_199_254_740_991
        else { return nil }
        var t0: Double?
        if let raw = payload["t0"] {
            guard let value = teachNumber(raw) else { return nil }
            t0 = value
        }
        let end: Bool
        switch payload["end"] {
        case let flag as NSNumber where CFGetTypeID(flag) == CFBooleanGetTypeID() && !flag.boolValue: end = false
        case let text as String where text == "commit": end = true
        default: return nil
        }
        guard let list = payload["points"] as? [Any], list.count <= 4096 else { return nil }
        var points: [LivePoint] = []
        for item in list {
            guard let p = item as? [Any], p.count == 3, let x = teachNumber(p[0]), let y = teachNumber(p[1]), let t = teachNumber(p[2]) else { return nil }
            points.append(LivePoint(x: x, y: y, t: t))
        }
        self.init(key: key, id: id, n: Int(n), t0: t0, points: points, end: end)
    }
}

/// A random 16-hex id for a laser trail.
public func laserTrailId() -> String {
    (0..<8).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
}

// ── The Laser press (§7.3, §7.4) ────────────────────────────────────────

/// One sample of a press: local time, board units and screen points.
public struct PressSample: Sendable {
    public var at: Double
    public var board: Point
    public var screen: Point

    public init(at: Double, board: Point, screen: Point) {
        self.at = at
        self.board = board
        self.screen = screen
    }
}

/// A point of a trail: board units and ms since the press.
public struct TrailPoint: Equatable, Sendable {
    public var t: Double
    public var x: Double
    public var y: Double

    public init(t: Double, x: Double, y: Double) {
        self.t = t
        self.x = x
        self.y = y
    }
}

public enum PressEvent: Equatable, Sendable {
    /// The trail starts: every sample since the press, and `t0` (the press time).
    case start([TrailPoint], t0: Double)
    case point(TrailPoint)
    case end
    /// Held still for PING_HOLD_MS: a ping at the press point.
    case ping(Point)
}

/// One press with the Laser tool (`LaserPress`): nothing until the pointer
/// moved CURSOR_MIN_MOVE_PX screen px from where it went down (then the
/// trail starts with every sample so far), or a ping when held still for
/// PING_HOLD_MS (the rest of the press then does nothing). Released before
/// either: nothing. The owner runs `fire(now:)` at `pingAt`.
public struct LaserPress {
    private enum State { case idle, pending, trail, pinged }
    public var tuning: RealtimeTuning
    private var down: PressSample?
    private var samples: [PressSample] = []
    private var state = State.idle
    /// When a still press pings (nil: no timer).
    public private(set) var pingAt: Double?

    public init(tuning: RealtimeTuning = RealtimeTuning()) {
        self.tuning = tuning
    }

    public var active: Bool { state != .idle }
    public var trailing: Bool { state == .trail }

    public mutating func press(_ sample: PressSample) {
        cancel()
        down = sample
        samples = [sample]
        state = .pending
        pingAt = sample.at + max(0, tuning.pingHoldMs)
    }

    public mutating func move(_ sample: PressSample) -> PressEvent? {
        guard let down else { return nil }
        func t(_ s: PressSample) -> TrailPoint { TrailPoint(t: max(0, jsRound(s.at - down.at)), x: s.board.x, y: s.board.y) }
        switch state {
        case .pending:
            samples.append(sample)
            if hypot(sample.screen.x - down.screen.x, sample.screen.y - down.screen.y) < tuning.cursorMinMovePx { return nil }
            pingAt = nil
            state = .trail
            let all = samples.map(t)
            samples = []
            return .start(all, t0: down.at)
        case .trail:
            return .point(t(sample))
        default:
            return nil
        }
    }

    public mutating func release() -> PressEvent? {
        let was = state
        cancel()
        return was == .trail ? .end : nil
    }

    /// The hold's timer at or after `pingAt`.
    public mutating func fire(now: Double) -> PressEvent? {
        guard let at = pingAt, now >= at else { return nil }
        pingAt = nil
        guard state == .pending, let down else { return nil }
        state = .pinged
        return .ping(down.board)
    }

    private mutating func cancel() {
        pingAt = nil
        down = nil
        samples = []
        state = .idle
    }
}

// ── Sending a trail (§7.3) ──────────────────────────────────────────────

/// The `laser` batches of this device's trail (`LaserSender`): the `live`
/// grid (every LIVE_BATCH_MS from `t0`, only when points were added, at most
/// LIVE_MAX_POINTS), only while the gate is open. A short trail is sent: one
/// ending before its first batch goes as one batch with `end: "commit"`; a
/// trail that sent batches ends with its unsent points and `"commit"`. End
/// batches (and the ordinary ones before them when more than one batch is
/// left) wait for a token: `end()` returns them in order.
public struct LaserSender {
    private struct Trail {
        var id: String
        var n = 0
        var points: [LivePoint] = []
        var sent = 0
        var t0: Double
        var tickAt: Double
    }

    public let key: String
    public var tuning: RealtimeTuning
    private var trail: Trail?
    private var open = false
    /// When the next batch is due (nil: none).
    public private(set) var timerAt: Double?

    public init(key: String, tuning: RealtimeTuning = RealtimeTuning()) {
        self.key = key
        self.tuning = tuning
    }

    public var streaming: Bool { trail != nil && open }
    public var id: String? { trail?.id }

    public mutating func setGate(_ open: Bool, now: Double) {
        self.open = open
        if !open { timerAt = nil } else { schedule(now) }
    }

    public mutating func start(id: String, t0: Double, points: [TrailPoint], now: Double) {
        timerAt = nil
        trail = Trail(id: id, t0: t0, tickAt: t0)
        for point in points { trail!.points.append(LivePoint(x: round3(point.x), y: round3(point.y), t: jsRound(point.t))) }
        schedule(now)
    }

    public mutating func add(_ point: TrailPoint, now: Double) {
        guard trail != nil else { return }
        trail!.points.append(LivePoint(x: round3(point.x), y: round3(point.y), t: jsRound(point.t)))
        schedule(now)
    }

    /// The trail ended: the batches to queue (each waits for a token), in order.
    public mutating func end() -> [LaserMessage] {
        guard var trail else { return [] }
        timerAt = nil
        self.trail = nil
        guard open else { return [] }
        let max = Swift.max(1, tuning.liveMaxPoints)
        var rest = Array(trail.points[trail.sent...])
        if trail.n == 0 && rest.isEmpty { return [] }
        var out: [LaserMessage] = []
        while rest.count > max {
            out.append(message(trail, end: false, Array(rest[..<max])))
            trail.n += 1
            rest = Array(rest[max...])
        }
        out.append(message(trail, end: true, rest))
        return out
    }

    private mutating func schedule(_ now: Double) {
        guard let trail, timerAt == nil, open, trail.points.count > trail.sent else { return }
        let batch = max(1, tuning.liveBatchMs)
        var due = max(trail.t0 + batch, trail.tickAt + batch)
        if due < now { due = trail.t0 + ((now - trail.t0) / batch).rounded(.up) * batch }
        timerAt = due
    }

    /// The batch at `timerAt`, through `send` (false: no token, the points wait).
    public mutating func fire(now: Double, send: (LaserMessage) -> Bool) {
        guard let due = timerAt, now >= due else { return }
        timerAt = nil
        guard var trail, open else { return }
        trail.tickAt = due
        if trail.points.count > trail.sent {
            let next = min(trail.points.count, trail.sent + max(1, tuning.liveMaxPoints))
            if send(message(trail, end: false, Array(trail.points[trail.sent..<next]))) {
                trail.n += 1
                trail.sent = next
            }
        }
        self.trail = trail
        schedule(now)
    }

    private func message(_ trail: Trail, end: Bool, _ points: [LivePoint]) -> LaserMessage {
        LaserMessage(key: key, id: trail.id, n: trail.n, t0: trail.n == 0 ? trail.t0 : nil, points: points, end: end)
    }
}

// ── Playing trails back (§7.3) ──────────────────────────────────────────

/// One point of a trail as drawn: board units and its opacity (1 → 0 over LASER_FADE_MS).
public struct LaserDot: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var alpha: Double
}

public struct LaserTrail: Equatable, Sendable {
    public var id: String
    public var key: String
    public var dots: [LaserDot]
}

/// Laser trails (`LaserTrails`): others' played back like ghosts (`a0 + t +
/// lag`), this device's own drawn as its points come. Each point fades from
/// 1 to 0 over LASER_FADE_MS from when it is drawn; a trail goes when its
/// last point has faded, or GHOST_TIMEOUT_MS after its last message when
/// nothing of it was ever due.
public struct LaserTrails {
    private struct Playing {
        var a0: Double
        var dues: [Double] = []
        var id: String
        var key: String
        var lastAt: Double
        var lastN: Int
        var points: [Point] = []
    }

    public var tuning: RealtimeTuning
    private var trails: [Playing] = []

    public init(tuning: RealtimeTuning = RealtimeTuning()) {
        self.tuning = tuning
    }

    public var isEmpty: Bool { trails.isEmpty }

    /// A `laser` message from a trusted key, arriving at `now`.
    public mutating func receive(_ message: LaserMessage, now: Double) {
        let lag = max(0, tuning.livePlaybackDelayMs - tuning.liveBatchMs)
        var index = trails.firstIndex { $0.id == message.id }
        if let i = index, trails[i].key != message.key { return }
        if index == nil {
            let first = message.n == 0 ? 0 : (message.points.first?.t ?? 0)
            trails.append(Playing(a0: now - first, id: message.id, key: message.key, lastAt: now, lastN: -1))
            index = trails.count - 1
        } else if message.n <= trails[index!].lastN {
            return
        }
        let i = index!
        trails[i].lastAt = now
        trails[i].lastN = message.n
        for p in message.points {
            trails[i].points.append(Point(x: p.x, y: p.y))
            trails[i].dues.append(trails[i].a0 + p.t + lag)
        }
    }

    /// A point of this device's own trail, drawn at once.
    public mutating func own(id: String, key: String, point: Point, now: Double) {
        var index = trails.firstIndex { $0.id == id }
        if index == nil {
            trails.append(Playing(a0: now, id: id, key: key, lastAt: now, lastN: 0))
            index = trails.count - 1
        }
        trails[index!].lastAt = now
        trails[index!].points.append(point)
        trails[index!].dues.append(now)
    }

    public mutating func clear() { trails = [] }

    /// The trails at `now` (points due, with their opacity); faded and timed-out trails are dropped.
    public mutating func frame(now: Double) -> [LaserTrail] {
        let fade = max(1, tuning.laserFadeMs)
        var out: [LaserTrail] = []
        trails.removeAll { trail in
            if let last = trail.dues.last {
                return now - last >= fade && now - trail.lastAt >= fade
            }
            return now - trail.lastAt >= tuning.ghostTimeoutMs
        }
        for trail in trails {
            var dots: [LaserDot] = []
            for (i, due) in trail.dues.enumerated() {
                if due > now { break }
                let alpha = max(0, 1 - (now - due) / fade)
                dots.append(LaserDot(x: trail.points[i].x, y: trail.points[i].y, alpha: jsRound(alpha * 1000) / 1000))
            }
            if !dots.isEmpty { out.append(LaserTrail(id: trail.id, key: trail.key, dots: dots)) }
        }
        return out
    }

    /// Whether anything is (still) to be drawn.
    public var busy: Bool { !trails.isEmpty }
}

/// A ping's ring (§7.4) at `elapsed` ms of `duration`: radius (screen px) and
/// opacity, ease-out; nil when over. Reduced motion: a still 24 px ring.
public func pingRing(elapsed: Double, duration: Double, reducedMotion: Bool) -> (alpha: Double, radius: Double)? {
    guard elapsed >= 0, elapsed < duration, duration > 0 else { return nil }
    let f = elapsed / duration
    let ease = 1 - (1 - f) * (1 - f)
    return reducedMotion ? (1 - ease, 24) : (1 - ease, 40 * ease)
}

/// Pings on the board (§7.4): where, whose, when.
public struct PingRings {
    public struct Ping: Equatable, Sendable {
        public var key: String
        public var x: Double
        public var y: Double
        public var at: Double
    }

    public private(set) var pings: [Ping] = []

    public init() {}

    public var isEmpty: Bool { pings.isEmpty }

    public mutating func receive(_ message: PingMessage, now: Double) {
        pings.append(Ping(key: message.key, x: message.x, y: message.y, at: now))
    }

    /// Drops pings older than `duration`. Returns whether any went.
    @discardableResult
    public mutating func tick(now: Double, duration: Double) -> Bool {
        let before = pings.count
        pings.removeAll { now - $0.at >= duration }
        return pings.count != before
    }

    public mutating func clear() { pings = [] }
}

/// The newest reaction per person, shown for REACTION_MS (§7.5).
public struct ReactionBubbles {
    private var byUser: [String: (reaction: Reaction, at: Double)] = [:]

    public init() {}

    public mutating func receive(userId: String, _ reaction: Reaction, now: Double) {
        byUser[userId] = (reaction, now)
    }

    public func shown(userId: String, now: Double, duration: Double) -> Reaction? {
        guard let bubble = byUser[userId], now >= bubble.at, now - bubble.at < duration else { return nil }
        return bubble.reaction
    }

    /// When the next bubble goes (nil: none shown).
    public func nextExpiry(now: Double, duration: Double) -> Double? {
        byUser.values.map { $0.at + duration }.filter { $0 > now }.min()
    }

    @discardableResult
    public mutating func tick(now: Double, duration: Double) -> Bool {
        let before = byUser.count
        byUser = byUser.filter { now - $0.value.at < duration }
        return byUser.count != before
    }

    public mutating func clear() { byUser = [:] }
}
