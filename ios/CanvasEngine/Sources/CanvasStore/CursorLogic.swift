// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import Foundation

/// `cursor` messages (spec/collaboration.md §4.3) and what the board draws
/// of them (§6.1, §7.1): when this device sends one, the payload, reading
/// others', interpolating, hiding, viewport outlines, the overview and the
/// follow camera. Twins of the web's sync/presence.ts (`CursorSender`,
/// `readCursor`, `cursorShown`, `cursorAt`, `outlineShown`,
/// `overviewCamera`, `followCamera`, `viewOf`); vectors
/// realtime.cursorThrottle and presence.*.

/// A visible board rectangle: top-left and size, in board units.
public struct BoardView: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var w: Double
    public var h: Double

    public init(x: Double, y: Double, w: Double, h: Double) {
        self.x = x
        self.y = y
        self.w = w
        self.h = h
    }

    var rounded: BoardView { BoardView(x: round3(x), y: round3(y), w: round3(w), h: round3(h)) }
}

/// The Pencil's tip: where it is and whether it hovers.
public struct CursorTip: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var hover: Bool

    public init(x: Double, y: Double, hover: Bool) {
        self.x = x
        self.y = y
        self.hover = hover
    }
}

/// Rounds to 1/1000 (§4.3), as the web's `Math.round(v * 1000) / 1000`.
public func round3(_ value: Double) -> Double {
    let out = (value * 1000 + 0.5).rounded(.down) / 1000
    return out == 0 ? 0 : out
}

/// One `cursor` payload. `key` is the sender's presence key (Realtime does
/// not stamp senders, §12); `x, y` nil when the pointer left the board.
public struct CursorMessage: Equatable, Sendable {
    public var key: String
    public var x: Double?
    public var y: Double?
    public var tip: CursorTip?
    public var view: BoardView

    public init(key: String, x: Double?, y: Double?, tip: CursorTip?, view: BoardView) {
        self.key = key
        self.x = x
        self.y = y
        self.tip = tip
        self.view = view
    }

    public var payload: [String: Any] {
        [
            "v": 1, "key": key, "x": x ?? NSNull(), "y": y ?? NSNull(),
            "tip": tip.map { ["x": $0.x, "y": $0.y, "hover": $0.hover] as [String: Any] } ?? NSNull(),
            "view": ["x": view.x, "y": view.y, "w": view.w, "h": view.h],
        ]
    }

    /// A received payload (`readCursor`), or nil for one this version does not know.
    public init?(payload: [String: Any]) {
        func number(_ value: Any?) -> Double? {
            guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { return nil }
            return n.doubleValue
        }
        guard (payload["v"] as? NSNumber)?.intValue == 1, let key = payload["key"] as? String else { return nil }
        let rawX = payload["x"], rawY = payload["y"]
        let bothNull = (rawX is NSNull || rawX == nil) && (rawY is NSNull || rawY == nil)
        let px = number(rawX), py = number(rawY)
        guard bothNull || (px != nil && py != nil) else { return nil }
        guard let view = payload["view"] as? [String: Any], let vx = number(view["x"]), let vy = number(view["y"]),
              let vw = number(view["w"]), let vh = number(view["h"]), vw >= 0, vh >= 0
        else { return nil }
        var tip: CursorTip?
        if let raw = payload["tip"], !(raw is NSNull) {
            guard let t = raw as? [String: Any], let tx = number(t["x"]), let ty = number(t["y"]),
                  let hover = t["hover"] as? NSNumber, CFGetTypeID(hover) == CFBooleanGetTypeID()
            else { return nil }
            tip = CursorTip(x: tx, y: ty, hover: hover.boolValue)
        }
        self.key = key
        x = px
        y = py
        self.tip = tip
        self.view = BoardView(x: vx, y: vy, w: vw, h: vh)
    }
}

// ── Sending (§4.3) ──────────────────────────────────────────────────────

/// When this device may send cursors at all.
public struct CursorGate: Equatable, Sendable {
    /// Other presence entries on the channel.
    public var others: Int
    /// Presence entries on the channel, this one included.
    public var room: Int
    /// Owner or editor with access `ok` (viewers and paused editors cannot broadcast).
    public var canBroadcast: Bool
    public var visible: Bool
    /// A stroke is in progress and streamed as `live`: the cursor rides in it (phase 3).
    public var drawing: Bool
    /// Someone follows this device (§7.1): cursors go in any room size, and
    /// the view goes even before the pointer has been over the board.
    public var leading: Bool

    public init(others: Int, room: Int, canBroadcast: Bool, visible: Bool, drawing: Bool = false, leading: Bool = false) {
        self.leading = leading
        self.others = others
        self.room = room
        self.canBroadcast = canBroadcast
        self.visible = visible
        self.drawing = drawing
    }

    public static let closed = CursorGate(others: 0, room: 1, canBroadcast: false, visible: true)
}

/// Whether the gate lets cursors through: others present, visible, may
/// broadcast, a room of at most CURSOR_ROOM_MAX (any size while leading,
/// §7.1), and no stroke streamed as `live` right now (while drawing, the
/// cursor rides in `live`).
public func cursorAllowed(_ gate: CursorGate, roomMax: Double) -> Bool {
    gate.canBroadcast && gate.visible && gate.others > 0 && (Double(gate.room) <= roomMax || gate.leading) && !gate.drawing
}

