// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import Foundation

/// What other people share with this account (spec/collaboration.md §1.9,
/// §2.14, §8.1): the share roots of the Shared with me page, the rows of the
/// shared trees, the last known access to each shared board, and the owner's
/// badges. Kept on the device like the library (offline browsing), in a store
/// of its own (`shared`) so it never mixes with the account's tree.
/// Mirrors the web's store/shared.ts.
///
/// - Rows come from the library's own reload (`ingest`): the server returns
///   shared rows with the account's, and the library hands over the ones of
///   other owners. Tombstones (rows in the owner's Trash) are left out.
/// - `refresh` reads `shared_with_me()` and `owned_share_counts()`.
/// - An editor's changes inside a shared tree go through the outbox like the
///   library's, with `owner_id` the tree's owner.
/// - When a share root stops being listed, or a board answers `gone`, the
///   tree's boards are dropped from the device, unless they hold set-aside
///   edits: then the entry stays as "Not saved" (§8.1).
@MainActor
public final class SharedStore {
    public struct Deps {
        public var userId: String
        public var db: DbQueue
        public var boards: BoardStore
        public var outbox: Outbox
        public var remote: Remote
        public var onChange: () -> Void

        public init(userId: String, db: DbQueue, boards: BoardStore, outbox: Outbox, remote: Remote, onChange: @escaping () -> Void) {
            self.userId = userId
            self.db = db
            self.boards = boards
            self.outbox = outbox
            self.remote = remote
            self.onChange = onChange
        }
    }

    /// Live rows of other owners' shared trees.
    private var rows: [String: NodeRow] = [:]
    public private(set) var entries: [SharedEntry] = []
    /// The last `board_access` answer per shared board.
    private var access: [String: BoardAccess] = [:]
    /// Members plus pending invites per own node with direct people (§1.9).
    public private(set) var ownedCounts: [String: Int] = [:]
    /// `shared_with_me()` has answered at least once.
    public private(set) var synced = false
    private var refreshing: Task<Void, Error>?
    private let deps: Deps

    private static let entriesKey = "sharedEntries"
    private static let accessKey = "sharedAccess"
    private static let countsKey = "ownedShareCounts"

    public init(_ deps: Deps) {
        self.deps = deps
    }

    public func load() async {
        for (_, row) in await deps.db.all(NodeRow.self, .shared) { rows[row.id] = row }
        entries = await deps.db.get([SharedEntry].self, .meta, SharedStore.entriesKey) ?? []
        access = await deps.db.get([String: BoardAccess].self, .meta, SharedStore.accessKey) ?? [:]
        ownedCounts = await deps.db.get([String: Int].self, .meta, SharedStore.countsKey) ?? [:]
        synced = !entries.isEmpty
        markSetAside()
        deps.onChange()
    }

    // ── Reading ─────────────────────────────────────────────────────────

    /// Share roots never opened (the pink pill, §1.9).
    public var unopened: Int { entries.filter(\.isNew).count }

    public func entry(_ id: String) -> SharedEntry? { entries.first { $0.nodeId == id } }

    public func row(_ id: String) -> NodeRow? { rows[id] }

    /// Whether the node is someone else's that this device knows of.
    public func isShared(_ id: String) -> Bool { rows[id] != nil || entry(id) != nil }

    /// The share root `id` is reached through (itself, or the nearest folder above it with an entry).
    public func rootOf(_ id: String) -> String? {
        var at: String? = id
        var steps = 0
        while let current = at, steps < 64 {
            if entry(current) != nil { return current }
            at = rows[current]?.parent_id
            steps += 1
        }
        return nil
    }

    /// The effective role: the highest of the entries on the node and above it.
    public func role(_ id: String) -> ShareRole? {
        if let known = access[id]?.role { return known }
        var best: ShareRole?
        var at: String? = id
        var steps = 0
        while let current = at, steps < 64 {
            if let entry = entry(current) { best = max(best ?? entry.role, entry.role) }
            at = rows[current]?.parent_id
            steps += 1
        }
        return best
    }

    /// The node's owner: the account its tree belongs to.
    public func ownerOf(_ id: String) -> String? {
        rows[id]?.owner_id ?? access[id]?.owner?.userId ?? rootOf(id).flatMap { entry($0)?.ownerId }
    }

    /// The owner's display name, as the share root names it.
    public func ownerName(_ id: String) -> String? {
        access[id]?.owner?.displayName ?? rootOf(id).flatMap { entry($0)?.ownerName }
    }

