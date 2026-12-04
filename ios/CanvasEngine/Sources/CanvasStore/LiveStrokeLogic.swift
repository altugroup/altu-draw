// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import Foundation

/// `live` messages (spec/collaboration.md §4.3, phase 3): the stroke being
/// drawn, batched every LIVE_BATCH_MS and never stored. The payload, its
/// shape geometry in board-format §1.1 form, and the sender's batching
/// (`LiveBatcher`, vector realtime.liveBatches). The receiver's ghosts are
/// in GhostLogic.swift.

/// One freehand point: board units and ms since the stroke's `t0`.
public struct LivePoint: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var t: Double

    public init(x: Double, y: Double, t: Double) {
        self.x = x
        self.y = y
        self.t = t
    }
}

/// The stroke's look, as the committed stroke will have it.
public struct LiveStyle: Equatable, Sendable {
    public var brush: Brush
    public var color: String
    public var opacity: Double
    public var width: Double
    public var fill: String?

    public init(brush: Brush, color: String, opacity: Double, width: Double, fill: String? = nil) {
        self.brush = brush
        self.color = color
        self.opacity = opacity
        self.width = width
        self.fill = fill
    }

    public init(_ stroke: Stroke) {
        self.init(brush: stroke.brush, color: stroke.color, opacity: stroke.opacity, width: stroke.width, fill: stroke.fill)
    }
}

/// How a batch ends the stream: not at all, the stroke was stored, or dropped.
public enum LiveEnd: String, Equatable, Sendable {
    case none, commit, abandon
}

/// One `live` payload. `key` is the sender's presence key, as in `cursor`
/// (Realtime does not stamp senders, §12): ghosts come only from people in
/// presence.
public struct LiveMessage: Equatable, Sendable {
    public var key: String
    public var id: String
    public var n: Int
    /// The sender's clock at the first point; batch 0 only.
    public var t0: Double?
    public var style: LiveStyle
    /// The whole current geometry of a shape (points then empty).
    public var shape: StrokeGeometry?
    public var points: [LivePoint]
    public var tip: CursorTip?
    public var end: LiveEnd

    public init(
        key: String, id: String, n: Int, t0: Double?, style: LiveStyle, shape: StrokeGeometry?, points: [LivePoint], tip: CursorTip?, end: LiveEnd
    ) {
        self.key = key
        self.id = id
        self.n = n
        self.t0 = t0
        self.style = style
        self.shape = shape
        self.points = points
        self.tip = tip
        self.end = end
    }

    public var payload: [String: Any] {
        var out: [String: Any] = [
            "v": 1, "key": key, "id": id, "n": n,
            "style": [
                "brush": style.brush.rawValue, "color": style.color, "opacity": style.opacity, "width": style.width,
                "fill": style.fill ?? NSNull(),
            ] as [String: Any],
            "shape": shape.map(geometryJSON) ?? NSNull(),
            "points": points.map { [$0.x, $0.y, $0.t] },
            "tip": tip.map { ["x": $0.x, "y": $0.y, "hover": $0.hover] as [String: Any] } ?? NSNull(),
            "end": end == .none ? false as Any : end.rawValue,
        ]
        if let t0 { out["t0"] = t0 }
        return out
    }

