// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasStore
import Foundation

/// Sharing and the live channel (spec/collaboration.md): the twin of
/// web/src/test/logic/fns/share.ts. The functions live in CanvasStore.
let SHARE_LOGIC_FNS: [String: LogicFn] = {
    var fns: [String: LogicFn] = [:]
    func orNull(_ text: String?) -> JSON { text.map(JSON.string) ?? .null }
    func nodes(_ json: JSON) throws -> [ShareTreeNode] {
        try json.array().map {
            ShareTreeNode(id: try $0.str("id"), parentId: try $0.get("parentId").isNull ? nil : try $0.str("parentId"),
                          ownerId: try $0.str("ownerId"), deleted: try $0.flag("deleted"))
        }
    }
    func members(_ json: JSON) throws -> [ShareMemberRow] {
        try json.array().map {
            ShareMemberRow(nodeId: try $0.str("nodeId"), userId: try $0.str("userId"), role: ShareRole(rawValue: try $0.str("role")) ?? .viewer)
        }
    }
    func entry(_ json: JSON, state: String = "ok", setAside: Bool = false) throws -> SharedEntry {
        let opened = json["lastOpenedAt"] ?? json["openedAt"]
        var out = SharedEntry(
            nodeId: (try? json.str("nodeId")) ?? "n", kind: .canvas, title: "", role: .viewer, state: state, ownerId: "o",
            sharedAt: (try? json.str("sharedAt")) ?? "1970-01-01T00:00:00Z",
            openedAt: opened.flatMap { $0.isNull ? nil : try? $0.string() }, lastOpenedAt: opened.flatMap { $0.isNull ? nil : try? $0.string() }
        )
        out.setAside = setAside
        return out
    }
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

    fns["share.normaliseEmail"] = { i in orNull(normaliseEmail(try i.str("email"))) }
    fns["share.itemUrl"] = { i in
        let key = try i.get("key")
        let link = SharedLink(kind: try i.str("kind") == "folder" ? .folder : .board, id: try i.str("id"), key: key.isNull ? nil : try key.string())
        return .string(itemUrl(try i.str("origin"), link))
    }
    fns["share.parseItemUrl"] = { i in
        guard let url = URL(string: try i.str("href")), let link = parseItemUrl(url) else { return .null }
        return .object(["id": .string(link.id), "key": orNull(link.key), "kind": .string(link.kind == .folder ? "folder" : "canvas")])
    }
    fns["share.effectiveRole"] = { i in
        let answer = effectiveRole(try nodes(i.get("nodes")), try members(i.get("members")), node: try i.str("node"), user: try i.str("user"))
        return .object(["role": orNull(answer.role?.rawValue), "shareRoot": orNull(answer.shareRoot)])
    }
    fns["share.shareRoots"] = { i in
        .array(shareRoots(try nodes(i.get("nodes")), try members(i.get("members")), user: try i.str("user")).map {
            .object(["nodeId": .string($0.nodeId), "role": .string($0.role.rawValue)])
        })
    }
    fns["share.sortShared"] = { i in
        let sort = SharedSort(rawValue: try i.str("mode")) ?? .lastOpened
        return .array(sortShared(try i.list("entries").map { try entry($0) }, sort).map { .string($0.nodeId) })
    }
    fns["share.shareMarks"] = { i in
        let marks = sharedMarks(try entry(i, state: try i.str("state"), setAside: try i.flag("setAside")))
        return .array(marks.map { .string($0.rawValue) })
    }
    fns["share.duplicatePlan"] = { i in
        let list = try i.list("nodes").map {
            DuplicateNode(id: try $0.str("id"), kind: try $0.str("kind") == "folder" ? .folder : .canvas,
                          parentId: try $0.get("parentId").isNull ? nil : try $0.str("parentId"), sortOrder: try $0.num("sortOrder"))
        }
        let max = try i.get("maxCanvases")
        let plan = duplicatePlan(list, root: try i.str("root"), limited: try i.flag("limited"), maxCanvases: max.isNull ? nil : try max.int(),
                                 usedCanvases: try i.get("usedCanvases").int())
        return .object(["action": .string(plan.paywall ? "paywall" : "copy"), "canvases": .out(plan.canvases), "order": .array(plan.order.map(JSON.string))])
    }
    fns["share.initials"] = { i in .string(initials(try i.str("name"))) }
    fns["share.defaultColour"] = { i in .out(defaultColour(try i.str("userId"))) }
    fns["share.cleanDisplayName"] = { i in orNull(cleanDisplayName(try i.str("name"))) }
    fns["share.boardTopic"] = { i in .string(boardTopic(try i.str("boardId"), try i.get("epoch").int())) }
    fns["share.parseBoardTopic"] = { i in
        guard let topic = parseBoardTopic(try i.str("topic")) else { return .null }
        return .object(["boardId": .string(topic.boardId), "epoch": .out(topic.epoch)])
    }
    fns["share.tuningFrom"] = { i in
        let overrides = try i.get("overrides")
        let tuning = RealtimeTuning(json: foundation(overrides) as? [String: Any] ?? [:])
        return .object([
            "CLIENT_MSG_BURST": .out(tuning.clientMsgBurst), "CLIENT_MSG_PER_S": .out(tuning.clientMsgPerS), "GAP_WAIT_MS": .out(tuning.gapWaitMs),
            "CURSOR_HZ": .out(tuning.cursorHz), "CURSOR_IDLE_MS": .out(tuning.cursorIdleMs), "CURSOR_MIN_MOVE_PX": .out(tuning.cursorMinMovePx),
            "CURSOR_ROOM_MAX": .out(tuning.cursorRoomMax),
            "HIDDEN_LEAVE_MS": .out(tuning.hiddenLeaveMs), "LIVE_RESYNC_MS": .out(tuning.liveResyncMs), "LIVE_UPLOAD_MS": .out(tuning.liveUploadMs),
            "PATCH_BROADCAST_MAX": .out(tuning.patchBroadcastMax), "PATCH_BROADCAST_MIN_MS": .out(tuning.patchBroadcastMinMs),
            "PRESENCE_MIN_MS": .out(tuning.presenceMinMs), "live_enabled": .bool(tuning.liveEnabled),
            "LIVE_BATCH_MS": .out(tuning.liveBatchMs), "LIVE_PLAYBACK_DELAY_MS": .out(tuning.livePlaybackDelayMs),
            "LIVE_MAX_POINTS": .out(tuning.liveMaxPoints), "GHOST_TIMEOUT_MS": .out(tuning.ghostTimeoutMs), "live_strokes": .bool(tuning.liveStrokes),
            "LASER_FADE_MS": .out(tuning.laserFadeMs), "PING_HOLD_MS": .out(tuning.pingHoldMs), "PING_MS": .out(tuning.pingMs),
            "REACTION_MS": .out(tuning.reactionMs), "REACTION_MIN_MS": .out(tuning.reactionMinMs), "teaching_enabled": .bool(tuning.teachingEnabled),
        ])
    }
    fns["share.patchDecision"] = { i in
        let decision = patchDecision(seq: try i.get("seq").int(), rowSeq: try i.get("rowSeq").int(), hasBody: try i.flag("hasBody"), decodes: try i.flag("decodes"))
        return .string(decision == .catchUp ? "catch-up" : decision.rawValue)
    }
    fns["share.tokenBucket"] = { i in
        var bucket = TokenBucket(rate: try i.num("rate"), burst: try i.num("burst"))
        return .array(try i.list("takes").map { .bool(bucket.take(now: try $0.double())) })
    }
    fns["share.patchThrottle"] = { i in
        var throttle = PatchThrottle(minMs: try i.num("minMs"), maxBody: try i.get("maxBody").int())
        var bucket = TokenBucket(rate: 6, burst: 10)
        var sent: [JSON] = []
        func send(_ message: PatchBroadcast?, _ at: Double) {
            guard let message, bucket.take(now: at) else { return }
            sent.append(.object(["at": .out(at), "message": .object(message.payload.mapValues { value in
                if let text = value as? String { return .string(text) }
                return .out((value as? Int) ?? 0)
            })]))
        }
        func advance(to end: Double) {
            while let due = throttle.due, due <= end { send(throttle.flush(now: due), due) }
        }
        for stored in try i.list("stored") {
            let at = try stored.num("at")
            advance(to: at)
            let body = try stored.get("body")
            send(throttle.stored(seq: try stored.get("seq").int(), body: body.isNull ? nil : try body.string(), now: at), at)
        }
        advance(to: try i.num("until"))
        return .array(sent)
    }
    return fns
}()
