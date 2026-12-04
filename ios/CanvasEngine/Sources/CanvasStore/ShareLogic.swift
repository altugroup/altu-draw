// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import Foundation

/// The pure rules of sharing (spec/collaboration.md §1–§4), with the names
/// the conformance vectors use (`fixtures/logic/share/`, `realtime.*`).
/// Mirrors the web's store/sharing.ts and sync/realtime.ts.

// ── Addresses (§1.3) ────────────────────────────────────────────────────

/// An address as the server compares it: Unicode NFC, white space trimmed,
/// lower case; nil when malformed (one "@", a local part, a domain with a
/// dot, no white space or control characters, at most 254 characters). The
/// same rule as `public.normalise_email`.
public func normaliseEmail(_ text: String) -> String? {
    let email = text.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard email.count <= 254, !email.contains("@."), !email.contains("..") else { return nil }
    let bad = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
    let parts = email.split(separator: "@", omittingEmptySubsequences: false)
    guard parts.count == 2, !parts[0].isEmpty, parts[0].unicodeScalars.allSatisfy({ !bad.contains($0) }) else { return nil }
    let domain = parts[1]
    guard domain.unicodeScalars.allSatisfy({ !bad.contains($0) }), let dot = domain.lastIndex(of: "."),
          dot != domain.startIndex, domain.index(after: dot) != domain.endIndex
    else { return nil }
    // The part after the last dot must not start with a dot (covered above) and is non-empty.
    return email
}

// ── Links (§1.2, §1.8) ──────────────────────────────────────────────────

public enum SharedLinkKind: String, Equatable, Sendable {
    case board, folder
}

/// A board or folder link: `/c/<uuid>` or `/app?folder=<uuid>`, with the
/// link key in the fragment (`#k=<key>`) when there is one.
public struct SharedLink: Equatable, Sendable {
    public var kind: SharedLinkKind
    public var id: String
    public var key: String?

    public init(kind: SharedLinkKind, id: String, key: String? = nil) {
        self.kind = kind
        self.id = id
        self.key = key
    }
}

private func isUuid(_ text: String) -> Bool {
    text.range(of: "^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$", options: .regularExpression) != nil
}

/// A link key is 22 base64url characters (16 bytes, unpadded).
public func isLinkKey(_ text: String) -> Bool {
    text.range(of: "^[A-Za-z0-9_-]{22}$", options: .regularExpression) != nil
}

/// The item's URL on `origin` (no trailing slash), with the key when given.
public func itemUrl(_ origin: String, _ link: SharedLink) -> String {
    let base = origin.hasSuffix("/") ? String(origin.dropLast()) : origin
    let path = link.kind == .board ? "\(base)/c/\(link.id.lowercased())" : "\(base)/app?folder=\(link.id.lowercased())"
    guard let key = link.key, !key.isEmpty else { return path }
    return "\(path)#k=\(key)"
}

/// Reads a board or folder link (any origin). A malformed key is dropped:
/// the link still opens the item for people who already have access.
public func parseItemUrl(_ url: URL) -> SharedLink? {
    guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
    let parts = components.path.split(separator: "/").map(String.init)
    var link: SharedLink?
    if parts.count == 2, parts[0] == "c", isUuid(parts[1]) {
        link = SharedLink(kind: .board, id: parts[1].lowercased())
    } else if parts == ["app"] || parts == ["app", "shared"],
              let folder = components.queryItems?.first(where: { $0.name == "folder" })?.value, isUuid(folder)
    {
        link = SharedLink(kind: .folder, id: folder.lowercased())
    }
    guard var found = link else { return nil }
    if let fragment = components.fragment {
        for pair in fragment.split(separator: "&") where pair.hasPrefix("k=") {
            let key = String(pair.dropFirst(2))
            if isLinkKey(key) { found.key = key }
        }
    }
    return found
}

// ── People (§2.1) ───────────────────────────────────────────────────────

