// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import Foundation

/// What follow mode tells the board (§7.1, §7.2).
public enum FollowEvent: Equatable, Sendable {
    /// Following `leaderKey` started; `summoned`: by their "Bring everyone here".
    /// `view` is their newest view, when known (the first target).
    case started(leaderKey: String, name: String, summoned: Bool, view: BoardView?)
    /// The leader's view moved (a `cursor` from the leading key).
    case view(BoardView)
    /// Following stopped; `left`: the leader left presence ("{name} left").
    case stopped(left: Bool, name: String)
}

/// A room's teaching state (§7): the audience channel, this device's laser
/// press and trail, and what lasers, pings and reactions show.
final class TeachingRoom {
    var audience: BoardChannel?
    var press: LaserPress
    var pressTimer: Task<Void, Never>?
    var sender: LaserSender
    var senderTimer: Task<Void, Never>?
    var lasers: LaserTrails
    var pings = PingRings()
    var reactions = ReactionBubbles()
    var expiryTimer: Task<Void, Never>?
    /// When this device last reacted, and with what (its own bubble, §7.5).
    var reacted: (reaction: Reaction, at: Double)?

    init(tuning: RealtimeTuning) {
        press = LaserPress(tuning: tuning)
        sender = LaserSender(key: "", tuning: tuning)
        lasers = LaserTrails(tuning: tuning)
    }
}

/// Follow mode and the teaching tools on the open board's channel
/// (spec/collaboration.md §7): `summon`, `laser` and `ping` on the board
/// topic, `react` on `board:<id>:<epoch>:audience`. The twin of the web's
/// store/liveTeaching.ts.
extension LiveSync {
    /// `teaching_enabled` (§4.8): follow mode and the tools at all.
    var teachingOn: Bool { deps.tuning().teachingEnabled }

    // ── The audience topic (§7.5) ───────────────────────────────────────

    func joinAudience(_ room: Room) {
        room.teach.sender = LaserSender(key: selfKey, tuning: deps.tuning())
        room.teach.press = LaserPress(tuning: deps.tuning())
        guard teachingOn, let transport = deps.transport else { return }
        room.teach.audience = transport.join(
            topic: audienceTopic(room.boardId, room.epoch), presenceKey: "", presence: nil,
            handlers: ChannelHandlers(onMessage: { [weak self, weak room] event, payload in
                guard let self, let room, self.room === room, event == "react" else { return }
                self.receiveReact(room, payload)
            })
        )
    }

    func leaveTeaching(_ room: Room) {
        let teach = room.teach
        teach.pressTimer?.cancel()
        teach.senderTimer?.cancel()
        teach.expiryTimer?.cancel()
        teach.audience?.leave()
        teach.audience = nil
        _ = teach.press.release()
        _ = teach.sender.end()
        let hadAny = teach.lasers.busy || !teach.pings.isEmpty
        teach.lasers.clear()
        teach.pings.clear()
        teach.reactions.clear()
        reduceFollow(.channel(joined: false))
        if hadAny { teachingChanged() }
    }

    /// The board channel dropped: what others showed goes, following stops.
    func teachingDropped(_ room: Room) {
        reduceFollow(.channel(joined: false))
        guard room.teach.lasers.busy || !room.teach.pings.isEmpty else { return }
        room.teach.lasers.clear()
        room.teach.pings.clear()
        teachingChanged()
    }

    // ── Listeners ───────────────────────────────────────────────────────

    /// Tells `listener` whenever a laser, ping or reaction arrives or goes.
    public func subscribeTeaching(_ listener: @escaping () -> Void) -> () -> Void {
        let id = UUID()
        teachListeners[id] = listener
        return { [weak self] in self?.teachListeners[id] = nil }
    }

    func teachingChanged() {
        for listener in teachListeners.values { listener() }
    }

    // ── Who may do what (§7.0) ──────────────────────────────────────────

    private func joinedRoom(_ id: String) -> Room? {
        guard teachingOn, deps.tuning().liveEnabled, let room, room.boardId == id, room.channel?.state == .joined else { return nil }
        return room
    }

    /// The Laser, ping and Bring everyone here: owner or editor that broadcasts.
    public func canTeach(_ id: String) -> Bool {
        guard let room = joinedRoom(id) else { return false }
        return !room.access.readOnly
    }

    /// The reaction button (§7.5): anyone, viewers too, while the audience topic is joined.
    public func canReact(_ id: String) -> Bool {
        guard let room = joinedRoom(id) else { return false }
        return room.teach.audience?.state == .joined
    }

    /// Whether the reactions are waiting out REACTION_MIN_MS after this device's last one.
    public func reactionsResting(_ id: String) -> Bool {
        guard let room, room.boardId == id, let last = room.teach.reacted else { return false }
        return deps.now() - last.at < deps.tuning().reactionMinMs
    }