    /// A received payload (`readLive`), or nil for one this version does not know.
    public init?(payload: [String: Any]) {
        guard (payload["v"] as? NSNumber)?.intValue == 1, let key = payload["key"] as? String, let id = payload["id"] as? String,
              id.count == 16, id.allSatisfy({ ("0"..."9").contains($0) || ("a"..."f").contains($0) }),
              let n = liveNumber(payload["n"]), n >= 0, n == n.rounded(), n <= 9_007_199_254_740_991
        else { return nil }
        var t0: Double?
        if let raw = payload["t0"] {
            guard let value = liveNumber(raw) else { return nil }
            t0 = value
        }
        let end: LiveEnd
        switch payload["end"] {
        case let flag as NSNumber where CFGetTypeID(flag) == CFBooleanGetTypeID() && !flag.boolValue: end = .none
        case let text as String where text == "commit" || text == "abandon": end = LiveEnd(rawValue: text)!
        default: return nil
        }
        guard let rawStyle = payload["style"] as? [String: Any], let style = liveStyle(rawStyle) else { return nil }
        var shape: StrokeGeometry?
        if let raw = payload["shape"], !(raw is NSNull) {
            guard let object = raw as? [String: Any], let geometry = liveShape(object) else { return nil }
            shape = geometry
        }
        guard let list = payload["points"] as? [Any], list.count <= MAX_READ_POINTS else { return nil }
        var points: [LivePoint] = []
        points.reserveCapacity(list.count)
        for item in list {
            guard let p = item as? [Any], p.count == 3, let x = liveNumber(p[0]), let y = liveNumber(p[1]), let t = liveNumber(p[2]) else { return nil }
            points.append(LivePoint(x: x, y: y, t: t))
        }
        var tip: CursorTip?
        if let raw = payload["tip"], !(raw is NSNull) {
            guard let t = raw as? [String: Any], let x = liveNumber(t["x"]), let y = liveNumber(t["y"]),
                  let hover = t["hover"] as? NSNumber, CFGetTypeID(hover) == CFBooleanGetTypeID()
            else { return nil }
            tip = CursorTip(x: x, y: y, hover: hover.boolValue)
        }
        self.init(key: key, id: id, n: Int(n), t0: t0, style: style, shape: shape, points: points, tip: tip, end: end)
    }
}

/// More points than any sender puts in one batch is not a batch.
private let MAX_READ_POINTS = 4096

private func liveNumber(_ value: Any?) -> Double? {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { return nil }
    return n.doubleValue
}

private func liveStyle(_ raw: [String: Any]) -> LiveStyle? {
    guard let brush = (raw["brush"] as? String).flatMap(Brush.init(rawValue:)), let color = raw["color"] as? String,
          let opacity = liveNumber(raw["opacity"]), let width = liveNumber(raw["width"]), width > 0
    else { return nil }
    var fill: String?
    switch raw["fill"] {
    case nil, is NSNull: break
    case let text as String: fill = text
    default: return nil
    }
    return LiveStyle(brush: brush, color: color, opacity: opacity, width: width, fill: fill)
}

/// A `shape` as `readLive` takes it: a shape kind (not freehand), every number finite.
private func liveShape(_ raw: [String: Any]) -> StrokeGeometry? {
    switch raw["kind"] as? String {
    case "line", "square", "circle", "rightTriangle": return geometryFromJSON(raw)
    case "triangle":
        let keys = ["x", "y", "w", "h"]
        guard keys.allSatisfy({ liveNumber(raw[$0]) != nil }) else { return nil }
        return .triangle(x: liveNumber(raw["x"])!, y: liveNumber(raw["y"])!, w: liveNumber(raw["w"])!, h: liveNumber(raw["h"])!)
    case "polygon":
        guard let list = raw["points"] as? [Any], list.count <= MAX_READ_POINTS else { return nil }
        return geometryFromJSON(raw)
    default: return nil
    }
}

// ── Shapes in board-format §1.1 form ────────────────────────────────────

private func pointJSON(_ p: Point) -> [String: Any] { ["x": round3(p.x), "y": round3(p.y)] }

/// A geometry as board-format §1.1 writes it (`{"kind": "circle", "cx", "cy", "r"}`), rounded to 1/1000.
public func geometryJSON(_ geometry: StrokeGeometry) -> [String: Any] {
    switch geometry {
    case .freehand(let points): return ["kind": "freehand", "points": points.map(pointJSON)]
    case .polygon(let points): return ["kind": "polygon", "points": points.map(pointJSON)]
    case .line(let from, let to): return ["kind": "line", "from": pointJSON(from), "to": pointJSON(to)]
    case .square(let x, let y, let side): return ["kind": "square", "x": round3(x), "y": round3(y), "side": round3(side)]
    case .circle(let cx, let cy, let r): return ["kind": "circle", "cx": round3(cx), "cy": round3(cy), "r": round3(r)]
    case .triangle(let x, let y, let w, let h): return ["kind": "triangle", "x": round3(x), "y": round3(y), "w": round3(w), "h": round3(h)]
    case .rightTriangle(let x0, let y0, let x1, let y1):
        return ["kind": "rightTriangle", "x0": round3(x0), "y0": round3(y0), "x1": round3(x1), "y1": round3(y1)]
    }
}

