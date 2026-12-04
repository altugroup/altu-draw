// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// The server-side rules of sharing that clients mirror (spec/collaboration.md
/// §1.2, §2.7, §2.9, §2.10): the live set of a board, what a general-access
/// change does to a node's members, and the member guard of library changes.
/// Twins of `liveSet`, `generalAccessChange` and `memberGuard` in the web's
/// share/logic.ts; vectors share.liveSet, share.generalAccessChange,
/// share.memberGuard (the same tables the SQL is tested against).

// ── The live set (§2.9) ─────────────────────────────────────────────────

/// A member row with its date shared.
public struct DatedMember: Equatable, Sendable {
    public var createdAt: String
    public var nodeId: String
    public var userId: String

    public init(createdAt: String, nodeId: String, userId: String) {
        self.createdAt = createdAt
        self.nodeId = nodeId
        self.userId = userId
    }
}

/// Milliseconds since the epoch of an ISO 8601 time (as `Date.parse`), nil when it is not one.
func isoMs(_ text: String) -> Double? {
    let plain = ISO8601DateFormatter()
    let fractional = ISO8601DateFormatter()
    fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    guard let date = fractional.date(from: text) ?? plain.date(from: text) else { return nil }
    return date.timeIntervalSince1970 * 1000
}

/// The SQL `in_live_set`: the owner, then the first `max` other people of
/// the board's effective people. A person counts once, at their nearest node
/// of `scope` (the board's folders from the top, then the board) with their
/// earliest row there; ordered nearest node first, then `createdAt`, then
/// user id. Rows on deleted nodes or outside the scope do not count.
public func liveSet(members: [DatedMember], owner: String, scope: [String], deleted: Set<String> = [], max: Int?) -> [String] {
    var best: [String: (at: Int, ms: Double, userId: String)] = [:]
    for row in members {
        guard let at = scope.firstIndex(of: row.nodeId), !deleted.contains(row.nodeId), row.userId != owner else { continue }
        let ms = isoMs(row.createdAt) ?? .nan
        if let seen = best[row.userId], !(at > seen.at || (at == seen.at && ms < seen.ms)) { continue }
        best[row.userId] = (at, ms, row.userId)
    }
    let ordered = best.values.sorted { a, b in
        if a.at != b.at { return a.at > b.at }
        if a.ms != b.ms, !a.ms.isNaN, !b.ms.isNaN { return a.ms < b.ms }
        return a.userId < b.userId
    }.map(\.userId)
    return [owner] + (max.map { Array(ordered.prefix(Swift.max(0, $0))) } ?? ordered)
}

// ── General access (§1.2, §2.10) ────────────────────────────────────────

/// One `node_members` row of a node, with its source.
public struct NodeMember: Equatable, Sendable {
    public var role: ShareRole
    public var source: String
    public var userId: String

    public init(role: ShareRole, source: String, userId: String) {
        self.role = role
        self.source = source
        self.userId = userId
    }
}

/// `set_link_access` on one node's members: Restricted removes every
/// link-source member; a link role sets every link-source member to it.
/// Email members never change. Epochs rotate when anyone lost access or was
/// downgraded (editor → viewer).
public func generalAccessChange(_ members: [NodeMember], mode: String, role: ShareRole) -> (members: [NodeMember], rotate: Bool) {
    var lost = 0, down = 0
    var out: [NodeMember] = []
    for member in members {
        if member.source != "link" {
            out.append(member)
        } else if mode == "restricted" {
            lost += 1
        } else {
            if member.role != role && role == .viewer { down += 1 }
            var next = member
            next.role = role
            out.append(next)
        }
    }
    return (out, lost > 0 || down > 0)
}

// ── The member guard (§2.7) ─────────────────────────────────────────────

/// A member's proposed library change: a new node under `parentId`, or a
/// patch of node `id` (only the columns that change; `parent_id` may be null).
public enum MemberChange: Sendable {
    case insert(ownerId: String, parentId: String?)
    case update(id: String, columns: Set<String>, deleted: Bool?, parentId: String??)
}

/// What `library_nodes_member_guard` answers.
public enum GuardAnswer: String, Sendable {
    case allowed, rls
    case ownerOnly = "owner_only"
    case sharingPaused = "sharing_paused"
}

private let MEMBER_COLUMNS: Set<String> = ["name", "sort_order", "parent_id", "deleted", "updated_at", "deleted_at", "ancestors"]

/// The guard's answer for `user`'s change: `allowed`, `rls` (no role there:
/// left to row-level security), or `owner_only` / `sharing_paused` (PT403).
/// `sharingActive` is the tree owner's `sharing_active`. Rows on deleted
/// nodes give no role.
public func memberGuard(_ change: MemberChange, nodes list: [ShareTreeNode], members: [ShareMemberRow], user: String, sharingActive: Bool) -> GuardAnswer {
    let nodes = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    func roleIn(_ scope: [String]) -> ShareRole? {
        var role: ShareRole?
        for row in members where row.userId == user && scope.contains(row.nodeId) && nodes[row.nodeId]?.deleted == false {
            if role == nil || row.role > role! { role = row.role }
        }
        return role
    }
    func canEditNode(_ id: String) -> Bool {
        guard let node = nodes[id] else { return false }
        if node.ownerId == user { return true }
        return !node.deleted && roleIn(shareScope(nodes, id)) == .editor && sharingActive
    }

    switch change {
    case .insert(let ownerId, let parentId):
        guard ownerId != user, let parentId else { return .allowed }
        guard let parent = nodes[parentId], parent.ownerId != user, !parent.deleted else { return .allowed }
        let role = roleIn(shareScope(nodes, parent.id))
        if role == .editor && !sharingActive { return .sharingPaused }
        if role == .viewer { return .ownerOnly }
        return role == nil ? .rls : .allowed
    case .update(let id, let columns, let deleted, let parentId):
        guard let node = nodes[id] else { return .rls }
        if node.ownerId == user { return .allowed }
        let scope = shareScope(nodes, node.id)
        if roleIn(Array(scope.dropLast())) != .editor { return roleIn(scope) == nil ? .rls : .ownerOnly }
        if !sharingActive { return .sharingPaused }
        if !columns.isSubset(of: MEMBER_COLUMNS) || (node.deleted && deleted == false) { return .ownerOnly }
        if let parent = node.parentId.flatMap({ nodes[$0] }), parent.deleted {
            let others = columns.subtracting(["deleted", "updated_at", "deleted_at", "ancestors"])
            if !others.isEmpty || (deleted ?? node.deleted) != true { return .ownerOnly }
        }
        if let next = parentId, next != node.parentId, next == nil || !canEditNode(next!) { return .ownerOnly }
        return .allowed
    }
}