    // ── Receiving ───────────────────────────────────────────────────────

    private func trustedOther(_ room: Room, _ key: String) -> PresenceEntry? {
        guard key != selfKey else { return nil }
        return others(room.boardId).first { $0.key == key }
    }

    func receiveTeaching(_ room: Room, _ event: String, _ payload: [String: Any]) {
        guard teachingOn else { return }
        let now = deps.now()
        switch event {
        case "summon":
            guard let message = SummonMessage(payload: payload), trustedOther(room, message.key) != nil else { return }
            summonView = message.view
            reduceFollow(.summon(message.key))
            summonView = nil
        case "laser":
            guard let message = LaserMessage(payload: payload), let entry = trustedOther(room, message.key) else { return }
            room.teach.lasers.tuning = deps.tuning()
            room.teach.lasers.receive(message, now: now)
            if message.end { laserTrailsEnded += 1 }
            // The sender's arrow moves to the batch's last point (§7.3).
            if let last = message.points.last {
                let tuning = deps.tuning()
                room.cursors[entry.key] = RemoteCursor.live(
                    room.cursors[entry.key], key: entry.key, tip: CursorTip(x: last.x, y: last.y, hover: false), now: now,
                    batchMs: tuning.liveBatchMs, cursorDurationMs: 1000 / max(0.001, tuning.cursorHz)
                )
                changed()
            }
            scheduleTeachExpiry(room)
            teachingChanged()
        case "ping":
            guard let message = PingMessage(payload: payload), trustedOther(room, message.key) != nil else { return }
            room.teach.pings.receive(message, now: now)
            pingsReceived += 1
            scheduleTeachExpiry(room)
            teachingChanged()
        default:
            break
        }
    }

    private func receiveReact(_ room: Room, _ payload: [String: Any]) {
        guard teachingOn, let message = ReactMessage(payload: payload), let entry = trustedOther(room, message.key) else { return }
        room.teach.reactions.receive(userId: entry.userId, message.reaction, now: deps.now())
        scheduleTeachExpiry(room)
        teachingChanged()
    }