/// The geometry of a board-format §1.1 object, or nil when it is not one.
public func geometryFromJSON(_ raw: [String: Any]) -> StrokeGeometry? {
    func point(_ value: Any?) -> Point? {
        guard let p = value as? [String: Any], let x = liveNumber(p["x"]), let y = liveNumber(p["y"]) else { return nil }
        return Point(x: x, y: y)
    }
    func points(_ value: Any?, _ min: Int) -> [Point]? {
        guard let list = value as? [Any], list.count >= min else { return nil }
        let out = list.compactMap(point)
        return out.count == list.count ? out : nil
    }
    let n = { (key: String) in liveNumber(raw[key]) }
    switch raw["kind"] as? String {
    case "freehand": return points(raw["points"], 1).map { .freehand(points: $0) }
    case "polygon": return points(raw["points"], 3).map { .polygon(points: $0) }
    case "line":
        guard let from = point(raw["from"]), let to = point(raw["to"]) else { return nil }
        return .line(from: from, to: to)
    case "square":
        guard let x = n("x"), let y = n("y"), let side = n("side"), side > 0 else { return nil }
        return .square(x: x, y: y, side: side)
    case "circle":
        guard let cx = n("cx"), let cy = n("cy"), let r = n("r"), r > 0 else { return nil }
        return .circle(cx: cx, cy: cy, r: r)
    case "triangle":
        guard let x = n("x"), let y = n("y"), let w = n("w"), let h = n("h"), w > 0, h > 0 else { return nil }
        return .triangle(x: x, y: y, w: w, h: h)
    case "rightTriangle":
        guard let x0 = n("x0"), let y0 = n("y0"), let x1 = n("x1"), let y1 = n("y1") else { return nil }
        return .rightTriangle(x0: x0, y0: y0, x1: x1, y1: y1)
    default:
        return nil
    }
}


// ── Sending (§4.3) ──────────────────────────────────────────────────────

/// The `live` batches of this device's stroke in progress (`LiveSender`,
/// the twin of the web's sync/live.ts; vector realtime.liveBatches):
///
/// - batches on a grid every LIVE_BATCH_MS from the stroke's start (the
///   first one LIVE_BATCH_MS after it), only when something changed;
/// - points `[x, y, t]`, `t` = ms since `t0` when this device first saw the
///   point, at most LIVE_MAX_POINTS a batch (the rest wait); a shape sends
///   its whole rounded geometry and no points; `t0` in batch 0 only;
/// - no token at a batch (`send` answers false): its points wait for the next;
/// - only while the gate is open and `live_strokes` is on;
/// - a stroke that ends before its first batch went sends nothing (the
///   patch alone draws it); otherwise `finish` gives the end batch (commit
///   or abandon, points empty, shape nil), which waits for a token.
///
/// Times are passed in (ms); the owner runs `fire` at `timerAt`.
public struct LiveBatcher {
    public let key: String
    public var tuning: RealtimeTuning
    /// The stroke in progress (nil: none).
    public private(set) var id: String?
    /// When the next batch is due (nil: nothing to send, or the gate is closed).
    public private(set) var timerAt: Double?
    /// Batches sent of this stroke.
    public private(set) var n = 0
    private var gateOpen = false
    private var t0 = 0.0
    private var tickAt = 0.0
    private var style = LiveStyle(brush: .pen, color: "#ffffff", opacity: 1, width: 2)
    private var geometry: StrokeGeometry?
    /// Per freehand point: ms since t0 when this device first saw it.
    private var times: [Double] = []
    private var sentPoints = 0
    private var sentShape: StrokeGeometry?
    private var tip: CursorTip?

    public init(key: String, tuning: RealtimeTuning = RealtimeTuning()) {
        self.key = key
        self.tuning = tuning
    }

    private var allowed: Bool { gateOpen && tuning.liveStrokes }

    /// A stroke is in progress and streamed: the cursor rides in `live` (§4.3).
    public var streaming: Bool { id != nil && allowed }

    /// Others present, visible, may broadcast, in the live set, joined (§4.3).
    public mutating func setGate(_ open: Bool, now: Double) {
        gateOpen = open
        if !allowed { timerAt = nil } else { schedule(now) }
    }

    /// The stroke started at `now`: its first geometry (nil for a shape with no size yet) and the tip.
    public mutating func start(id: String, style: LiveStyle, geometry: StrokeGeometry?, tip: CursorTip?, now: Double) {
        timerAt = nil
        self.id = id
        self.style = style
        t0 = now
        tickAt = now
        n = 0
        self.geometry = nil
        times = []
        sentPoints = 0
        sentShape = nil
        self.tip = tip
        update(geometry: geometry, tip: tip, now: now)
    }