    public func paused(_ id: String) -> Bool {
        if let known = access[id] { return known.state == .paused }
        return rootOf(id).flatMap { entry($0)?.paused } ?? false
    }

    /// Whether this device may change the node (a board's content, or rename,
    /// move and delete inside the tree): an editor while sharing is active.
    public func canEdit(_ id: String) -> Bool {
        guard let role = role(id) else { return false }
        return role.canEdit && !paused(id)
    }

    /// A shared board must be read-only on this device (viewer, paused, gone).
    public func isReadOnly(_ id: String) -> Bool {
        if let known = access[id] { return known.readOnly }
        return !canEdit(id)
    }

    public func lastAccess(_ id: String) -> BoardAccess? { access[id] }

    /// The items of a shared folder, as library items.
    public func children(_ folder: String) -> [LibraryItem] {
        rows.values.filter { $0.parent_id == folder && !$0.deleted }.sorted { $0.id < $1.id }.map(SharedStore.item)
    }

    /// Everything under a shared folder (not the folder itself), live rows only.
    public func below(_ id: String) -> [NodeRow] {
        var found: Set<String> = [id]
        var grew = true
        while grew {
            grew = false
            for row in rows.values where !row.deleted {
                if let parent = row.parent_id, found.contains(parent), !found.contains(row.id) {
                    found.insert(row.id)
                    grew = true
                }
            }
        }
        found.remove(id)
        return found.compactMap { rows[$0] }
    }

    /// The folders from the share root down to `folder` (breadcrumbs, §1.9).
    public func trail(_ folder: String) -> [LibraryItem] {
        var out: [LibraryItem] = []
        var at: String? = folder
        var steps = 0
        while let current = at, steps < 64 {
            if let row = rows[current] { out.insert(SharedStore.item(row), at: 0) } else if let entry = entry(current) {
                out.insert(LibraryItem(createdAt: parseTime(entry.sharedAt), id: entry.nodeId, kind: .folder, name: entry.title, parentId: nil, sortOrder: 0), at: 0)
            }
            if entry(current) != nil { break }
            at = rows[current]?.parent_id
            steps += 1
        }
        return out
    }

    public func get(_ id: String) -> LibraryItem? { rows[id].map(SharedStore.item) }

    static func item(_ row: NodeRow) -> LibraryItem {
        LibraryItem(
            createdAt: parseTime(row.created_at), id: row.id, kind: row.kind == .folder ? .folder : .canvas, name: row.name,
            parentId: row.parent_id, sortOrder: row.sort_order
        )
    }

    // ── Set-aside edits (§8.2) ──────────────────────────────────────────

    /// The board has saves the server refused because of sharing (a viewer,
    /// a paused share, or no access): they exist on this device only.
    public func hasSetAside(_ boardId: String) -> Bool {
        deps.outbox.failedEntries().contains { SharedStore.isShareRefusal($0, boardId) }
    }

    nonisolated static func isShareRefusal(_ entry: OutboxEntry, _ boardId: String? = nil) -> Bool {
        let board: String
        switch entry.op {
        case .patch(let id, _, _): board = id
        case .file(let id, _, _): board = id
        default: return false
        }
        if let boardId, board != boardId { return false }
        let message = entry.failed ?? ""
        return entry.code == "P0002" || (entry.code == "PT403" && (message.contains("board_view_only") || message.contains("sharing_paused")))
    }

    private func markSetAside() {
        for index in entries.indices {
            entries[index].setAside = entries[index].kind == .canvas
                ? hasSetAside(entries[index].nodeId)
                : below(entries[index].nodeId).contains { $0.kind == .canvas && hasSetAside($0.id) }
        }
    }

    public func outboxChanged() {
        let before = entries
        markSetAside()
        if before != entries { deps.onChange() }
    }

    // ── From the server ─────────────────────────────────────────────────

