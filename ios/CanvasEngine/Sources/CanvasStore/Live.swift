// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import Foundation

/// Pushed sync of the open board (spec/collaboration.md §4.1–§4.5): one
/// channel `board:<id>:<epoch>` while a shared board is open and visible,
/// `patch` broadcasts after this device stores a patch, merging others'
/// patches as they arrive, catching up on gaps and on every (re)join, and
/// following `rotate` and `kick`. Postgres stays the source of truth: every
/// message is a hint the change check would also find. Phase 2 adds this
/// device's presence entry, others' entries (§4.6), `cursor` messages
/// (§4.3), the live-editor limit (§6.1) and the soft lock (§6.2). Phase 3
/// streams this device's stroke in progress as `live` batches (§4.3) and
/// keeps others' as ghosts (§6.3). Mirrors the web's sync/live.ts.
@MainActor
public final class LiveSync {
    public struct Deps {
        public var transport: RealtimeTransport?
        public var userId: String
        public var device: String
        public var boards: BoardStore
        /// `board_access`, acted on by the account (nil: not reached).
        public var access: (String) async -> BoardAccess?
        /// Whether the board has other people on it (§4.1 "When a device joins").
        public var isShared: (String) -> Bool
        public var tuning: () -> RealtimeTuning
        /// The clock (ms); tests move it.
        public var now: () -> Double
        /// This account's profile, for its presence entry (§4.6).
        public var profile: () -> Profile?
        /// `node_people` of a board: the names, colours and roles shown (§4.6). Nil when not reached.
        public var people: (String) async -> [SharePerson]?
        /// `share_max_live_editors` (nil: no limit).
        public var maxLiveEditors: () -> Int?
        /// The live-editor limit started or stopped holding this device back (§6.1).
        public var limitChanged: () -> Void

        public init(
            transport: RealtimeTransport?, userId: String, device: String, boards: BoardStore, access: @escaping (String) async -> BoardAccess?,
            isShared: @escaping (String) -> Bool, tuning: @escaping () -> RealtimeTuning, now: @escaping () -> Double = nowMs,
            profile: @escaping () -> Profile? = { nil }, people: @escaping (String) async -> [SharePerson]? = { _ in nil },
            maxLiveEditors: @escaping () -> Int? = { 10 }, limitChanged: @escaping () -> Void = {}
        ) {
            self.profile = profile
            self.people = people
            self.maxLiveEditors = maxLiveEditors
            self.limitChanged = limitChanged
            self.transport = transport
            self.userId = userId
            self.device = device
            self.boards = boards
            self.access = access
            self.isShared = isShared
            self.tuning = tuning
            self.now = now
        }
    }

    final class Room {
        let boardId: String
        var epoch: Int
        var channel: BoardChannel?
        var throttle: PatchThrottle
        var flushTimer: Task<Void, Never>?
        var gapTimer: Task<Void, Never>?
        var lastCheck = 0.0
        // ── Presence (§4.6) ──
        var access: BoardAccess
        var since: Double
        var tracker: PresenceThrottle
        var trackTimer: Task<Void, Never>?
        /// Everyone else's entries as the channel has them (untrusted).
        var peers: [PresenceEntry] = []
        /// `node_people` by user id, once read.
        var people: PresencePeople?
        var peopleAskedAt = -Double.infinity
        var cursor: CursorSender
        var cursorTimer: Task<Void, Never>?
        var cursors: [String: RemoteCursor] = [:]
        var limited = false
        // ── Live strokes (§4.3 `live`, §6.3) ──
        var batcher: LiveBatcher
        var liveTimer: Task<Void, Never>?
        var ghosts: GhostStrokes
        var ghostTimer: Task<Void, Never>?
        // ── Follow mode and teaching tools (§7) ──
        var teach: TeachingRoom