/// "Anna Lind" → "AL", "anna" → "A", "Åsa-Britt Ek" → "ÅE": the first
/// grapheme of the first word and, with two or more words, of the last.
public func initials(_ name: String) -> String {
    let words = name.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
    guard let first = words.first?.first else { return "" }
    var out = String(first)
    if words.count > 1, let last = words.last?.first { out.append(last) }
    return out.uppercased(with: Locale(identifier: ""))
}

/// FNV-1a, 32 bits, of the UTF-8 bytes.
public func fnv1a32(_ text: String) -> UInt32 {
    var hash: UInt32 = 0x811c_9dc5
    for byte in text.utf8 {
        hash ^= UInt32(byte)
        hash = hash &* 0x0100_0193
    }
    return hash
}

/// The colour offered first: `fnv1a32(userId as lower-case text) mod 8`.
public func defaultColour(_ userId: String) -> Int { Int(fnv1a32(userId.lowercased()) % 8) }

/// A display name as saved: trimmed; nil when it is not 1–40 characters or
/// code points or has a control character (the `profiles` check).
public func cleanDisplayName(_ text: String) -> String? {
    let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard (1...40).contains(name.unicodeScalars.count), name.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { return nil }
    return name
}

// ── The Shared with me page (§1.9) ──────────────────────────────────────

public enum SharedSort: String, Sendable {
    case lastOpened, dateShared

    /// Where the choice is remembered on the device.
    public static let storageKey = "altu-draw.sharedSort"
}

/// The page's order. Last opened: newest first, never opened last, ties by
/// date shared; Date shared: newest first. Ties after that by id.
public func sortShared(_ entries: [SharedEntry], _ sort: SharedSort) -> [SharedEntry] {
    entries.sorted { a, b in
        if sort == .lastOpened {
            let x = a.lastOpenedAt.map(parseTime), y = b.lastOpenedAt.map(parseTime)
            if let x, let y, x != y { return x > y }
            if (x == nil) != (y == nil) { return x != nil }
        }
        let x = parseTime(a.sharedAt), y = parseTime(b.sharedAt)
        if x != y { return x > y }
        return a.nodeId < b.nodeId
    }
}

/// The marks a card shows, in this order.
public enum SharedMark: String, Sendable {
    case new, paused, notSaved
}

public func sharedMarks(_ entry: SharedEntry) -> [SharedMark] {
    var marks: [SharedMark] = []
    if entry.isNew { marks.append(.new) }
    if entry.paused { marks.append(.paused) }
    if entry.setAside { marks.append(.notSaved) }
    return marks
}

// ── Duplicate to my boards (§3.3) ───────────────────────────────────────

/// Whether `canvases` new boards fit the member's plan (nil limit: no limit).
public func duplicateFits(canvases: Int, used: Int, limit: Int?) -> Bool {
    guard let limit else { return true }
    return used + canvases <= limit
}

// ── Access in a tree (§2.6, §1.9; vectors share.effectiveRole, share.shareRoots) ──

/// A node as the access rules see it.
public struct ShareTreeNode: Equatable, Sendable {
    public var id: String
    public var parentId: String?
    public var ownerId: String
    public var deleted: Bool

    public init(id: String, parentId: String?, ownerId: String, deleted: Bool) {
        self.id = id
        self.parentId = parentId
        self.ownerId = ownerId
        self.deleted = deleted
    }
}

/// A `node_members` row.
public struct ShareMemberRow: Equatable, Sendable {
    public var nodeId: String
    public var userId: String
    public var role: ShareRole

    public init(nodeId: String, userId: String, role: ShareRole) {
        self.nodeId = nodeId
        self.userId = userId
        self.role = role
    }
}

/// The node and the folders above it, top first (S(n) = ancestors || id).
public func shareScope(_ nodes: [String: ShareTreeNode], _ id: String) -> [String] {
    var out: [String] = []
    var seen = Set<String>()
    var at: String? = id
    while let here = at, !seen.contains(here), let node = nodes[here] {
        seen.insert(here)
        out.insert(here, at: 0)
        at = node.parentId
    }
    return out
}