    /// Rows of other owners from the library's reload, with this device's
    /// unsent changes inside shared trees put back on top. Boards whose rows
    /// stopped coming back are dropped (unless they hold set-aside edits).
    public func ingest(_ server: [NodeRow]) async {
        var next: [String: NodeRow] = [:]
        for row in server where !row.deleted { next[row.id] = row }
        for op in deps.outbox.pendingOps() {
            switch op {
            case .nodeInsert(let row):
                if let owner = row.owner_id, owner != deps.userId, next[row.id] == nil { next[row.id] = row }
            case .nodeUpdate(let id, let patch):
                if let row = next[id] {
                    let applied = patch.applied(to: row)
                    next[id] = applied.deleted ? nil : applied
                }
            default: break
            }
        }
        var writes: [Write] = []
        for (id, old) in rows where next[id] == nil {
            writes.append(.delete(.shared, id))
            if old.kind == .canvas, !hasSetAside(id) {
                writes.append(deps.boards.dropWrite(id))
                access[id] = nil
            }
        }
        for (id, row) in next where rows[id] != row { writes.append(.put(.shared, id, row)) }
        rows = next
        try? await deps.db.write(writes)
        markSetAside()
        deps.onChange()
    }

    /// Read the share roots (and the owner's badge counts). Concurrent calls share one read.
    public func refresh() async throws {
        if let refreshing {
            try await refreshing.value
            return
        }
        let task = Task { @MainActor in
            defer { self.refreshing = nil }
            try await self.reload()
        }
        refreshing = task
        try await task.value
    }

    private func reload() async throws {
        let listed = try await deps.remote.sharedWithMe()
        let counts = (try? await deps.remote.ownedShareCounts()) ?? ownedCounts
        var next = listed
        for old in entries where !listed.contains(where: { $0.nodeId == old.nodeId }) {
            // No longer shared with this account (§8.1).
            let boards = canvasesOf(old)
            if boards.contains(where: hasSetAside) {
                var kept = old
                kept.gone = true
                next.append(kept)
            } else {
                await drop(old.nodeId, boards)
            }
        }
        entries = next
        ownedCounts = counts
        synced = true
        markSetAside()
        await persist()
        deps.onChange()
    }

    private func canvasesOf(_ entry: SharedEntry) -> [String] {
        entry.kind == .canvas ? [entry.nodeId] : below(entry.nodeId).filter { $0.kind == .canvas }.map(\.id)
    }

    private func persist() async {
        try? await deps.db.write([
            .put(.meta, SharedStore.entriesKey, entries), .put(.meta, SharedStore.accessKey, access),
            .put(.meta, SharedStore.countsKey, ownedCounts),
        ])
    }

    /// Forget a tree on this device: its rows, boards, their unsent changes and their access.
    private func drop(_ root: String, _ boards: [String]) async {
        let tree = [root] + below(root).map(\.id)
        var writes: [Write] = []
        for id in tree {
            if rows[id] != nil { writes.append(.delete(.shared, id)) }
            rows[id] = nil
            access[id] = nil
        }
        for id in Set(boards) { writes.append(deps.boards.dropWrite(id)) }
        let doomed = Set(boards)
        await deps.outbox.discardWhere { op in
            switch op {
            case .patch(let id, _, _), .file(let id, _, _): return doomed.contains(id)
            case .nodeInsert(let row): return tree.contains(row.id)
            case .nodeUpdate(let id, _): return tree.contains(id)
            default: return false
            }
        }
        try? await deps.db.write(writes)
    }

    // ── Access (§2.6, §8.1) ─────────────────────────────────────────────

    /// What `board_access` said of a shared board. `gone` drops it from the
    /// device (or keeps it as "Not saved" with set-aside edits). Answers
    /// whether it is editable now.
    @discardableResult
    public func setAccess(_ id: String, _ answer: BoardAccess) async -> Bool {
        if answer.state == .gone {
            await lost(id)
            return false
        }
        access[id] = answer
        if let index = entries.firstIndex(where: { $0.nodeId == answer.shareRoot || $0.nodeId == id }) {
            entries[index].state = answer.state == .paused ? "paused" : "ok"
            if let title = answer.title, entries[index].nodeId == id { entries[index].title = title }
        }
        await persist()
        deps.onChange()
        return !answer.readOnly
    }

    /// This account can no longer read the board (§8.1).
    public func lost(_ id: String) async {
        let root = rootOf(id) ?? id
        if hasSetAside(id) {
            access[id] = .gone
            if let index = entries.firstIndex(where: { $0.nodeId == root }) { entries[index].gone = true }
        } else {
            if root == id { entries.removeAll { $0.nodeId == id } }
            await drop(id, [id])
        }
        markSetAside()
        await persist()
        deps.onChange()
    }

    /// Leave a share root (`leave_node`) and forget it on this device.
    public func leave(_ id: String) async throws {
        try await deps.remote.leaveNode(id)
        let boards = entry(id).map(canvasesOf) ?? [id]
        entries.removeAll { $0.nodeId == id }
        await drop(id, boards)
        await persist()
        deps.onChange()
    }