        init(boardId: String, epoch: Int, throttle: PatchThrottle, access: BoardAccess, since: Double, tuning: RealtimeTuning) {
            self.boardId = boardId
            self.epoch = epoch
            self.throttle = throttle
            self.access = access
            self.since = since
            tracker = PresenceThrottle(minMs: tuning.presenceMinMs)
            cursor = CursorSender(key: "", tuning: tuning)
            batcher = LiveBatcher(key: "", tuning: tuning)
            ghosts = GhostStrokes(tuning: tuning)
            teach = TeachingRoom(tuning: tuning)
        }
    }

    var room: Room?
    private var hiddenTimer: Task<Void, Never>?
    /// The board the page has open (it may have no channel).
    public private(set) var openId: String?
    private var lastCheck = 0.0
    let deps: Deps
    /// What this device's entry says beyond who it is (§4.6), kept across rooms.
    private var tool = "draw"
    private var editingTextId: String?
    private var visible = true
    private var listeners: [UUID: () -> Void] = [:]
    private var cursorListeners: [UUID: () -> Void] = [:]
    private var ghostListeners: [UUID: () -> Void] = [:]
    /// This device's stroke in progress: its id and how many freehand points went to the batcher.
    private var drawing: (boardId: String, strokeId: String, count: Int)?
    /// The last pointer position over the board (board units): the `tip` of a live batch.
    private var lastPointer: (x: Double, y: Double)?
    /// The presence key this device follows (§7.1), kept across a rejoin of the same board.
    var followKey: String?
    /// The leader's name, kept for "{name} left".
    var followName = ""
    /// The trusted entries follow saw last (the reducer keeps none).
    var followSeen: [FollowEntry] = []
    /// A summon's view while its event runs: the first target.
    var summonView: BoardView?
    var teachListeners: [UUID: () -> Void] = [:]
    /// Follow mode starting, moving and stopping (§7.1), for the board's camera.
    public var onFollow: ((FollowEvent) -> Void)?
    /// Others' laser trails that arrived ended (`end` "commit"), and others'
    /// pings that arrived, since the account started (what a test reads).
    public internal(set) var laserTrailsEnded = 0
    public internal(set) var pingsReceived = 0

    public init(_ deps: Deps) {
        self.deps = deps
        // A merged record replaces its ghost in the same turn (§6.3).
        deps.boards.onMerged = { [weak self] boardId, ids in self?.merged(boardId, ids) }
    }

    /// The channel's state for the open board (nil: none).
    public var state: ChannelState? { room?.channel?.state }

    public func joined(_ id: String) -> Bool { room?.boardId == id && room?.channel?.state == .joined }

    /// Presence entries of others on the open board's channel, trusted or not (the test bridge).
    public var peerCount: Int { room?.peers.count ?? 0 }

    // ── Opening and closing ─────────────────────────────────────────────

    /// The page opened a board (and shows it): join its channel when it is
    /// shared and this device is in its live set.
    public func open(_ id: String) {
        if openId != id { close(openId ?? "") }
        openId = id
        Task { await self.connect(id) }
    }

    private func connect(_ id: String) async {
        guard deps.transport != nil, openId == id, room == nil, deps.isShared(id) else { return }
        guard let access = await deps.access(id), openId == id, room == nil else { return }
        // `live_enabled: false` keeps every client off the channel (polling only).
        guard access.state != .gone, access.liveEligible, deps.tuning().liveEnabled, let epoch = access.epoch, deps.isShared(id) else { return }
        join(id, epoch, access)
    }

