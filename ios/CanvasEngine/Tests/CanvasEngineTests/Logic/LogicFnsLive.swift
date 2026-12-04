// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import Foundation

/// `live` strokes and the device's one token bucket (spec/collaboration.md
/// §4.3, §6.3): the twin of web/src/test/logic/fns/live.ts. Each runs the
/// web harness's manual clock: timers fire in time order up to each step.
/// The web harness's `manualClock`, shared by the timers' closures.
private final class ManualClock {
    var now = 0.0
}

let LIVE_LOGIC_FNS: [String: LogicFn] = {
    var fns: [String: LogicFn] = [:]

    func foundation(_ json: JSON) -> Any {
        switch json {
        case .null: return NSNull()
        case .bool(let value): return value
        case .number(let value): return value
        case .string(let value): return value
        case .array(let value): return value.map(foundation)
        case .object(let value): return value.mapValues(foundation)
        }
    }
    func toJSON(_ value: Any) -> JSON {
        switch value {
        case is NSNull: return .null
        case let n as NSNumber where CFGetTypeID(n) == CFBooleanGetTypeID(): return .bool(n.boolValue)
        case let n as NSNumber: return .out(n.doubleValue)
        case let s as String: return .string(s)
        case let a as [Any]: return .array(a.map(toJSON))
        case let o as [String: Any]: return .object(o.mapValues(toJSON))
        default: return .null
        }
    }
    func tuning(_ i: JSON) -> RealtimeTuning {
        guard let raw = i["tuning"], let overrides = foundation(raw) as? [String: Any] else { return RealtimeTuning() }
        return RealtimeTuning(json: overrides)
    }
    func style(_ json: JSON) throws -> LiveStyle {
        let fill = json["fill"]
        return LiveStyle(
            brush: Brush(rawValue: try json.str("brush")) ?? .pen, color: try json.str("color"), opacity: try json.num("opacity"),
            width: try json.num("width"), fill: fill == nil || fill!.isNull ? nil : try fill!.string()
        )
    }
    func messageJSON(_ message: LiveMessage) -> JSON { toJSON(message.payload) }
    func geometry(_ json: JSON?) throws -> StrokeGeometry? {
        guard let json, !json.isNull else { return nil }
        return try StrokeGeometry(json)
    }
    func tip(_ json: JSON?) throws -> CursorTip? {
        guard let json, !json.isNull else { return nil }
        return CursorTip(x: try json.num("x"), y: try json.num("y"), hover: false)
    }

    /// The manual clock's timers: the earliest due at or before `end` runs first (ties: as listed).
    func advance(to end: Double, clock: ManualClock, timers: [() -> Double?], run: [(Double) -> Void]) {
        while true {
            var best: (index: Int, at: Double)?
            for (index, timer) in timers.enumerated() {
                guard let at = timer(), at <= end else { continue }
                if best == nil || at < best!.at { best = (index, at) }
            }
            guard let next = best else { break }
            clock.now = max(clock.now, next.at)
            run[next.index](next.at)
        }
        clock.now = max(clock.now, end)
    }

    fns["realtime.liveBatches"] = { i in
        let tuning = tuning(i)
        let rawBucket = i["bucket"]
        let rate = rawBucket.flatMap { $0.isNull ? nil : try? $0.num("rate") } ?? 6
        let burst = rawBucket.flatMap { $0.isNull ? nil : try? $0.num("burst") } ?? 10
        let clock = ManualClock()
        var bucket = BroadcastBucket<LiveMessage>(rate: rate, burst: burst)
        var drainAt: Double?
        var sent: [JSON] = []
        var batcher = LiveBatcher(key: "u:d", tuning: tuning)
        func drain() {
            guard drainAt == nil else { return }
            while !bucket.waiting.isEmpty {
                if let message = bucket.release(now: clock.now) {
                    sent.append(["at": .out(clock.now), "message": messageJSON(message)])
                } else {
                    drainAt = clock.now + max(1, bucket.waitMs(now: clock.now) ?? 1)
                    return
                }
            }
        }
        let timers: [() -> Double?] = [{ batcher.timerAt }, { drainAt }]
        let run: [(Double) -> Void] = [
            { at in
                batcher.fire(now: at) { message in
                    guard bucket.now(at) else { return false }
                    sent.append(["at": .out(at), "message": messageJSON(message)])
                    return true
                }
            },
            { _ in
                drainAt = nil
                drain()
            },
        ]
        batcher.setGate(true, now: 0)
        var points: [Point] = []
        for step in try i.list("steps") {
            advance(to: try step.num("at"), clock: clock, timers: timers, run: run)
            switch try step.str("kind") {
            case "start":
                let point = step["point"].flatMap { $0.isNull ? nil : $0 }
                points = try point.map { [try Point($0)] } ?? []
                let start: StrokeGeometry? = point != nil ? .freehand(points: points) : try geometry(step["shape"])
                batcher.start(id: try step.str("id"), style: try style(step.get("style")), geometry: start,
                              tip: points.first.map { CursorTip(x: $0.x, y: $0.y, hover: false) }, now: clock.now)
            case "points":
                points.append(contentsOf: try step.get("points").array().map(Point.init))
                batcher.update(geometry: .freehand(points: points), tip: points.last.map { CursorTip(x: $0.x, y: $0.y, hover: false) }, now: clock.now)
            case "shape":
                batcher.update(geometry: try geometry(step.get("shape")), tip: try tip(step["tip"]), now: clock.now)
            case "gate":
                batcher.setGate(try step.flag("open"), now: clock.now)
            case "spend":
                for _ in 0..<(try step.get("count").int()) { _ = bucket.now(clock.now) }
            default:
                if let message = batcher.finish(LiveEnd(rawValue: try step.str("how")) ?? .abandon, now: clock.now) {
                    bucket.queue(message)
                    drain()
                }
            }
        }
        advance(to: try i.num("until"), clock: clock, timers: timers, run: run)
        return .array(sent)
    }

    fns["realtime.tokenBucket"] = { i in
        let minMs = try i.num("minMs")
        let clock = ManualClock()
        var bucket = BroadcastBucket<String>(rate: try i.num("rate"), burst: try i.num("burst"))
        var drainAt: Double?
        var log: [JSON] = []
        func entry(_ event: String, _ result: String) -> JSON { ["at": .out(clock.now), "event": .string(event), "result": .string(result)] }
        func drain() {
            guard drainAt == nil else { return }
            while !bucket.waiting.isEmpty {
                if let event = bucket.release(now: clock.now) {
                    log.append(entry(event, "sent"))
                } else {
                    drainAt = clock.now + max(1, bucket.waitMs(now: clock.now) ?? 1)
                    return
                }
            }
        }
        // `patch`: the web's PatchBroadcaster — PATCH_BROADCAST_MIN_MS since the
        // last one, then a token from the same bucket (it waits for one).
        var patchAt: Double?
        var lastPatch = -Double.infinity
        var pendingPatch = false
        func schedulePatch() {
            guard patchAt == nil, pendingPatch else { return }
            let wait = max(lastPatch + minMs - clock.now, bucket.tokenWaitMs(now: clock.now), 0)
            if wait == 0 { flushPatch() } else { patchAt = clock.now + wait }
        }
        func flushPatch() {
            guard pendingPatch else { return }
            if clock.now < lastPatch + minMs || !bucket.now(clock.now) {
                schedulePatch()
                return
            }
            pendingPatch = false
            lastPatch = clock.now
            log.append(entry("patch", "sent"))
        }
        let timers: [() -> Double?] = [{ drainAt }, { patchAt }]
        let run: [(Double) -> Void] = [
            { _ in
                drainAt = nil
                drain()
            },
            { _ in
                patchAt = nil
                flushPatch()
            },
        ]
        for attempt in try i.list("attempts") {
            advance(to: try attempt.num("at"), clock: clock, timers: timers, run: run)
            switch try attempt.str("event") {
            case "cursor": log.append(entry("cursor", bucket.now(clock.now) ? "sent" : "dropped"))
            case "live": log.append(entry("live", bucket.now(clock.now) ? "sent" : "kept"))
            case "kick":
                bucket.queue("kick")
                drain()
            default:
                pendingPatch = true
                schedulePatch()
            }
        }
        advance(to: try i.num("until"), clock: clock, timers: timers, run: run)
        return .array(log)
    }

    fns["presence.ghostSchedule"] = { i in
        var ghosts = GhostStrokes(tuning: tuning(i))
        var frames: [JSON] = []
        for event in try i.list("events") {
            let at = try event.num("at")
            switch try event.str("kind") {
            case "live":
                let m = try event.get("message")
                let end = m["end"]
                var how = LiveEnd.none
                if let end, case .string(let text) = end { how = LiveEnd(rawValue: text) ?? .none }
                let points = try (m["points"]?.array() ?? []).map { p -> LivePoint in
                    let xyt = try p.array()
                    return LivePoint(x: try xyt[0].double(), y: try xyt[1].double(), t: try xyt[2].double())
                }
                let t0 = m["t0"].flatMap { $0.isNull ? nil : try? $0.double() }
                let message = LiveMessage(
                    key: try m.str("key"), id: try m.str("id"), n: try m.get("n").int(), t0: t0, style: try style(m.get("style")),
                    shape: try geometry(m["shape"]), points: points, tip: nil, end: how
                )
                ghosts.receive(message, now: at)
            case "merged":
                ghosts.merged(Set(try event.get("ids").array().map { try $0.string() }))
            default:
                ghosts.tick(now: at)
                frames.append(["at": .out(at), "strokes": .array(ghosts.strokes.map(\.json))])
            }
        }
        return .array(frames)
    }
    return fns
}()