    /// Throw away the set-aside edits of a "Not saved" card (§1.9, §8.1);
    /// a tree the account lost goes from the device with them.
    public func discardSetAside(_ id: String) async {
        let boards = entry(id).map(canvasesOf) ?? [id]
        let doomed = Set(boards)
        await deps.outbox.discardWhere(failed: true) { op in
            switch op {
            case .patch(let board, _, _), .file(let board, _, _): return doomed.contains(board)
            default: return false
            }
        }
        if entry(id)?.gone == true || access[id]?.state == .gone {
            entries.removeAll { $0.nodeId == id }
            await drop(id, boards)
        }
        markSetAside()
        await persist()
        deps.onChange()
    }

    /// The account opened the node (or something under it): the server
    /// records it (`mark_node_opened`, online only) and the card loses "New".
    public func opened(_ id: String) async {
        let now = isoString()
        if let root = rootOf(id), let index = entries.firstIndex(where: { $0.nodeId == root }) {
            if entries[index].openedAt == nil { entries[index].openedAt = now }
            entries[index].lastOpenedAt = now
            await persist()
            deps.onChange()
        }
        try? await deps.remote.markNodeOpened(id)
    }

    // ── An editor's changes inside a shared tree (§1.8, §2.14) ──────────

    private func commit(_ writes: [Write]) async {
        markSetAside()
        deps.onChange()
        try? await deps.db.write(writes)
        await deps.outbox.flush()
    }

    /// A new board or folder in a shared folder: the folder owner's (§2.3).
    @discardableResult
    public func create(_ kind: LibraryKind, _ name: String, in parent: String) async -> String? {
        guard canEdit(parent), let owner = ownerOf(parent) else { return nil }
        let id = createId()
        let now = isoString()
        let last = children(parent).reduce(0.0) { max($0, $1.sortOrder) }
        let row = NodeRow(
            created_at: now, deleted: false, id: id, kind: kind == .folder ? .folder : .canvas, name: name, parent_id: parent,
            sort_order: last + 1, updated_at: now, owner_id: owner
        )
        rows[id] = row
        await commit(
            [.put(.shared, id, row)] + (kind == .canvas ? [deps.boards.createWrite(id)] : []) + deps.outbox.queue([.nodeInsert(row: row)])
        )
        return id
    }

    /// Rename an item inside the tree (not the share root: §2.7).
    public func rename(_ id: String, _ name: String) async {
        guard var row = rows[id], entry(id) == nil, let parent = row.parent_id, canEdit(parent), name != row.name else { return }
        row.name = name
        row.updated_at = isoString()
        rows[id] = row
        await commit([.put(.shared, id, row)] + deps.outbox.queue([.nodeUpdate(id: id, patch: NodePatch(name: name))]))
    }

    /// Whether `id` may move into `target`: both in the same tree, below the
    /// share root, and not a folder into itself.
    public func canMove(_ id: String, into target: String) -> Bool {
        guard let row = rows[id], entry(id) == nil, row.parent_id != target, let parent = row.parent_id, canEdit(parent), canEdit(target)
        else { return false }
        guard rootOf(target) == rootOf(id), target != id else { return false }
        return !below(id).contains { $0.id == target }
    }

    public func move(_ id: String, into target: String) async {
        guard canMove(id, into: target), var row = rows[id] else { return }
        row.parent_id = target
        row.updated_at = isoString()
        rows[id] = row
        var patch = NodePatch()
        patch.parent_id = .some(target)
        await commit([.put(.shared, id, row)] + deps.outbox.queue([.nodeUpdate(id: id, patch: patch)]))
    }

    /// Delete inside the tree: to the owner's Recently deleted (§1.8), with
    /// everything in a folder marked deleted too.
    public func remove(_ id: String) async {
        guard let row = rows[id], entry(id) == nil, let parent = row.parent_id, canEdit(parent) else { return }
        var writes: [Write] = []
        for doomed in [row] + below(id) {
            rows[doomed.id] = nil
            writes.append(.delete(.shared, doomed.id))
            if doomed.kind == .canvas { writes.append(deps.boards.dropWrite(doomed.id)) }
            writes.append(contentsOf: deps.outbox.queue([.nodeUpdate(id: doomed.id, patch: NodePatch(deleted: true))]))
        }
        await commit(writes)
    }
}