/// The `cursor` messages of one device (`CursorSender`): at most CURSOR_HZ
/// a second, only after the pointer moved CURSOR_MIN_MOVE_PX screen px
/// since the last one sent (or it left or came back to the board, or the
/// camera changed), and not once the pointer has been still for
/// CURSOR_IDLE_MS; only while the gate allows. A change inside the
/// interval goes at the interval's mark. Times are passed in (ms); the
/// owner runs `fire(now:)` at `timerAt`.
public struct CursorSender {
    public let key: String
    public var tuning: RealtimeTuning
    private var screen: (x: Double, y: Double)?
    private var board: (x: Double, y: Double)?
    private var tip: CursorTip?
    private var view: BoardView?
    private var movedAt = -Double.infinity
    private var lastAt = -Double.infinity
    private var sent: (screen: (x: Double, y: Double)?, view: BoardView?)?
    /// When the waiting check runs (nil: none waits).
    public private(set) var timerAt: Double?
    private var gate = CursorGate.closed
    /// A first follower appeared: the view goes at the next allowed moment (§7.1).
    private var leadStart = false

    public init(key: String, tuning: RealtimeTuning = RealtimeTuning()) {
        self.key = key
        self.tuning = tuning
    }

    /// The pointer over the board (screen points and board units), or nil when it left; `tip` for a Pencil.
    public mutating func pointer(screen: (x: Double, y: Double)?, board: (x: Double, y: Double)?, tip: CursorTip?, now: Double) -> CursorMessage? {
        self.screen = screen
        self.board = screen != nil ? board : nil
        self.tip = screen != nil ? tip : nil
        movedAt = now
        return consider(now)
    }

    /// This device's visible board rectangle changed (or was first measured).
    public mutating func camera(_ view: BoardView, now: Double) -> CursorMessage? {
        self.view = view
        return consider(now)
    }

    public mutating func setGate(_ gate: CursorGate, now: Double) -> CursorMessage? {
        if gate.leading && !self.gate.leading { leadStart = true }
        self.gate = gate
        if !cursorAllowed(gate, roomMax: tuning.cursorRoomMax) { timerAt = nil }
        return consider(now)
    }

    /// The waiting check, at or after `timerAt`.
    public mutating func fire(now: Double) -> CursorMessage? {
        guard let at = timerAt, now >= at else { return nil }
        timerAt = nil
        return consider(now)
    }

    private func viewDiffers(_ a: BoardView?, _ b: BoardView) -> Bool {
        guard let a else { return true }
        return a.rounded != b.rounded
    }

    private func changed() -> Bool {
        guard let view else { return false }
        if gate.leading && leadStart { return true }
        guard let last = sent else { return screen != nil || gate.leading }
        if viewDiffers(last.view, view) { return true }
        if (last.screen == nil) != (screen == nil) { return true }
        guard let a = last.screen, let b = screen else { return false }
        return hypot(b.x - a.x, b.y - a.y) >= tuning.cursorMinMovePx
    }

    private mutating func consider(_ now: Double) -> CursorMessage? {
        if timerAt != nil { return nil }
        guard cursorAllowed(gate, roomMax: tuning.cursorRoomMax), tuning.cursorHz > 0, changed(), let view else { return nil }
        let viewChanged = (gate.leading && (leadStart || sent == nil)) || (sent != nil && viewDiffers(sent!.view, view))
        if !viewChanged && screen != nil && now - movedAt >= tuning.cursorIdleMs { return nil }
        let wait = lastAt + 1000 / tuning.cursorHz - now
        if wait <= 0 { return emit(now) }
        timerAt = now + wait
        return nil
    }

    private mutating func emit(_ now: Double) -> CursorMessage {
        lastAt = now
        leadStart = false
        sent = (screen, view)
        return CursorMessage(
            key: key, x: board.map { round3($0.x) }, y: board.map { round3($0.y) },
            tip: tip.map { CursorTip(x: round3($0.x), y: round3($0.y), hover: $0.hover) }, view: view!.rounded
        )
    }
}

// ── Showing others (§6.1) ───────────────────────────────────────────────

/// Extra time a cursor stays after CURSOR_IDLE_MS without news.
public let CURSOR_LINGER_MS = 4000.0

/// Whether a remote cursor is drawn: it has a position, its entry is still
/// in presence, and its last update is less than CURSOR_IDLE_MS + 4 s old.
public func cursorShown(idleMs: Double, inPresence: Bool, lastAt: Double, now: Double, x: Double?) -> Bool {
    x != nil && inPresence && now - lastAt < idleMs + CURSOR_LINGER_MS
}

/// Where a cursor is drawn: moving from `from` to `to` over `durationMs`
/// after `to` arrived at `at` (linear).
public func cursorAt(from: (x: Double, y: Double)?, to: (x: Double, y: Double), at: Double, now: Double, durationMs: Double) -> (x: Double, y: Double) {
    guard let from, durationMs > 0 else { return to }
    let t = min(1, max(0, (now - at) / durationMs))
    return (from.x + (to.x - from.x) * t, from.y + (to.y - from.y) * t)
}