    /// The stroke changed: its whole current geometry (freehand points grow in place) and the tip.
    public mutating func update(geometry: StrokeGeometry?, tip: CursorTip?, now: Double) {
        guard id != nil else { return }
        self.geometry = geometry
        self.tip = tip
        if case .freehand(let points)? = geometry {
            let at = jsRound(now - t0)
            while times.count < points.count { times.append(at) }
        }
        schedule(now)
    }

    /// The stroke ended: committed or dropped. Returns the end batch to send
    /// (through the waiting queue), or nil when none is due.
    public mutating func finish(_ how: LiveEnd, now: Double) -> LiveMessage? {
        defer {
            id = nil
            timerAt = nil
            geometry = nil
            times = []
        }
        guard id != nil, n > 0, allowed, how != .none else { return nil }
        return message(how, points: [], shape: nil)
    }

    private var shapeNow: StrokeGeometry? {
        guard let geometry else { return nil }
        if case .freehand = geometry { return nil }
        return roundGeometry(geometry)
    }

    private var changed: Bool {
        guard let geometry else { return false }
        if case .freehand(let points) = geometry { return points.count > sentPoints }
        return shapeNow != sentShape
    }

    private mutating func schedule(_ now: Double) {
        guard id != nil, timerAt == nil, allowed, changed else { return }
        let batch = max(1, tuning.liveBatchMs)
        var due = max(t0 + batch, tickAt + batch)
        if due < now { due = t0 + ((now - t0) / batch).rounded(.up) * batch }
        timerAt = due
    }

    /// The batch at `timerAt`: sent through `send` (false: no token, the points wait).
    public mutating func fire(now: Double, send: (LiveMessage) -> Bool) {
        guard let due = timerAt, now >= due else { return }
        timerAt = nil
        guard id != nil, allowed else { return }
        tickAt = due
        guard changed, let geometry else { return }
        var points: [LivePoint] = []
        var shape: StrokeGeometry?
        var next = sentPoints
        if case .freehand(let all) = geometry {
            next = min(all.count, sentPoints + max(1, tuning.liveMaxPoints))
            for i in sentPoints..<next {
                points.append(LivePoint(x: round3(all[i].x), y: round3(all[i].y), t: i < times.count ? times[i] : 0))
            }
        } else {
            shape = shapeNow
        }
        if send(message(.none, points: points, shape: shape)) {
            n += 1
            sentPoints = next
            if let shape { sentShape = shape }
        }
        // Points left over (the cap, or no token) go with the next batch.
        schedule(now)
    }

    private func message(_ end: LiveEnd, points: [LivePoint], shape: StrokeGeometry?) -> LiveMessage {
        LiveMessage(
            key: key, id: id ?? "", n: n, t0: n == 0 ? t0 : nil, style: style, shape: shape, points: points,
            tip: tip.map { CursorTip(x: round3($0.x), y: round3($0.y), hover: $0.hover) }, end: end
        )
    }
}

/// `Math.round`: halves go up.
private func jsRound(_ value: Double) -> Double { (value + 0.5).rounded(.down) }

/// A geometry with every coordinate rounded to 1/1000 (§4.3).
public func roundGeometry(_ geometry: StrokeGeometry) -> StrokeGeometry {
    let p = { (point: Point) in Point(x: round3(point.x), y: round3(point.y)) }
    switch geometry {
    case .freehand(let points): return .freehand(points: points.map(p))
    case .polygon(let points): return .polygon(points: points.map(p))
    case .line(let from, let to): return .line(from: p(from), to: p(to))
    case .square(let x, let y, let side): return .square(x: round3(x), y: round3(y), side: round3(side))
    case .circle(let cx, let cy, let r): return .circle(cx: round3(cx), cy: round3(cy), r: round3(r))
    case .triangle(let x, let y, let w, let h): return .triangle(x: round3(x), y: round3(y), w: round3(w), h: round3(h))
    case .rightTriangle(let x0, let y0, let x1, let y1): return .rightTriangle(x0: round3(x0), y0: round3(y0), x1: round3(x1), y1: round3(y1))
    }
}
