// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import Foundation

/// Ghost strokes (spec/collaboration.md §6.3, phase 3): other people's
/// strokes in progress, played back from their `live` batches; render
/// only, never a board item. The twin of `GhostStrokes` in the web's
/// sync/live.ts; vector presence.ghostSchedule.

/// One remote stroke in progress.
public struct Ghost: Equatable, Sendable {
    public var id: String
    /// The sender's presence key.
    public var key: String
    public var style: LiveStyle
    /// Local time point t = 0 plays at, before the playback lag.
    public var a0: Double
    public var points: [Point] = []
    /// Local due time of each point.
    public var dues: [Double] = []
    /// Shapes in arrival order with the local time each replaces the drawing.
    public var shapes: [(due: Double, shape: StrokeGeometry)] = []
    /// Local time of the last message.
    public var lastAt: Double
    public var lastN = -1
    /// What is drawn now: the points shown, or the shape index shown (−1: none).
    var shownPoints = 0
    var shownShape = -1
    /// The stroke drawn at the last tick (nil: nothing due yet).
    public internal(set) var stroke: Stroke?

    public static func == (a: Ghost, b: Ghost) -> Bool {
        a.id == b.id && a.key == b.key && a.lastN == b.lastN && a.points == b.points && a.stroke == b.stroke
    }
}

/// The playback lag after a point's time (§6.3): LIVE_PLAYBACK_DELAY_MS − LIVE_BATCH_MS, at least 0.
public func ghostLag(_ tuning: RealtimeTuning) -> Double { max(0, tuning.livePlaybackDelayMs - tuning.liveBatchMs) }

/// Other people's strokes in progress, played back as ghosts:
///
/// - keyed by the message's `id`; batch 0 creates a ghost, later batches
///   append points or replace the shape; a batch for an unknown id with
///   `n > 0` starts one from that batch; duplicate or older batches, and
///   another key's batch for the id, are ignored;
/// - a point with time `t` is drawn from `a0 + t + lag`, `a0` being the
///   local time batch 0 arrived (a ghost started from a later batch: its
///   arrival less its first point's `t`); a shape from its batch's arrival
///   plus the lag;
/// - gone when a record with its id is merged (won or not), at once on
///   `end: "abandon"`, and GHOST_TIMEOUT_MS after its last message;
///   `end: "commit"` only refreshes the timeout.
public struct GhostStrokes {
    public var tuning: RealtimeTuning
    /// In arrival order.
    public private(set) var ghosts: [Ghost] = []
    /// The ghosts as drawn at the last `tick`, oldest first.
    public private(set) var strokes: [Stroke] = []

    public init(tuning: RealtimeTuning = RealtimeTuning()) {
        self.tuning = tuning
    }

    public var isEmpty: Bool { ghosts.isEmpty }

    /// A `live` message from someone in presence (the caller checks `key`), at `now`.
    public mutating func receive(_ message: LiveMessage, now: Double) {
        let lag = ghostLag(tuning)
        var index = ghosts.firstIndex { $0.id == message.id }
        if message.end == .abandon {
            if let i = index, ghosts[i].key == message.key { ghosts.remove(at: i) }
            return
        }
        if let i = index {
            if ghosts[i].key != message.key || message.n <= ghosts[i].lastN { return }
        } else {
            if message.end == .commit { return }
            let first = message.n == 0 ? 0 : (message.points.first?.t ?? 0)
            ghosts.append(Ghost(id: message.id, key: message.key, style: message.style, a0: now - first, lastAt: now))
            index = ghosts.count - 1
        }
        guard let i = index else { return }
        ghosts[i].lastAt = now
        ghosts[i].lastN = message.n
        ghosts[i].style = message.style
        if message.end == .commit { return }
        let a0 = ghosts[i].a0
        for p in message.points {
            ghosts[i].points.append(Point(x: p.x, y: p.y))
            ghosts[i].dues.append(a0 + p.t + lag)
        }
        if let shape = message.shape { ghosts[i].shapes.append((now + lag, shape)) }
    }

    /// Records with these ids were merged (won or not): their ghosts go. Returns whether any went.
    @discardableResult
    public mutating func merged(_ ids: Set<String>) -> Bool {
        let before = ghosts.count
        ghosts.removeAll { ids.contains($0.id) }
        guard ghosts.count != before else { return false }
        strokes.removeAll { ids.contains($0.id) }
        return true
    }

    /// Every ghost goes (the channel was left).
    public mutating func clear() {
        ghosts = []
        strokes = []
    }

    /// Moves playback to `now`: ghosts past GHOST_TIMEOUT_MS go, each shows
    /// what is due. Returns whether what is drawn changed.
    @discardableResult
    public mutating func tick(now: Double) -> Bool {
        let timeout = tuning.ghostTimeoutMs
        var changed = false
        var drawn: [Stroke] = []
        var kept: [Ghost] = []
        for var ghost in ghosts {
            if now - ghost.lastAt >= timeout {
                changed = true
                continue
            }
            let shape = ghost.shapes.lastIndex { $0.due <= now } ?? -1
            var count = shape >= 0 ? 0 : ghost.shownPoints
            if shape < 0 { while count < ghost.dues.count && ghost.dues[count] <= now { count += 1 } }
            if shape != ghost.shownShape || count != ghost.shownPoints || ghost.stroke == nil {
                let geometry: StrokeGeometry? = shape >= 0
                    ? ghost.shapes[shape].shape : count > 0 ? .freehand(points: Array(ghost.points.prefix(count))) : nil
                let before = ghost.stroke
                ghost.stroke = geometry.map { ghostStroke(ghost, $0) }
                ghost.shownPoints = count
                ghost.shownShape = shape
                if before != nil || ghost.stroke != nil { changed = true }
            }
            if let stroke = ghost.stroke { drawn.append(stroke) }
            kept.append(ghost)
        }
        ghosts = kept
        if changed || drawn.count != strokes.count { strokes = drawn }
        return changed
    }

    /// Whether some ghost still has points or a shape to come after `now`.
    public func playing(now: Double) -> Bool {
        ghosts.contains { ($0.dues.last ?? -.infinity) > now || ($0.shapes.last?.due ?? -.infinity) > now }
    }

    /// When the next ghost times out (nil: none).
    public var nextExpiry: Double? { ghosts.map { $0.lastAt + tuning.ghostTimeoutMs }.min() }
}

private func ghostStroke(_ ghost: Ghost, _ geometry: StrokeGeometry) -> Stroke {
    let fill = ghost.style.fill.flatMap { $0.isEmpty ? nil : $0 }
    return Stroke(
        brush: ghost.style.brush, color: ghost.style.color, fill: fill, geometry: geometry, id: ghost.id, opacity: ghost.style.opacity,
        width: ghost.style.width
    )
}