/// The user's role on a node and where it comes from (`node_role`,
/// `board_access.shareRoot`): owner for the node's owner (also in the
/// Trash); otherwise, unless the node is deleted, the highest role among the
/// user's rows on the node or a folder above it that is not deleted, and the
/// nearest such node.
public func effectiveRole(_ nodes: [ShareTreeNode], _ members: [ShareMemberRow], node: String, user: String)
    -> (role: ShareRole?, shareRoot: String?)
{
    let byId = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    guard let target = byId[node] else { return (nil, nil) }
    if target.ownerId == user { return (.owner, nil) }
    if target.deleted { return (nil, nil) }
    let scope = shareScope(byId, node)
    var role: ShareRole?
    var root: String?
    var nearest = -1
    for row in members where row.userId == user {
        guard let at = scope.firstIndex(of: row.nodeId), byId[row.nodeId]?.deleted == false, row.role != .owner else { continue }
        if role.map({ row.role > $0 }) ?? true { role = row.role }
        if at > nearest {
            nearest = at
            root = row.nodeId
        }
    }
    return (role, root)
}

/// The Shared with me entries (`shared_with_me()`): nodes with a row of the
/// user, not deleted, not the user's own, with no row of the user on a folder
/// above; each with its effective role, by node id.
public func shareRoots(_ nodes: [ShareTreeNode], _ members: [ShareMemberRow], user: String) -> [(nodeId: String, role: ShareRole)] {
    let byId = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    let mine = Set(members.filter { $0.userId == user && byId[$0.nodeId]?.deleted == false }.map(\.nodeId))
    var out: [(nodeId: String, role: ShareRole)] = []
    for id in mine {
        guard let node = byId[id], node.ownerId != user else { continue }
        if shareScope(byId, id).dropLast().contains(where: mine.contains) { continue }
        if let role = effectiveRole(nodes, members, node: id, user: user).role, role != .owner { out.append((id, role)) }
    }
    return out.sorted { $0.nodeId < $1.nodeId }
}

// ── Duplicate to my boards (§3.3; vector share.duplicatePlan) ───────────

public struct DuplicateNode: Equatable, Sendable {
    public var id: String
    public var kind: NodeKind
    public var parentId: String?
    public var sortOrder: Double

    public init(id: String, kind: NodeKind, parentId: String?, sortOrder: Double) {
        self.id = id
        self.kind = kind
        self.parentId = parentId
        self.sortOrder = sortOrder
    }
}

/// What a copy makes, in order: the root, then depth first, each folder's
/// folders before its boards, each by sort order then id; `paywall` when a
/// limited plan would pass its limit.
public func duplicatePlan(_ nodes: [DuplicateNode], root: String, limited: Bool, maxCanvases: Int?, usedCanvases: Int)
    -> (paywall: Bool, canvases: Int, order: [String])
{
    var children: [String: [DuplicateNode]] = [:]
    for node in nodes { children[node.parentId ?? "", default: []].append(node) }
    func ordered(_ list: [DuplicateNode]) -> [DuplicateNode] {
        list.sorted { a, b in
            if a.kind != b.kind { return a.kind == .folder }
            if a.sortOrder != b.sortOrder { return a.sortOrder < b.sortOrder }
            return a.id < b.id
        }
    }
    var order: [String] = []
    var canvases = 0
    func visit(_ node: DuplicateNode) {
        if order.contains(node.id) { return }
        order.append(node.id)
        if node.kind == .canvas { canvases += 1 } else { for child in ordered(children[node.id] ?? []) { visit(child) } }
    }
    if let top = nodes.first(where: { $0.id == root }) { visit(top) }
    let room = !limited || maxCanvases.map { usedCanvases + canvases <= $0 } ?? true
    return (!room, canvases, order)
}