/// Another device's cursor as this board keeps it: the latest message, the
/// point it is drawn moving from, and when it arrived.
public struct RemoteCursor: Sendable {
    public var message: CursorMessage
    public var from: (x: Double, y: Double)?
    public var at: Double
    /// Its own glide time (a `live` tip glides over LIVE_BATCH_MS); nil: the caller's.
    public var duration: Double?
    /// A `live` tip from someone who has not sent a `view` yet: `message.view` is a stand-in.
    public var noView = false

    public init(message: CursorMessage, from: (x: Double, y: Double)?, at: Double, duration: Double? = nil, noView: Bool = false) {
        self.message = message
        self.from = from
        self.at = at
        self.duration = duration
        self.noView = noView
    }

    /// The next state for a new message: it moves on from where it is drawn now.
    public static func next(_ previous: RemoteCursor?, _ message: CursorMessage, now: Double, durationMs: Double) -> RemoteCursor {
        RemoteCursor(message: message, from: previous?.position(now: now, durationMs: durationMs), at: now)
    }

    /// The cursor a `live` batch's tip makes (§4.3, §6.1): an arrow at the
    /// tip gliding over LIVE_BATCH_MS, no Pencil dot, the last `view` kept.
    public static func live(_ previous: RemoteCursor?, key: String, tip: CursorTip, now: Double, batchMs: Double, cursorDurationMs: Double) -> RemoteCursor {
        let duration = max(1, batchMs)
        let view = previous.flatMap { $0.noView ? nil : $0.message.view }
        let message = CursorMessage(key: key, x: tip.x, y: tip.y, tip: nil, view: view ?? BoardView(x: tip.x, y: tip.y, w: 0, h: 0))
        let from = previous?.position(now: now, durationMs: previous?.duration ?? cursorDurationMs)
        return RemoteCursor(message: message, from: from, at: now, duration: duration, noView: view == nil)
    }

    /// Whether it carries a real `view` (a cursor from a `live` tip may not yet).
    public var hasView: Bool { !noView }

    /// Where the pointer is drawn at `now` (nil when it left the board), over its own duration if it has one.
    public func position(now: Double, durationMs: Double) -> (x: Double, y: Double)? {
        guard let x = message.x, let y = message.y else { return nil }
        return cursorAt(from: from, to: (x, y), at: at, now: now, durationMs: duration ?? durationMs)
    }
}

/// Whether another editor's `view` is outlined on this one: overlapping
/// with positive area and smaller than 90 % of this view in both directions.
public func outlineShown(_ view: BoardView, mine: BoardView) -> Bool {
    let overlaps = view.x < mine.x + mine.w && view.x + view.w > mine.x && view.y < mine.y + mine.h && view.y + view.h > mine.y
    return overlaps && view.w < 0.9 * mine.w && view.h < 0.9 * mine.h
}

/// The overview panel's size (§6.1).
public let OVERVIEW_WIDTH = 160.0
public let OVERVIEW_HEIGHT = 120.0
private let OVERVIEW_MARGIN = 0.06

/// The overview's map ("Where is everyone"): the camera that fits the
/// board's content and everyone's views into the panel with a small
/// margin. Nil when there is nothing to show.
public func overviewCamera(content: Rect?, views: [BoardView], width: Double = OVERVIEW_WIDTH, height: Double = OVERVIEW_HEIGHT) -> Camera? {
    var rects = views.map { Rect(minX: $0.x, minY: $0.y, maxX: $0.x + $0.w, maxY: $0.y + $0.h) }
    if let content { rects.insert(content, at: 0) }
    guard var all = rects.first else { return nil }
    for rect in rects.dropFirst() {
        all = Rect(minX: min(all.minX, rect.minX), minY: min(all.minY, rect.minY), maxX: max(all.maxX, rect.maxX), maxY: max(all.maxY, rect.maxY))
    }
    return fitRect(all, width, height, OVERVIEW_MARGIN, MAX_ZOOM)
}

/// The camera that shows a `view` in this viewport (Go to, §6.1; follow,
/// §7.1): fitted, centred, the zoom clamped; thinner than one unit counts as one.
public func followCamera(_ view: BoardView, width: Double, height: Double) -> Camera {
    let fitted = fitRect(Rect(minX: view.x, minY: view.y, maxX: view.x + view.w, maxY: view.y + view.h), width, height, 0, MAX_ZOOM)
    let zoom = clampZoom(fitted.zoom)
    if zoom == fitted.zoom { return fitted }
    let cx = view.x + view.w / 2, cy = view.y + view.h / 2
    return Camera(x: width / 2 - cx * zoom, y: height / 2 - cy * zoom, zoom: zoom)
}

/// This device's visible board rectangle from its camera and viewport.
public func viewOf(_ camera: Camera, width: Double, height: Double) -> BoardView {
    BoardView(x: -camera.x / camera.zoom, y: -camera.y / camera.zoom, w: width / camera.zoom, h: height / camera.zoom)
}
