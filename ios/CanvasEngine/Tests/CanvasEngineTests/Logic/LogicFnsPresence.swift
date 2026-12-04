// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import Foundation

/// Presence and the people on a board (spec/collaboration.md §4.3, §4.6,
/// §6.1, §6.2, §7.1), and the sharing rules the server enforces (§2.7,
/// §2.9, §2.10): the twin of web/src/test/logic/fns/presence.ts and the
/// newer cases of fns/share.ts. The functions live in CanvasStore.
let PRESENCE_LOGIC_FNS: [String: LogicFn] = {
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
    func entries(_ json: JSON) throws -> [PresenceEntry] {
        try json.array().map { e in
            let editing = try e.get("editingTextId")
            return PresenceEntry(
                userId: try e.str("userId"), deviceId: try e.str("deviceId"), role: ShareRole(rawValue: try e.str("role")) ?? .viewer,
                editingTextId: editing.isNull ? nil : try editing.string(), since: try e.num("since")
            )
        }
    }
    func view(_ json: JSON) throws -> BoardView {
        BoardView(x: try json.num("x"), y: try json.num("y"), w: try json.num("w"), h: try json.num("h"))
    }
    func point(_ json: JSON?) throws -> (x: Double, y: Double)? {
        guard let json, !json.isNull else { return nil }
        return (try json.num("x"), try json.num("y"))
    }

    fns["presence.liveEditors"] = { i in
        let list = try entries(i.get("entries"))
        let max = try i.get("max").int()
        return .object([
            "editors": .array(liveEditors(list, max: max).map(JSON.string)),
            "pastLimit": .bool(overLiveEditorLimit(list, userId: try i.str("self"), max: max)),
        ])
    }
    fns["presence.softLock"] = { i in
        guard let holder = softLock(try entries(i.get("entries")), textId: try i.str("textId"), selfKey: try i.str("selfKey")) else { return .null }
        return .object(["key": .string(holder.key), "userId": .string(holder.userId)])
    }
    fns["presence.avatarStack"] = { i in
        let stack = avatarStack(try entries(i.get("entries")), selfUserId: try i.str("self"))
        return .object(["more": .out(stack.more), "shown": .array(stack.shown.map { .string($0.userId) })])
    }
    fns["presence.trackThrottle"] = { i in
        var throttle = PresenceThrottle(minMs: try i.num("minMs"))
        var tracks: [JSON] = []
        func advance(to end: Double) {
            while let due = throttle.due, due <= end {
                if let presence = throttle.flush(now: due) { tracks.append(.object(["at": .out(due), "presence": toJSON(presence)])) }
            }
        }
        for (index, change) in try i.list("changes").enumerated() {
            let at = try change.num("at")
            advance(to: at)
            let presence = foundation(try change.get("presence")) as? [String: Any] ?? [:]
            if index == 0 {
                throttle.rejoined(presence, now: at)
            } else if let sent = throttle.change(presence, now: at) {
                tracks.append(.object(["at": .out(at), "presence": toJSON(sent)]))
            }
        }
        advance(to: try i.num("until"))
        return .array(tracks)
    }
    fns["presence.cursorShown"] = { i in
        let x = try i.get("x")
        return .bool(cursorShown(idleMs: try i.num("idleMs"), inPresence: try i.flag("inPresence"), lastAt: try i.num("lastAt"),
                                 now: try i.num("now"), x: x.isNull ? nil : try x.double()))
    }
    fns["presence.outlineShown"] = { i in .bool(outlineShown(try view(i.get("view")), mine: try view(i.get("mine")))) }
    fns["presence.overviewCamera"] = { i in
        let content = try i.get("content")
        let camera = overviewCamera(content: content.isNull ? nil : try Rect(content), views: try i.list("views").map(view))
        return camera?.json ?? .null
    }
    fns["presence.followCamera"] = { i in followCamera(try view(i.get("view")), width: try i.num("width"), height: try i.num("height")).json }

    fns["realtime.cursorThrottle"] = { i in
        var tuning = RealtimeTuning()
        if let overrides = foundation(try i.get("tuning")) as? [String: Any] { tuning = RealtimeTuning(json: overrides) }
        var sender = CursorSender(key: "u:d", tuning: tuning)
        var sent: [JSON] = []
        func record(_ message: CursorMessage?, _ at: Double) {
            guard let message else { return }
            sent.append(.object(["at": .out(at), "message": toJSON(message.payload)]))
        }
        func advance(to end: Double) {
            while let due = sender.timerAt, due <= end { record(sender.fire(now: due), due) }
        }
        func gate(_ json: JSON) throws -> CursorGate {
            CursorGate(others: try json.get("others").int(), room: try json.get("room").int(), canBroadcast: try json.flag("canBroadcast"),
                       visible: try json.flag("visible"), drawing: json["drawing"].map { (try? $0.bool()) ?? false } ?? false,
                       leading: json["leading"].map { (try? $0.bool()) ?? false } ?? false)
        }
        record(sender.setGate(try gate(i.get("gate")), now: 0), 0)
        for step in try i.list("steps") {
            let at = try step.num("at")
            advance(to: at)
            switch try step.str("kind") {
            case "pointer":
                var tip: CursorTip?
                if let raw = step["tip"], !raw.isNull { tip = CursorTip(x: try raw.num("x"), y: try raw.num("y"), hover: try raw.flag("hover")) }
                record(sender.pointer(screen: try point(step.get("screen")), board: try point(step["board"]), tip: tip, now: at), at)
            case "camera":
                record(sender.camera(try view(step.get("view")), now: at), at)
            default:
                record(sender.setGate(try gate(step), now: at), at)
            }
        }
        advance(to: try i.num("until"))
        return .array(sent)
    }

    // ── Sharing rules (share/logic.ts) ──

    fns["share.liveSet"] = { i in
        let members = try i.list("members").map {
            DatedMember(createdAt: try $0.str("createdAt"), nodeId: try $0.str("nodeId"), userId: try $0.str("userId"))
        }
        let max = try i.get("max")
        let deleted = Set((try? i.list("deleted"))?.compactMap { try? $0.string() } ?? [])
        return .array(liveSet(members: members, owner: try i.str("owner"), scope: try i.list("scope").map { try $0.string() }, deleted: deleted,
                              max: max.isNull ? nil : try max.int()).map(JSON.string))
    }
    fns["share.generalAccessChange"] = { i in
        let members = try i.list("members").map {
            NodeMember(role: ShareRole(rawValue: try $0.str("role")) ?? .viewer, source: try $0.str("source"), userId: try $0.str("userId"))
        }
        let out = generalAccessChange(members, mode: try i.str("mode"), role: ShareRole(rawValue: try i.str("role")) ?? .viewer)
        return .object([
            "members": .array(out.members.map { .object(["role": .string($0.role.rawValue), "source": .string($0.source), "userId": .string($0.userId)]) }),
            "rotate": .bool(out.rotate),
        ])
    }
    fns["share.memberGuard"] = { i in
        let nodes = try i.list("nodes").map {
            ShareTreeNode(id: try $0.str("id"), parentId: try $0.get("parentId").isNull ? nil : try $0.str("parentId"),
                          ownerId: try $0.str("ownerId"), deleted: try $0.flag("deleted"))
        }
        let members = try i.list("members").map {
            ShareMemberRow(nodeId: try $0.str("nodeId"), userId: try $0.str("userId"), role: ShareRole(rawValue: try $0.str("role")) ?? .viewer)
        }
        let raw = try i.get("change")
        let change: MemberChange
        if try raw.str("op") == "insert" {
            let parent = try raw.get("parentId")
            change = .insert(ownerId: try raw.str("ownerId"), parentId: parent.isNull ? nil : try parent.string())
        } else {
            guard case .object(let patch) = try raw.get("patch") else { throw JSON.AccessError(description: "patch is not an object") }
            let deleted: Bool? = patch["deleted"].flatMap { if case .bool(let b) = $0 { return b } else { return nil } }
            var parentId: String??
            if let value = patch["parent_id"] { parentId = .some(value.isNull ? nil : try value.string()) }
            change = .update(id: try raw.str("id"), columns: Set(patch.keys), deleted: deleted, parentId: parentId)
        }
        return .string(memberGuard(change, nodes: nodes, members: members, user: try i.str("user"), sharingActive: try i.flag("sharingActive")).rawValue)
    }
    return fns
}()