    /// Trails, pings and bubbles go even when nothing draws them.
    func scheduleTeachExpiry(_ room: Room) {
        let teach = room.teach
        teach.expiryTimer?.cancel()
        teach.expiryTimer = nil
        let tuning = deps.tuning()
        let now = deps.now()
        let ownBubble = teach.reacted.map { $0.at + max(tuning.reactionMs, tuning.reactionMinMs) }.flatMap { $0 > now ? $0 : nil }
        let next = [
            teach.lasers.busy || !teach.pings.isEmpty ? now + 250 : nil,
            teach.reactions.nextExpiry(now: now, duration: tuning.reactionMs), ownBubble,
        ].compactMap { $0 }.min()
        guard let next else { return }
        teach.expiryTimer = Task { @MainActor [weak self, weak room] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, next - now) * 1_000_000))
            guard !Task.isCancelled, let self, let room, self.room === room else { return }
            room.teach.expiryTimer = nil
            let at = self.deps.now(), t = self.deps.tuning()
            let hadLasers = room.teach.lasers.busy
            _ = room.teach.lasers.frame(now: at)
            let a = hadLasers != room.teach.lasers.busy
            let b = room.teach.pings.tick(now: at, duration: t.pingMs)
            let c = room.teach.reactions.tick(now: at, duration: t.reactionMs)
            if a || b || c || ownBubble.map({ at >= $0 }) == true { self.teachingChanged() }
            self.scheduleTeachExpiry(room)
        }
    }

    // ── What the board draws ────────────────────────────────────────────

    /// Laser trails (others' and this device's) and live pings at `now`.
    public func teaching(_ id: String, now: Double) -> (lasers: [LaserTrail], pings: [PingRings.Ping]) {
        guard let room, room.boardId == id else { return ([], []) }
        room.teach.lasers.tuning = deps.tuning()
        let duration = deps.tuning().pingMs
        return (room.teach.lasers.frame(now: now), room.teach.pings.pings.filter { now - $0.at < duration && now >= $0.at })
    }

    /// Whether lasers or pings still change (the layer keeps its display link).
    public func teachingAnimating(_ id: String, now: Double) -> Bool {
        guard let room, room.boardId == id else { return false }
        return room.teach.lasers.busy || room.teach.pings.pings.contains { now - $0.at < deps.tuning().pingMs }
    }

    /// The colour index of a presence key (this device's own included).
    public func colourOf(_ id: String, key: String) -> Int {
        if key == selfKey { return deps.profile()?.colour ?? defaultColour(deps.userId) }
        return others(id).first { $0.key == key }?.colourIndex ?? 0
    }

    /// The reaction bubble on a person's avatar now (§7.5).
    public func reaction(_ id: String, userId: String) -> Reaction? {
        guard let room, room.boardId == id else { return nil }
        return room.teach.reactions.shown(userId: userId, now: deps.now(), duration: deps.tuning().reactionMs)
    }

    /// This device's own reaction, shown on the reaction button for REACTION_MS.
    public func ownReaction(_ id: String) -> Reaction? {
        guard let room, room.boardId == id, let last = room.teach.reacted, deps.now() - last.at < deps.tuning().reactionMs else { return nil }
        return last.reaction
    }

    // ── Sending: reactions (§7.5) ───────────────────────────────────────

    /// Sends a reaction on the audience topic (at most one per REACTION_MIN_MS). False: not sent.
    @discardableResult
    public func react(_ id: String, _ reaction: Reaction) -> Bool {
        guard canReact(id), !reactionsResting(id), let room else { return false }
        room.teach.reacted = (reaction, deps.now())
        let sent = room.teach.audience?.send("react", ReactMessage(key: selfKey, reaction: reaction).payload) == true
        scheduleTeachExpiry(room)
        teachingChanged()
        return sent
    }

    // ── Sending: the Laser press, trail and ping (§7.3, §7.4) ───────────

    /// The laser gate: the `live` gate without `live_strokes`, with teaching on.
    func updateLaserGate(_ room: Room) {
        let open = teachingOn && room.channel?.state == .joined && !room.peers.isEmpty && !room.access.readOnly && isVisible
        room.teach.sender.tuning = deps.tuning()
        room.teach.sender.setGate(open, now: deps.now())
        scheduleLaser(room)
    }

    /// Whether this device's trail is streaming (the cursor's `drawing` gate).
    var laserStreaming: Bool { room?.teach.sender.streaming ?? false }

    /// A press with the Laser tool went down (board units and screen points).
    public func laserPress(_ id: String, board: Point, screen: Point) {
        guard canTeach(id), let room else { return }
        room.teach.press.tuning = deps.tuning()
        room.teach.press.press(PressSample(at: deps.now(), board: board, screen: screen))
        schedulePing(room)
    }

    /// The press moved.
    public func laserMove(_ id: String, board: Point, screen: Point) {
        guard let room, room.boardId == id, let event = room.teach.press.move(PressSample(at: deps.now(), board: board, screen: screen)) else { return }
        if room.teach.press.trailing { room.teach.pressTimer?.cancel() }
        pressEvent(room, event)
    }

    /// The press ended (lifted, cancelled, a second finger).
    public func laserRelease(_ id: String) {
        guard let room, room.boardId == id else { return }
        room.teach.pressTimer?.cancel()
        if let event = room.teach.press.release() { pressEvent(room, event) }
    }

    /// Whether a Laser press is down (it takes the touch).
    public func laserPressing(_ id: String) -> Bool {
        guard let room, room.boardId == id else { return false }
        return room.teach.press.active
    }

    private func schedulePing(_ room: Room) {
        room.teach.pressTimer?.cancel()
        guard let at = room.teach.press.pingAt else { return }
        let wait = max(0, at - deps.now())
        room.teach.pressTimer = Task { @MainActor [weak self, weak room] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000))
            guard !Task.isCancelled, let self, let room, self.room === room else { return }
            if let event = room.teach.press.fire(now: max(self.deps.now(), at)) { self.pressEvent(room, event) }
        }
    }

    /// Tests: the hold's timer now.
    public func firePingNow() {
        guard let room, let at = room.teach.press.pingAt else { return }
        room.teach.pressTimer?.cancel()
        if let event = room.teach.press.fire(now: max(deps.now(), at)) { pressEvent(room, event) }
    }

    private func pressEvent(_ room: Room, _ event: PressEvent) {
        let now = deps.now()
        let teach = room.teach
        teach.sender.tuning = deps.tuning()
        teach.lasers.tuning = deps.tuning()
        switch event {
        case .start(let points, let t0):
            let trailId = laserTrailId()
            teach.sender.start(id: trailId, t0: t0, points: points, now: now)
            for p in points { teach.lasers.own(id: trailId, key: selfKey, point: Point(x: p.x, y: p.y), now: now) }
            updateGate(room)
        case .point(let p):
            teach.sender.add(p, now: now)
            if let trailId = teach.sender.id { teach.lasers.own(id: trailId, key: selfKey, point: Point(x: p.x, y: p.y), now: now) }
        case .end:
            teach.senderTimer?.cancel()
            teach.senderTimer = nil
            for message in teach.sender.end() { room.channel?.send("laser", message.payload) }
            updateGate(room)
        case .ping(let at):
            let message = PingMessage(key: selfKey, x: at.x, y: at.y)
            room.channel?.send("ping", message.payload)
            teach.pings.receive(message, now: now)
        }
        scheduleLaser(room)
        scheduleTeachExpiry(room)
        teachingChanged()
    }

    private func scheduleLaser(_ room: Room) {
        let teach = room.teach
        guard teach.senderTimer == nil, let at = teach.sender.timerAt else { return }
        let wait = max(0, at - deps.now())
        teach.senderTimer = Task { @MainActor [weak self, weak room] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000))
            guard !Task.isCancelled, let self, let room, self.room === room else { return }
            room.teach.senderTimer = nil
            self.fireLaser(room, now: max(self.deps.now(), at))
        }
    }

    private func fireLaser(_ room: Room, now: Double) {
        room.teach.sender.fire(now: now) { room.channel?.send("laser", $0.payload) == true }
        scheduleLaser(room)
    }

    /// Tests: run the next laser batch now.
    public func fireLaserNow() {
        guard let room, let at = room.teach.sender.timerAt else { return }
        room.teach.senderTimer?.cancel()
        room.teach.senderTimer = nil
        fireLaser(room, now: max(deps.now(), at))
    }

    // ── Follow mode (§7.1, §7.2) ────────────────────────────────────────

    /// The presence key this device follows (nil: none).
    public var following: String? { followKey }

    private func followEntries() -> [FollowEntry] {
        guard let room else { return [] }
        return others(room.boardId).map { FollowEntry(key: $0.key, userId: $0.userId, role: $0.role) }
    }

    /// Runs the follow reducer (§7.1) and tells the board what changed.
    func reduceFollow(_ event: FollowInput) {
        let joined = room?.channel?.state == .joined
        let entries: [FollowEntry]
        if case .presence(let now) = event { entries = followSeen } else { entries = joined ? followEntries() : followSeen }
        let before = followKey
        let result = followReduce(before, event, entries: entries, joined: joined, selfKey: selfKey, teaching: teachingOn)
        if case .presence(let now) = event { followSeen = now }
        guard result.following != before || result.toast != nil else { return }
        followKey = result.following
        if before != nil && result.following != before {
            var left = false
            if case .left? = result.toast { left = true }
            onFollow?(.stopped(left: left, name: followName))
        }
        if let key = result.following, key != before {
            let entry = others(room?.boardId ?? "").first { $0.key == key }
            followName = entry?.displayName ?? ""
            var summoned = false
            if case .summoned? = result.toast { summoned = true }
            let known = summonView ?? room?.cursors[key].flatMap { $0.hasView ? $0.message.view : nil }
            onFollow?(.started(leaderKey: key, name: followName, summoned: summoned, view: known))
        }
        retrack()
        changed()
    }

    /// Follow a person (the avatar menu): their leading device (§7.1).
    public func follow(_ id: String, userId: String) {
        guard let room, room.boardId == id else { return }
        var viewAt: [String: Double] = [:]
        for (key, cursor) in room.cursors where cursor.hasView { viewAt[key] = cursor.at }
        let entries = others(id).map { (key: $0.key, since: $0.since, userId: $0.userId) }
        guard let key = leadingDevice(entries, userId: userId, viewAt: viewAt) else { return }
        reduceFollow(.follow(key))
    }

    /// Whether Follow shows for a person: owner or editor, teaching on, joined.
    public func canFollow(_ id: String, userId: String) -> Bool {
        joinedRoom(id) != nil && others(id).contains { $0.userId == userId && $0.role != .viewer }
    }

    /// Following stopped by this person: pan, zoom, press or Stop.
    public func stopFollowing(_ reason: FollowInput = .stop) {
        reduceFollow(reason)
    }

    /// The trusted presence changed: the leader may have left or become a viewer.
    func followPresenceChanged(_ room: Room) {
        guard room.channel?.state == .joined else { return }
        reduceFollow(.presence(followEntries()))
    }

    /// "Bring everyone here" (§7.2): owner or editor, with this view, when anyone else is here.
    @discardableResult
    public func summon(_ id: String, view: BoardView) -> Bool {
        guard canTeach(id), let room, !room.peers.isEmpty else { return false }
        if followKey != nil { reduceFollow(.stop) }
        return room.channel?.send("summon", SummonMessage(key: selfKey, view: view).payload) == true
    }

    /// Whether anyone follows this device now (its cursor then leads, §7.1).
    public func leading(_ id: String) -> Bool {
        teachingOn && isLeading(others(id), selfKey: selfKey)
    }

    /// Who follows this device (trusted entries): "{n} following you".
    public func followers(_ id: String) -> [PresenceEntry] {
        others(id).filter { $0.following == selfKey }
    }
}