    private func join(_ id: String, _ epoch: Int, _ access: BoardAccess) {
        guard let transport = deps.transport else { return }
        let tuning = deps.tuning()
        let previous = room?.boardId == id ? room : nil
        let next = Room(
            boardId: id, epoch: epoch, throttle: PatchThrottle(minMs: tuning.patchBroadcastMinMs, maxBody: tuning.patchBroadcastMax),
            access: access, since: previous?.since ?? deps.now(), tuning: tuning
        )
        if let previous {
            next.throttle = previous.throttle
            next.people = previous.people
        }
        room = next
        next.cursor = CursorSender(key: "\(deps.userId):\(deps.device)", tuning: tuning)
        next.batcher = LiveBatcher(key: "\(deps.userId):\(deps.device)", tuning: tuning)
        let presence = ownEntry(next).json
        next.tracker.rejoined(presence, now: deps.now())
        next.channel = transport.join(
            topic: boardTopic(id, epoch), presenceKey: "\(deps.userId):\(deps.device)", presence: presence,
            handlers: ChannelHandlers(
                onMessage: { [weak self, weak next] event, payload in
                    guard let self, let next, self.room === next else { return }
                    self.message(next, event, payload)
                },
                onPresence: { [weak self, weak next] peers in
                    guard let self, let next, self.room === next else { return }
                    self.presenceChanged(next, peers)
                },
                onState: { [weak self, weak next] state in
                    guard let self, let next, self.room === next else { return }
                    self.stateChanged(next, state)
                }
            )
        )
        joinAudience(next)
    }

    /// The page closed the board: leave its channel.
    public func close(_ id: String) {
        guard room?.boardId == id || openId == id else { return }
        if openId == id { openId = nil }
        if let room, room.boardId == id { leave(room) }
    }

    public func closeAll() {
        openId = nil
        if let room { leave(room) }
    }

    private func leave(_ room: Room) {
        room.flushTimer?.cancel()
        room.gapTimer?.cancel()
        room.trackTimer?.cancel()
        room.cursorTimer?.cancel()
        room.liveTimer?.cancel()
        room.ghostTimer?.cancel()
        leaveTeaching(room)
        if drawing?.boardId == room.boardId { drawing = nil }
        let hadGhosts = !room.ghosts.isEmpty
        room.ghosts.clear()
        room.channel?.leave()
        if self.room === room {
            self.room = nil
            let wasLimited = room.limited
            room.limited = false
            changed()
            if wasLimited { deps.limitChanged() }
            if hadGhosts { ghostsChanged() }
        }
    }

