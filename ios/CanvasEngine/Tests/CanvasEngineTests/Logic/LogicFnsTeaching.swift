// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import Foundation

/// The teaching tools (spec/collaboration.md §7): the twin of
/// web/src/test/logic/fns/teaching.ts (the follow, press, trail and laser
/// functions and the audience topic). Timed ones run the web harness's
/// manual clock: timers fire in time order up to each step.
private final class TeachClock {
    var now = 0.0
}

/// Runs the earliest timer due at or before `end` first (ties: as listed).
private func advance(_ clock: TeachClock, to end: Double, timers: [() -> Double?], run: [(Double) -> Void]) {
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

private func foundationValue(_ json: JSON) -> Any {
    switch json {
    case .null: return NSNull()
    case .bool(let value): return value
    case .number(let value): return value
    case .string(let value): return value
    case .array(let value): return value.map(foundationValue)
    case .object(let value): return value.mapValues(foundationValue)
    }
}

private func jsonValue(_ value: Any) -> JSON {
    switch value {
    case is NSNull: return .null
    case let n as NSNumber where CFGetTypeID(n) == CFBooleanGetTypeID(): return .bool(n.boolValue)
    case let n as NSNumber: return .out(n.doubleValue)
    case let s as String: return .string(s)
    case let a as [Any]: return .array(a.map(jsonValue))
    case let o as [String: Any]: return .object(o.mapValues(jsonValue))
    default: return .null
    }
}

private func teachTuning(_ i: JSON) -> RealtimeTuning {
    guard let raw = i["tuning"], let overrides = foundationValue(raw) as? [String: Any] else { return RealtimeTuning() }
    return RealtimeTuning(json: overrides)
}

private func camera(_ json: JSON) throws -> Camera { Camera(x: try json.num("x"), y: try json.num("y"), zoom: try json.num("zoom")) }
private func cameraJSON(_ c: Camera) -> JSON { ["x": .out(c.x), "y": .out(c.y), "zoom": .out(c.zoom)] }
private func trailPoint(_ json: JSON) throws -> TrailPoint { TrailPoint(t: try json.num("t"), x: try json.num("x"), y: try json.num("y")) }
private func trailPointJSON(_ p: TrailPoint) -> JSON { ["t": .out(p.t), "x": .out(p.x), "y": .out(p.y)] }

let TEACHING_LOGIC_FNS: [String: LogicFn] = {
    var fns: [String: LogicFn] = [:]

    fns["presence.followState"] = { i in
        let selfKey = try i.str("selfKey")
        var following: String?
        var entries: [FollowEntry] = []
        var joined = true
        var teaching = true
        var out: [JSON] = []
        for step in try i.list("steps") {
            let event: FollowInput
            switch try step.str("kind") {
            case "follow": event = .follow(try step.str("key"))
            case "summon": event = .summon(try step.str("key"))
            case "pan": event = .pan
            case "zoom": event = .zoom
            case "press": event = .press
            case "stop": event = .stop
            case "presence":
                event = .presence(try step.list("entries").map {
                    FollowEntry(key: try $0.str("key"), userId: try $0.str("userId"), role: ShareRole(rawValue: try $0.str("role")) ?? .viewer)
                })
            case "channel": event = .channel(joined: try step.flag("joined"))
            default: event = .teaching(on: try step.flag("on"))
            }
            let result = followReduce(following, event, entries: entries, joined: joined, selfKey: selfKey, teaching: teaching)
            following = result.following
            switch event {
            case .presence(let now): entries = now
            case .channel(let value): joined = value
            case .teaching(let on): teaching = on
            default: break
            }
            let toast: JSON
            switch result.toast {
            case .left(let key)?: toast = ["key": .string(key), "kind": "left"]
            case .summoned(let key)?: toast = ["key": .string(key), "kind": "summoned"]
            case nil: toast = .null
            }
            out.append(["following": following.map(JSON.string) ?? .null, "toast": toast])
        }
        return .array(out)
    }

    fns["presence.followEase"] = { i in
        let from = try camera(i.get("from")), to = try camera(i.get("to"))
        let start = try i.num("start"), duration = try i.num("duration")
        return .array(try i.list("samples").map { cameraJSON(followEase(from: from, to: to, start: start, duration: duration, now: try $0.double())) })
    }

    fns["presence.leadingDevice"] = { i in
        let entries = try i.list("entries").map { (key: try $0.str("key"), since: try $0.num("since"), userId: try $0.str("userId")) }
        var viewAt: [String: Double] = [:]
        if case .object(let raw)? = i["viewAt"] { for (key, value) in raw { viewAt[key] = try value.double() } }
        return leadingDevice(entries, userId: try i.str("userId"), viewAt: viewAt).map(JSON.string) ?? .null
    }

    fns["presence.pingHold"] = { i in
        let clock = TeachClock()
        var press = LaserPress(tuning: teachTuning(i))
        var log: [JSON] = []
        func record(_ event: PressEvent?) {
            guard let event else { return }
            let at = JSON.out(clock.now)
            switch event {
            case .start(let points, let t0): log.append(["at": at, "kind": "start", "points": .array(points.map(trailPointJSON)), "t0": .out(t0)])
            case .point(let p): log.append(["at": at, "kind": "point", "point": trailPointJSON(p)])
            case .end: log.append(["at": at, "kind": "end"])
            case .ping(let p): log.append(["at": at, "kind": "ping", "x": .out(p.x), "y": .out(p.y)])
            }
        }
        let timers: [() -> Double?] = [{ press.pingAt }]
        let run: [(Double) -> Void] = [{ at in record(press.fire(now: at)) }]
        for step in try i.list("steps") {
            let at = try step.num("at")
            advance(clock, to: at, timers: timers, run: run)
            switch try step.str("kind") {
            case "down": press.press(PressSample(at: at, board: try Point(step.get("board")), screen: try Point(step.get("screen"))))
            case "move": record(press.move(PressSample(at: at, board: try Point(step.get("board")), screen: try Point(step.get("screen")))))
            default: record(press.release())
            }
        }
        advance(clock, to: try i.num("until"), timers: timers, run: run)
        return .array(log)
    }

    fns["presence.laserFade"] = { i in
        let clock = TeachClock()
        var trails = LaserTrails(tuning: teachTuning(i))
        var frames: [JSON] = []
        for event in try i.list("events") {
            clock.now = max(clock.now, try event.num("at"))
            switch try event.str("kind") {
            case "laser":
                guard let payload = foundationValue(try event.get("message")) as? [String: Any], let message = LaserMessage(payload: payload) else { continue }
                trails.receive(message, now: clock.now)
            case "own":
                trails.own(id: try event.str("id"), key: "self:d", point: Point(x: try event.num("x"), y: try event.num("y")), now: clock.now)
            default:
                let drawn = trails.frame(now: clock.now).map { trail -> JSON in
                    ["id": .string(trail.id), "key": .string(trail.key),
                     "points": .array(trail.dots.map { ["alpha": .out($0.alpha), "x": .out($0.x), "y": .out($0.y)] })]
                }
                frames.append(["at": .out(clock.now), "trails": .array(drawn)])
            }
        }
        return .array(frames)
    }

    fns["realtime.laserBatches"] = { i in
        let tuning = teachTuning(i)
        let rawBucket = i["bucket"]
        let rate = rawBucket.flatMap { $0.isNull ? nil : try? $0.num("rate") } ?? 6
        let burst = rawBucket.flatMap { $0.isNull ? nil : try? $0.num("burst") } ?? 10
        let clock = TeachClock()
        var bucket = BroadcastBucket<LaserMessage>(rate: rate, burst: burst)
        var drainAt: Double?
        var sent: [JSON] = []
        var sender = LaserSender(key: "u:d", tuning: tuning)
        func drain() {
            guard drainAt == nil else { return }
            while !bucket.waiting.isEmpty {
                if let message = bucket.release(now: clock.now) {
                    sent.append(["at": .out(clock.now), "message": jsonValue(message.payload)])
                } else {
                    drainAt = clock.now + max(1, bucket.waitMs(now: clock.now) ?? 1)
                    return
                }
            }
        }
        let timers: [() -> Double?] = [{ sender.timerAt }, { drainAt }]
        let run: [(Double) -> Void] = [
            { at in
                sender.fire(now: at) { message in
                    guard bucket.now(at) else { return false }
                    sent.append(["at": .out(at), "message": jsonValue(message.payload)])
                    return true
                }
            },
            { _ in
                drainAt = nil
                drain()
            },
        ]
        sender.setGate(true, now: 0)
        for step in try i.list("steps") {
            advance(clock, to: try step.num("at"), timers: timers, run: run)
            switch try step.str("kind") {
            case "start": sender.start(id: try step.str("id"), t0: try step.num("t0"), points: try step.list("points").map(trailPoint), now: clock.now)
            case "point": sender.add(try trailPoint(step.get("point")), now: clock.now)
            case "gate": sender.setGate(try step.flag("open"), now: clock.now)
            case "spend": for _ in 0..<(try step.get("count").int()) { _ = bucket.now(clock.now) }
            default:
                for message in sender.end() { bucket.queue(message) }
                drain()
            }
        }
        advance(clock, to: try i.num("until"), timers: timers, run: run)
        return .array(sent)
    }

    fns["share.audienceTopic"] = { i in .string(audienceTopic(try i.str("boardId"), try i.get("epoch").int())) }
    fns["share.parseAudienceTopic"] = { i in
        guard let topic = parseAudienceTopic(try i.str("topic")) else { return .null }
        return .object(["boardId": .string(topic.boardId), "epoch": .out(topic.epoch)])
    }

    // ── Comment pins (§7.6) ──

    func anyRecord(_ json: JSON) throws -> BoardRecord {
        if json["k"] == nil { return .tombstone(Tombstone(c: try json.get("c").int(), id: try json.str("id"), p: try json.str("p"))) }
        return .live(try recordFromJson(json))
    }
    func recordsOfSet(_ json: JSON) throws -> [BoardRecord] { recordsOf(try setFromJson(json)) }
    func threadsJSON(_ records: [BoardRecord]) -> JSON {
        .array(threadsOf(records).map { thread in
            [
                "anchor": thread.root.d.anchor.map { ["x": .out($0.x), "y": .out($0.y)] } ?? .null,
                "author": .string(thread.root.d.author), "edited": .bool(thread.root.d.edited), "id": .string(thread.root.id),
                "replies": .array(thread.replies.map { reply in
                    ["author": .string(reply.d.author), "edited": .bool(reply.d.edited), "id": .string(reply.id), "text": .string(reply.d.text)]
                }),
                "resolved": .bool(thread.resolved), "text": .string(thread.root.d.text),
            ]
        })
    }
    /// Every order of 0 ..< n, sorted as the web sorts them (by the joined string).
    func permutations(_ n: Int) -> [[Int]] {
        if n <= 1 { return [Array(0..<n)] }
        var out: [[Int]] = []
        for rest in permutations(n - 1) {
            for at in 0...rest.count { out.append(Array(rest[..<at]) + [n - 1] + Array(rest[at...])) }
        }
        return out.sorted { $0.map(String.init).joined(separator: ",") < $1.map(String.init).joined(separator: ",") }
    }

    fns["comments.threads"] = { i in
        let device = try i.str("device")
        let patches = try i.list("patches").map(recordsOfSet)
        var snapshot: [BoardRecord] = []
        if let raw = i["snapshot"], !raw.isNull { snapshot = try recordsOfSet(raw) }
        let orders = permutations(patches.count)
        var first: JSON?
        for order in orders {
            let replica = BoardReplica(device)
            replica.merge(snapshot)
            for index in order { replica.merge(patches[index]) }
            let out = threadsJSON(Array(replica.records.values))
            if first == nil { first = out } else if out != first { throw ModelError(description: "threads differ for order \(order)") }
        }
        return ["orders": .out(orders.count), "threads": first ?? .array([])]
    }
    fns["comments.canAct"] = { i in
        guard let action = CommentAction(rawValue: try i.str("action")) else { throw ModelError(description: "unknown action") }
        var selfToken: String?
        if let raw = i["self"], !raw.isNull { selfToken = try raw.string() }
        return .bool(commentAllowed(action: action, author: try i["author"].map { try $0.string() }, owner: try i.flag("owner"),
                                    selfToken: selfToken, shared: try i.flag("shared"), writable: try i.flag("writable")))
    }
    fns["comments.validText"] = { i in validCommentText(try i.str("text")).map(JSON.string) ?? .null }
    fns["comments.deleteThread"] = { i in
        .array(threadIds(try i.str("root"), try i.list("records").map(anyRecord)).map(JSON.string))
    }

    return fns
}()