    /// The app left the front: the channel is left after HIDDEN_LEAVE_MS.
    public func hidden() {
        visible = false
        if let room { updateGate(room) }
        hiddenTimer?.cancel()
        let wait = deps.tuning().hiddenLeaveMs
        hiddenTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000))
            guard !Task.isCancelled, let self, let room = self.room else { return }
            self.leave(room)
        }
    }

    /// The app came back: rejoin (and catch up) if the channel was left.
    public func front() {
        visible = true
        hiddenTimer?.cancel()
        hiddenTimer = nil
        if let room { updateGate(room) }
        if let id = openId, room == nil { Task { await self.connect(id) } }
    }

    // ── The change check (§4.4) ─────────────────────────────────────────

    /// Whether the open board's change check is due: every 30 s (the app's
    /// timer) while not joined, every LIVE_RESYNC_MS while joined.
    public func dueForCheck() -> Bool {
        guard let id = openId, joined(id) else { return true }
        return deps.now() - lastCheck >= deps.tuning().liveResyncMs
    }

    /// The open board was checked; also rejoins when the epoch moved on.
    public func checked(_ id: String) {
        lastCheck = deps.now()
        if openId == id, room == nil { Task { await self.connect(id) } }
    }

    // ── Sending (§4.3) ──────────────────────────────────────────────────

    /// This device stored a patch of the board (`append_patch` answered with a new seq).
    public func patchStored(_ id: String, _ seq: Int, _ body: [UInt8]) {
        guard let room, room.boardId == id else { return }
        if let message = room.throttle.stored(seq: seq, body: toBase64(body), now: deps.now()) {
            room.channel?.send("patch", message.payload)
            return
        }
        scheduleFlush(room)
    }

    private func scheduleFlush(_ room: Room) {
        guard room.flushTimer == nil, let due = room.throttle.due else { return }
        let wait = max(0, due - deps.now())
        room.flushTimer = Task { @MainActor [weak self, weak room] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000))
            guard !Task.isCancelled, let self, let room else { return }
            room.flushTimer = nil
            self.flush(room)
        }
    }

    /// Send what waited for the 2 s mark (also the tests' clock).
    private func flush(_ room: Room) {
        if let message = room.throttle.flush(now: deps.now()) {
            room.channel?.send("patch", message.payload)
        } else if room.throttle.due != nil {
            scheduleFlush(room)
        }
    }

    /// Tests: send whatever waits as if its time had come.
    public func flushNow() {
        guard let room else { return }
        room.flushTimer?.cancel()
        room.flushTimer = nil
        if let message = room.throttle.flush(now: max(deps.now(), room.throttle.due ?? 0)) { room.channel?.send("patch", message.payload) }
    }

    // ── Receiving (§4.3, §4.4) ──────────────────────────────────────────

    private func stateChanged(_ room: Room, _ state: ChannelState) {
        if state != .joined {
            room.peers = []
            teachingDropped(room)
            if !room.ghosts.isEmpty {
                room.ghosts.clear()
                ghostsChanged()
            }
        }
        updateLimit(room)
        updateGate(room)
        changed()
        switch state {
        case .joined:
            // Catch up once the join is confirmed: first join, reconnect, rotation.
            Task { try? await self.deps.boards.check(room.boardId) }
        case .denied:
            // Not retried; the server says what is left (§4.7, §8.1).
            leave(room)
            Task { _ = await self.deps.access(room.boardId) }
        case .joining, .closed:
            break
        }
    }

    private func message(_ room: Room, _ event: String, _ payload: [String: Any]) {
        guard (payload["v"] as? NSNumber)?.intValue == 1 else { return }
        switch event {
        case "patch":
            guard let seq = (payload["seq"] as? NSNumber)?.intValue else { return }
            let body = (payload["patch_b64"] as? String).map(fromBase64)
            Task {
                let decision = await self.deps.boards.receivePatch(room.boardId, seq: seq, body: body)
                if decision == .catchUp { self.scheduleCatchUp(room) }
            }
        case "rotate":
            Task { await self.rotate(room, (payload["epoch"] as? NSNumber)?.intValue) }
        case "kick":
            let user = payload["userId"] as? String
            guard user == "*" || user == deps.userId else { return }
            Task { _ = await self.deps.access(room.boardId) }
        case "cursor":
            receiveCursor(room, payload)
        case "live":
            receiveLive(room, payload)
        case "summon", "laser", "ping":
            receiveTeaching(room, event, payload)
        default:
            break
        }
    }

    /// A gap: one `board_changes` after GAP_WAIT_MS; patches that arrive
    /// meanwhile and fill it make the call find nothing new.
    private func scheduleCatchUp(_ room: Room) {
        guard room.gapTimer == nil else { return }
        let wait = deps.tuning().gapWaitMs
        room.gapTimer = Task { @MainActor [weak self, weak room] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000))
            guard !Task.isCancelled, let self, let room else { return }
            room.gapTimer = nil
            try? await self.deps.boards.check(room.boardId)
        }
    }

    /// `rotate {epoch}` on the old topic: ask the server, then move to the new one.
    private func rotate(_ room: Room, _ epoch: Int?) async {
        guard let access = await deps.access(room.boardId), self.room === room else { return }
        guard access.state != .gone, let current = access.epoch else {
            leave(room)
            return
        }
        if current == room.epoch && epoch != nil && epoch != current { return }
        leave(room)
        if access.liveEligible, openId == room.boardId { join(room.boardId, current, access) }
    }

    // ── Presence (§4.6, §6.1, §6.2) ─────────────────────────────────────

    /// Tells `listener` whenever others' presence or cursors change. Returns the unsubscribe.
    public func subscribe(_ listener: @escaping () -> Void) -> () -> Void {
        let id = UUID()
        listeners[id] = listener
        return { [weak self] in self?.listeners[id] = nil }
    }

    /// Whether the app is in front.
    var isVisible: Bool { visible }

    func changed() {
        for listener in listeners.values { listener() }
        cursorsChanged()
    }

    /// Tells `listener` whenever a cursor arrives (and on every presence change).
    public func subscribeCursors(_ listener: @escaping () -> Void) -> () -> Void {
        let id = UUID()
        cursorListeners[id] = listener
        return { [weak self] in self?.cursorListeners[id] = nil }
    }

    private func cursorsChanged() {
        for listener in cursorListeners.values { listener() }
    }

    /// The constants in force (§4.8).
    public var tuning: RealtimeTuning { deps.tuning() }

    /// This account's user id and the device's presence key.
    public var userId: String { deps.userId }
    public var selfKey: String { "\(deps.userId):\(deps.device)" }

    /// The clock the cursors' times are on (ms).
    public func now() -> Double { deps.now() }

    /// This device's entry for a room.
    func ownEntry(_ room: Room) -> PresenceEntry {
        let profile = deps.profile()
        return PresenceEntry(
            userId: deps.userId, deviceId: deps.device, displayName: profile?.displayName ?? "",
            colourIndex: profile?.colour ?? defaultColour(deps.userId), device: "ipad", role: room.access.role ?? .viewer,
            editingTextId: editingTextId, tool: tool, since: room.since, following: followKey
        )
    }

    /// The board's tool or the text box being edited changed: the entry is
    /// tracked again, at most once per PRESENCE_MIN_MS (§4.6).
    public func setLocal(tool: String, editingTextId: String?) {
        guard tool != self.tool || editingTextId != self.editingTextId else { return }
        self.tool = tool
        self.editingTextId = editingTextId
        retrack()
    }

    /// The account's profile changed, or the room's access: track again.
    public func retrack() {
        guard let room, room.channel?.state == .joined else { return }
        if let presence = room.tracker.change(ownEntry(room).json, now: deps.now()) {
            room.channel?.track(presence)
        } else {
            scheduleTrack(room)
        }
    }

    private func scheduleTrack(_ room: Room) {
        guard room.trackTimer == nil, let due = room.tracker.due else { return }
        let wait = max(0, due - deps.now())
        room.trackTimer = Task { @MainActor [weak self, weak room] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000))
            guard !Task.isCancelled, let self, let room, self.room === room else { return }
            room.trackTimer = nil
            if let presence = room.tracker.flush(now: max(self.deps.now(), due)) { room.channel?.track(presence) }
        }
    }

    /// What `board_access` said now (the role can change without a new topic).
    public func updateAccess(_ id: String, _ access: BoardAccess) {
        guard let room, room.boardId == id, access.state != .gone, access != room.access else { return }
        room.access = access
        retrack()
        updateLimit(room)
        updateGate(room)
    }

    private func presenceChanged(_ room: Room, _ raw: [[String: Any]]) {
        room.peers = raw.compactMap(PresenceEntry.init(json:)).filter { $0.key != "\(deps.userId):\(deps.device)" }
        let keys = Set(room.peers.map(\.key))
        room.cursors = room.cursors.filter { keys.contains($0.key) }
        // A ghost of someone who left stays until its timeout: their patch may still be on its way.
        // Someone node_people did not list (a new member, or not read yet): read it again, at most every 10 s.
        let unknown = room.people.map { people in room.peers.contains { people[$0.userId] == nil } } ?? true
        if unknown && !room.peers.isEmpty && deps.now() - room.peopleAskedAt >= 5000 { loadPeople(room) }
        updateLimit(room)
        updateGate(room)
        followPresenceChanged(room)
        changed()
    }

    private func loadPeople(_ room: Room) {
        room.peopleAskedAt = deps.now()
        Task {
            guard let list = await self.deps.people(room.boardId), self.room === room else { return }
            var people: PresencePeople = [:]
            for person in list where !person.invited {
                guard let id = person.userId else { continue }
                people[id] = (person.displayName, person.colour, person.role)
            }
            room.people = people
            self.updateLimit(room)
            self.changed()
        }
    }

    /// Everyone else on the open board's channel, with names, colours and
    /// roles from `node_people` (§4.6). Empty unless joined.
    public func others(_ id: String) -> [PresenceEntry] {
        guard let room, room.boardId == id, room.channel?.state == .joined else { return [] }
        return trustedEntries(room.peers, people: room.people)
    }

    /// Whether anyone else is on the board's channel: the outbox's delay is
    /// LIVE_UPLOAD_MS then (§4.5). Counts untrusted entries too.
    public func othersPresent(_ id: String) -> Bool {
        guard let room, room.boardId == id, room.channel?.state == .joined else { return false }
        return !room.peers.isEmpty
    }

    /// This device's entry and everyone else's, trusted (the live-editor ranking).
    private func everyone(_ room: Room) -> [PresenceEntry] {
        var own = ownEntry(room)
        if let people = room.people, let me = people[deps.userId] { own.role = me.role }
        return [own] + trustedEntries(room.peers, people: room.people)
    }

    private func updateLimit(_ room: Room) {
        let next = room.channel?.state == .joined && overLiveEditorLimit(everyone(room), userId: deps.userId, max: deps.maxLiveEditors())
        guard next != room.limited else { return }
        room.limited = next
        deps.limitChanged()
    }

    /// Whether the live-editor limit makes the board read-only here (§6.1).
    public func overLimit(_ id: String) -> Bool {
        guard let room, room.boardId == id else { return false }
        return room.limited
    }

    /// The `{n}` of the limit's notice: how many people are editing.
    public func editors(_ id: String) -> Int {
        guard let room, room.boardId == id else { return 0 }
        return liveEditors(everyone(room), max: deps.maxLiveEditors()).count
    }

    /// Who is typing in text box `textId` on another device, if anyone (§6.2).
    public func textLock(_ id: String, _ textId: String) -> PresenceEntry? {
        softLock(others(id), textId: textId, selfKey: "\(deps.userId):\(deps.device)")
    }

    // ── Cursors (§4.3, §6.1) ────────────────────────────────────────────

    /// Others' cursors on the open board with their (trusted) entries.
    public func cursors(_ id: String) -> [(entry: PresenceEntry, cursor: RemoteCursor)] {
        guard let room, room.boardId == id else { return [] }
        let entries = Dictionary(others(id).map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        return room.cursors.compactMap { key, cursor in entries[key].map { ($0, cursor) } }.sorted { $0.entry.key < $1.entry.key }
    }

    private func receiveCursor(_ room: Room, _ payload: [String: Any]) {
        guard let message = CursorMessage(payload: payload), message.key != "\(deps.userId):\(deps.device)",
              room.peers.contains(where: { $0.key == message.key })
        else { return }
        let duration = 1000 / max(0.001, deps.tuning().cursorHz)
        room.cursors[message.key] = RemoteCursor.next(room.cursors[message.key], message, now: deps.now(), durationMs: duration)
        if message.key == followKey { onFollow?(.view(message.view)) }
        cursorsChanged()
    }

    /// Who may send cursors now (§4.3): someone else here, the app in front,
    /// a role that broadcasts, a small enough room.
    func updateGate(_ room: Room) {
        let joined = room.channel?.state == .joined
        room.batcher.tuning = deps.tuning()
        room.batcher.setGate(liveGate(room), now: deps.now())
        scheduleLive(room)
        let gate = CursorGate(
            others: joined ? room.peers.count : 0, room: room.peers.count + 1, canBroadcast: joined && !room.access.readOnly, visible: visible,
            drawing: room.batcher.streaming || room.teach.sender.streaming, leading: teachingOn && isLeading(others(room.boardId), selfKey: selfKey)
        )
        updateLaserGate(room)
        sendCursor(room, room.cursor.setGate(gate, now: deps.now()))
    }

    private func sendCursor(_ room: Room, _ message: CursorMessage?) {
        if let message { room.channel?.send("cursor", message.payload) }
        room.cursorTimer?.cancel()
        room.cursorTimer = nil
        guard let at = room.cursor.timerAt else { return }
        let wait = max(0, at - deps.now())
        room.cursorTimer = Task { @MainActor [weak self, weak room] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000))
            guard !Task.isCancelled, let self, let room, self.room === room else { return }
            room.cursorTimer = nil
            self.sendCursor(room, room.cursor.fire(now: max(self.deps.now(), at)))
        }
    }

    /// The pointer over the open board moved: screen points and board units
    /// (nil when it left the board), and the Pencil tip.
    public func pointer(_ id: String, screen: (x: Double, y: Double)?, board: (x: Double, y: Double)?, tip: CursorTip?) {
        guard let room, room.boardId == id else { return }
        lastPointer = board
        sendCursor(room, room.cursor.pointer(screen: screen, board: board, tip: tip, now: deps.now()))
    }

    /// The open board's visible rectangle changed.
    public func camera(_ id: String, view: BoardView) {
        guard let room, room.boardId == id else { return }
        sendCursor(room, room.cursor.camera(view, now: deps.now()))
    }

    /// The newest `view` a person's devices sent (Go to, the overview).
    public func viewOf(_ id: String, userId: String) -> BoardView? {
        cursors(id).filter { $0.entry.userId == userId && $0.cursor.hasView }.max { $0.cursor.at < $1.cursor.at }?.cursor.message.view
    }

    /// The person shown for a user id: `node_people`, else (until read) their presence.
    public func person(_ id: String, userId: String) -> PresenceEntry? {
        others(id).first { $0.userId == userId }
    }

    // ── Live strokes (§4.3 `live`, §6.3) ────────────────────────────────

    /// Whether this device may send `live` now (§4.3): joined with someone
    /// else there, the app in front, a role that broadcasts, not past the
    /// live-editor limit; whatever the room size. `live_strokes` is the
    /// batcher's own check.
    private func liveGate(_ room: Room) -> Bool {
        room.channel?.state == .joined && !room.peers.isEmpty && visible && !room.access.readOnly && !room.limited
    }

    /// This device's stroke in progress changed (the engine's `sync.sendLive`):
    /// a new id starts a stream, the same id updates it.
    public func strokeChanged(_ id: String, _ stroke: Stroke) {
        guard let room, room.boardId == id else { return }
        let now = deps.now()
        let tip = liveTip(stroke)
        if drawing?.strokeId != stroke.id {
            // A stroke still open was dropped without an end.
            if let open = drawing, open.boardId == id { finishLive(room, .abandon) }
            drawing = (id, stroke.id, 0)
            room.batcher.tuning = deps.tuning()
            room.batcher.start(id: stroke.id, style: LiveStyle(stroke), geometry: stroke.geometry, tip: tip, now: now)
            updateGate(room)
        } else {
            room.batcher.update(geometry: stroke.geometry, tip: tip, now: now)
        }
        scheduleLive(room)
    }

    /// The `tip` of a batch: the pointer over the board, else the stroke's last point.
    private func liveTip(_ stroke: Stroke) -> CursorTip? {
        if let lastPointer { return CursorTip(x: lastPointer.x, y: lastPointer.y, hover: false) }
        if case .freehand(let points) = stroke.geometry, let last = points.last { return CursorTip(x: last.x, y: last.y, hover: false) }
        return nil
    }

    /// This device's stroke in progress ended: stored (`committed`) or dropped.
    public func strokeEnded(_ id: String, committed: Bool) {
        guard let room, room.boardId == id, drawing?.boardId == id else { return }
        finishLive(room, committed ? .commit : .abandon)
        updateGate(room)
    }

    private func finishLive(_ room: Room, _ how: LiveEnd) {
        drawing = nil
        room.liveTimer?.cancel()
        room.liveTimer = nil
        // The end batch waits for a token (the bucket queues it).
        if let message = room.batcher.finish(how, now: deps.now()) { room.channel?.send("live", message.payload) }
    }

    private func scheduleLive(_ room: Room) {
        guard room.liveTimer == nil, let at = room.batcher.timerAt else { return }
        let wait = max(0, at - deps.now())
        room.liveTimer = Task { @MainActor [weak self, weak room] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000))
            guard !Task.isCancelled, let self, let room, self.room === room else { return }
            room.liveTimer = nil
            self.fireLive(room, now: max(self.deps.now(), at))
        }
    }

    private func fireLive(_ room: Room, now: Double) {
        room.batcher.fire(now: now) { room.channel?.send("live", $0.payload) == true }
        scheduleLive(room)
    }

    /// Tests: run the next live batch now.
    public func fireLiveNow() {
        guard let room, let at = room.batcher.timerAt else { return }
        room.liveTimer?.cancel()
        room.liveTimer = nil
        fireLive(room, now: max(deps.now(), at))
    }

    /// A `live` batch arrived: from someone in presence, while `live_strokes`
    /// is on, it moves their ghost and their arrow (the cursor rides in it).
    private func receiveLive(_ room: Room, _ payload: [String: Any]) {
        guard deps.tuning().liveStrokes, let message = LiveMessage(payload: payload), message.key != selfKey,
              let entry = others(room.boardId).first(where: { $0.key == message.key })
        else { return }
        let now = deps.now()
        room.ghosts.tuning = deps.tuning()
        room.ghosts.receive(message, now: now)
        scheduleGhostExpiry(room)
        ghostsChanged()
        guard let tip = message.tip else { return }
        let tuning = deps.tuning()
        room.cursors[entry.key] = RemoteCursor.live(
            room.cursors[entry.key], key: entry.key, tip: tip, now: now, batchMs: tuning.liveBatchMs, cursorDurationMs: 1000 / max(0.001, tuning.cursorHz)
        )
        cursorsChanged()
    }

    /// Records merged into a board (the store's `onMerged`): their ghosts go.
    private func merged(_ boardId: String, _ ids: Set<String>) {
        guard let room, room.boardId == boardId else { return }
        if room.ghosts.merged(ids) { ghostsChanged() }
    }

    /// Ghosts time out even when nothing draws them (the layer ticks them while it shows any).
    private func scheduleGhostExpiry(_ room: Room) {
        room.ghostTimer?.cancel()
        room.ghostTimer = nil
        guard let at = room.ghosts.nextExpiry else { return }
        let wait = max(0, at - deps.now())
        room.ghostTimer = Task { @MainActor [weak self, weak room] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000))
            guard !Task.isCancelled, let self, let room, self.room === room else { return }
            room.ghostTimer = nil
            if room.ghosts.tick(now: max(self.deps.now(), at)) { self.ghostsChanged() }
            self.scheduleGhostExpiry(room)
        }
    }

    /// Moves the open board's ghosts to `now` and gives what is drawn (§6.3),
    /// oldest first. Returns whether that changed since the last call.
    @discardableResult
    public func tickGhosts(_ id: String, now: Double) -> (strokes: [Stroke], changed: Bool) {
        guard let room, room.boardId == id else { return ([], false) }
        let changed = room.ghosts.tick(now: now)
        return (room.ghosts.strokes, changed)
    }

    /// The ghosts kept for the open board, drawn or not yet (tests and the test bridge).
    public func ghosts(_ id: String) -> [Ghost] {
        guard let room, room.boardId == id else { return [] }
        return room.ghosts.ghosts
    }

    /// Whether a ghost still has points to play after `now` (the layer keeps its display link).
    public func ghostsPlaying(_ id: String, now: Double) -> Bool {
        guard let room, room.boardId == id else { return false }
        return room.ghosts.playing(now: now)
    }

    /// Tells `listener` whenever a ghost is added, grows or goes.
    public func subscribeGhosts(_ listener: @escaping () -> Void) -> () -> Void {
        let id = UUID()
        ghostListeners[id] = listener
        return { [weak self] in self?.ghostListeners[id] = nil }
    }

    private func ghostsChanged() {
        for listener in ghostListeners.values { listener() }
    }

    // ── kick (§4.3) ─────────────────────────────────────────────────────

    /// The owner's courtesy after removing someone or changing their role
    /// (and before deleting): sent on the open board's channel when it is
    /// `boardId` (or any open board for nil).
    public func kick(_ boardId: String?, userId: String, reason: String) {
        guard let room, boardId == nil || room.boardId == boardId, room.channel?.state == .joined else { return }
        room.channel?.send("kick", ["v": 1, "userId": userId, "reason": reason])
    }
}
