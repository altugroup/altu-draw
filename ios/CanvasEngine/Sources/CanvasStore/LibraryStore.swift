// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import Foundation

/// The library — folders and the boards in them — as rows of
/// `library_nodes` (supabase/README.md), kept on the device and changed
/// through the outbox, so it works offline.
/// Mirrors web/src/app/_lib/store/library.ts (`LibraryItem` and
/// `resolveParent` are in CanvasEngine/Library.swift).
///
/// - Ids are uuids made here, so a board can be created and opened before
///   the server has heard of it.
/// - Changes are per field (rename, move, reorder, delete); on the server the
///   last one to arrive wins.
/// - Deleting is a soft delete (`deleted = true`): the item is in the Trash
///   ("Recently deleted"), from where it can be restored for 30 days or
///   deleted for good at once. After 30 days it is purged — by the server's
///   daily job, and by any signed-in device as a fallback.
/// - Catching up is a full reload of the account's rows (the library is
///   small), with this device's unsent changes put back on top.

/// Something in the Trash: a deleted item whose folder (if any) is not itself deleted.
public struct TrashItem: Equatable, Sendable, Identifiable {
    /// When it was deleted (ms).
    public var deletedAt: Double
    public var id: String
    /// How many other items went with it (a folder's contents).
    public var inside: Int
    public var kind: LibraryKind
    public var name: String
}

/// How long a deleted board stays in the trash before it is purged.
public let TRASH_DAYS = 30
let DAY_MS = 24.0 * 60 * 60 * 1000
/// At most this many purges per reload; the rest wait for the next one.
private let PURGE_BATCH = 20

private func itemOf(_ row: NodeRow) -> LibraryItem {
    LibraryItem(
        createdAt: parseTime(row.created_at), id: row.id, kind: row.kind == .folder ? .folder : .canvas, name: row.name,
        parentId: row.parent_id, sortOrder: row.sort_order
    )
}

@MainActor
public final class LibraryStore {
    public struct Deps {
        public var boards: BoardStore
        public var db: DbQueue
        /// Whether the canvas is read-only on the free plan (it cannot be renamed).
        public var isReadOnly: (String) -> Bool
        public var onChange: () -> Void
        public var outbox: Outbox
        public var remote: Remote
        /// The account (collaboration §2.14): rows of other owners that the
        /// server returns — someone else's shared trees — are handed to
        /// `onForeignRows` and never become part of this library. Nil: no split.
        public var userId: String?
        public var onForeignRows: ([NodeRow]) async -> Void

        public init(
            boards: BoardStore, db: DbQueue, isReadOnly: @escaping (String) -> Bool = { _ in false }, onChange: @escaping () -> Void,
            outbox: Outbox, remote: Remote, userId: String? = nil, onForeignRows: @escaping ([NodeRow]) async -> Void = { _ in }
        ) {
            self.userId = userId
            self.onForeignRows = onForeignRows
            self.boards = boards
            self.db = db
            self.isReadOnly = isReadOnly
            self.onChange = onChange
            self.outbox = outbox
            self.remote = remote
        }
    }

    /// Every row this device knows, deleted ones included.
    private var rows: [String: NodeRow] = [:]
    private var itemsCache: [LibraryItem] = []
    private var trashCache: [TrashItem] = []
    private var refreshing: Task<Void, Error>?
    /// The library has been loaded from the server at least once, ever.
    public private(set) var synced = false
    public var trashDays = TRASH_DAYS
    /// The last local write, for tests and for sign-out to wait on.
    public private(set) var lastCommit: Task<Void, Never>?

    private var deps: Deps

    public init(_ deps: Deps) {
        self.deps = deps
    }

    public func load() async {
        for (_, row) in await deps.db.all(NodeRow.self, .nodes) { rows[row.id] = row }
        synced = await deps.db.get(Bool.self, .meta, "librarySynced") == true
        publish()
    }

    private func publish() {
        let ordered = rows.values.sorted { $0.id < $1.id }
        itemsCache = ordered.filter { !$0.deleted }.map(itemOf)
        trashCache = ordered
            .filter { $0.deleted && rows[$0.parent_id ?? ""]?.deleted != true }
            .map {
                TrashItem(
                    deletedAt: parseTime($0.deleted_at ?? $0.updated_at), id: $0.id, inside: below($0.id).count - 1,
                    kind: $0.kind == .folder ? .folder : .canvas, name: $0.name
                )
            }
            .sorted { $0.deletedAt != $1.deletedAt ? $0.deletedAt > $1.deletedAt : $0.id < $1.id }
        deps.onChange()
    }

    /// `id` and everything under it, deleted or not.
    private func below(_ id: String) -> Set<String> {
        var found: Set<String> = [id]
        var grew = true
        while grew {
            grew = false
            for row in rows.values {
                if let parent = row.parent_id, found.contains(parent), !found.contains(row.id) {
                    found.insert(row.id)
                    grew = true
                }
            }
        }
        return found
    }

    /// Every row this device knows, the Trash included (for the account export).
    public func allRows() -> [NodeRow] { rows.values.sorted { $0.id < $1.id } }

    /// The Trash, newest first.
    public func getTrash() -> [TrashItem] { trashCache }

    /// How many boards are not in the Trash (what a plan limit counts).
    public func liveCanvases() -> Int { itemsCache.filter { $0.kind == .canvas }.count }

    /// How many boards restoring `id` would bring back.
    public func canvasesIn(_ id: String) -> Int {
        below(id).filter { rows[$0]?.kind == .canvas && rows[$0]?.deleted == true }.count
    }

    /// Every live folder and board.
    public func getItems() -> [LibraryItem] { itemsCache }

    public func get(_ id: String) -> LibraryItem? {
        guard let row = rows[id], !row.deleted else { return nil }
        return itemOf(row)
    }

    public func isDeleted(_ id: String) -> Bool { rows[id]?.deleted == true }

    private func commit(_ writes: [Write]) {
        publish()
        let db = deps.db
        let outbox = deps.outbox
        lastCommit = Task { @MainActor in
            do {
                try await db.write(writes)
                await outbox.flush()
            } catch {
                NSLog("Altu Draw: saving the library failed: \(error)")
            }
        }
    }

    /// Create a folder or board and return its id. **The single place a
    /// board is created** — a plan limit or paywall check belongs here.
    ///
    /// `content` gives a new board its content instead of an empty one (a
    /// copy, collaboration §3.3): the local write of its board and the ops
    /// that send it after the node (its files, then its patch).
    @discardableResult
    public func create(
        _ kind: LibraryKind, _ name: String, _ parentId: String?, background: BoardBackground? = nil,
        content: ((String) -> (write: Write, ops: [OutboxOp]))? = nil
    ) -> String {
        let id = createId()
        let now = isoString()
        let last = itemsCache.reduce(0.0) { max($0, $1.sortOrder) }
        let row = NodeRow(
            created_at: now, deleted: false, id: id, kind: kind == .folder ? .folder : .canvas, name: name, parent_id: parentId,
            sort_order: last + 1, updated_at: now, owner_id: deps.userId
        )
        rows[id] = row
        if kind == .canvas, let content {
            let seeded = content(id)
            commit([.put(.nodes, id, row), seeded.write] + deps.outbox.queue([.nodeInsert(row: row)] + seeded.ops))
            return id
        }
        let backgroundOps = kind == .canvas ? background.map { [deps.boards.backgroundPatch(id, $0)] } ?? [] : []
        commit(
            [.put(.nodes, id, row)] + (kind == .canvas ? [deps.boards.createWrite(id, background)] : [])
                + deps.outbox.queue([.nodeInsert(row: row)] + backgroundOps)
        )
        return id
    }

    /// Rename, move or reorder. `parentId: .some(nil)` moves to the top level.
    public func update(_ id: String, name: String? = nil, parentId: String?? = nil, sortOrder: Double? = nil) {
        guard let row = rows[id], !row.deleted else { return }
        var patch = NodePatch()
        let locked = row.kind == .canvas && deps.isReadOnly(id)
        if let name, name != row.name, !locked { patch.name = name }
        if let parentId, parentId != row.parent_id { patch.parent_id = parentId }
        if let sortOrder, sortOrder != row.sort_order { patch.sort_order = sortOrder }
        if patch.isEmpty { return }
        var next = patch.applied(to: row)
        next.updated_at = isoString()
        rows[id] = next
        commit([.put(.nodes, id, next)] + deps.outbox.queue([.nodeUpdate(id: id, patch: patch)]))
    }

    /// Move a board, or a folder with everything inside it, to the trash.
    public func remove(_ id: String) {
        removeMany([id])
    }

    /// Move several items — each with everything inside it — to the trash as
    /// one change: one local write, queued together in the outbox (spec §17.2
    /// "Selecting several"). Returns every id it marked deleted, for `undoRemove`.
    @discardableResult
    public func removeMany(_ ids: [String]) -> [String] {
        var writes: [Write] = []
        var changed: [String] = []
        let now = isoString()
        for id in ids {
            for doomedId in below(id).sorted() {
                guard var row = rows[doomedId], !row.deleted else { continue }
                row.deleted = true
                row.deleted_at = now
                row.updated_at = now
                rows[doomedId] = row
                changed.append(doomedId)
                writes.append(.put(.nodes, doomedId, row))
                if row.kind == .canvas { writes.append(deps.boards.dropWrite(doomedId)) }
                writes.append(contentsOf: deps.outbox.queue([.nodeUpdate(id: doomedId, patch: NodePatch(deleted: true))]))
            }
        }
        if !writes.isEmpty { commit(writes) }
        return changed
    }

    /// Undo of `removeMany`: exactly the items it deleted come back (not what
    /// was in the Trash before), as one change. An item whose folder is gone
    /// comes back at the top level, as with Restore. The caller checks the
    /// plan first (`canvasesAmong`): it is a restore.
    public func undoRemove(_ ids: [String]) {
        var writes: [Write] = []
        let now = isoString()
        let back = Set(ids)
        for id in ids {
            guard var row = rows[id], row.deleted else { continue }
            let parent = row.parent_id.flatMap { rows[$0] }
            let orphaned = row.parent_id != nil && (parent == nil || (parent?.deleted == true && !back.contains(parent!.id)))
            var patch = NodePatch(deleted: false)
            if orphaned { patch.parent_id = .some(nil) }
            row = patch.applied(to: row)
            row.deleted_at = nil
            row.updated_at = now
            rows[id] = row
            writes.append(.put(.nodes, id, row))
            writes.append(contentsOf: deps.outbox.queue([.nodeUpdate(id: id, patch: patch)]))
        }
        if !writes.isEmpty { commit(writes) }
    }

    /// How many of these ids are boards in the Trash (what undoing a delete would bring back).
    public func canvasesAmong(_ ids: [String]) -> Int {
        ids.filter { rows[$0]?.kind == .canvas && rows[$0]?.deleted == true }.count
    }

    /// Move several items into `target` (a folder, or nil for the top level)
    /// as one change. Returns how many moved, or nil when the move is refused
    /// (a folder into itself or below it): nothing changes then.
    @discardableResult
    public func moveMany(_ ids: [String], into target: String?) -> Int? {
        guard let plan = movePlan(ids, target, itemsCache) else { return nil }
        var writes: [Write] = []
        let now = isoString()
        for id in plan {
            guard var row = rows[id], !row.deleted, row.parent_id != target else { continue }
            var patch = NodePatch()
            patch.parent_id = .some(target)
            row = patch.applied(to: row)
            row.updated_at = now
            rows[id] = row
            writes.append(.put(.nodes, id, row))
            writes.append(contentsOf: deps.outbox.queue([.nodeUpdate(id: id, patch: patch)]))
        }
        if !writes.isEmpty { commit(writes) }
        return plan.count
    }

    /// Take an item out of the Trash, with everything that was deleted inside
    /// it. If the folder it sat in is gone, it comes back at the top level.
    /// The boards are fetched again when they are next opened or shown.
    public func restore(_ id: String) {
        guard let root = rows[id], root.deleted else { return }
        var writes: [Write] = []
        let now = isoString()
        let parent = root.parent_id.flatMap { rows[$0] }
        let orphaned = root.parent_id != nil && (parent == nil || parent?.deleted == true)
        for member in below(id).sorted() {
            guard var row = rows[member], row.deleted else { continue }
            var patch = NodePatch(deleted: false)
            if member == id && orphaned { patch.parent_id = .some(nil) }
            row = patch.applied(to: row)
            row.deleted_at = nil
            row.updated_at = now
            rows[member] = row
            writes.append(.put(.nodes, member, row))
            writes.append(contentsOf: deps.outbox.queue([.nodeUpdate(id: member, patch: patch)]))
        }
        if !writes.isEmpty { commit(writes) }
    }

    /// The server refused a restore (a plan limit): the item is in the Trash again.
    public func undoRestore(_ id: String) {
        guard var row = rows[id], !row.deleted else { return }
        row.deleted = true
        row.deleted_at = row.updated_at
        rows[id] = row
        commit([.put(.nodes, id, row)])
    }

    /// Delete something in the Trash for good, now: on this device at once,
    /// and on the server through the outbox — each board's files that nothing
    /// else uses, then its row; folders after what was in them.
    public func purgeNow(_ id: String) {
        guard let root = rows[id], root.deleted else { return }
        let members = below(id).sorted().compactMap { rows[$0] }
        var writes: [Write] = []
        func depth(_ row: NodeRow) -> Int {
            var steps = 0
            var at = row.parent_id
            while let current = at, steps < 64 {
                steps += 1
                at = rows[current]?.parent_id
            }
            return steps
        }
        // Boards first, then folders from the deepest up.
        let ordered = members.filter { $0.kind == .canvas } + members.filter { $0.kind == .folder }.sorted { depth($0) > depth($1) }
        for row in ordered {
            writes.append(.delete(.nodes, row.id))
            if row.kind == .canvas { writes.append(deps.boards.dropWrite(row.id)) }
            writes.append(contentsOf: deps.outbox.queue([.nodePurge(id: row.id, kind: row.kind)]))
        }
        for row in members { rows[row.id] = nil }
        commit(writes)
    }

    /// Delete everything in the Trash for good.
    public func emptyTrash() {
        for item in trashCache { purgeNow(item.id) }
    }

    /// Reload the library from the server. Concurrent calls share one reload.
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

    /// Whether a row is this account's own (rows from before sharing carry no owner).
    private func isOwnRow(_ row: NodeRow) -> Bool {
        guard let userId = deps.userId, let owner = row.owner_id else { return true }
        return owner == userId
    }

    private func reload() async throws {
        let all = try await deps.remote.listNodes()
        // Someone else's shared trees come back too (RLS): they are kept
        // apart, in the Shared with me store (collaboration §2.14).
        let server = all.filter(isOwnRow)
        await deps.onForeignRows(all.filter { !isOwnRow($0) })
        var next: [String: NodeRow] = [:]
        for row in server { next[row.id] = row }
        // This device's unsent changes, put back on top of what the server has.
        for op in deps.outbox.pendingOps() {
            switch op {
            case .nodeInsert(let row): if next[row.id] == nil, isOwnRow(row) { next[row.id] = row }
            case .nodeUpdate(let id, let patch): if let row = next[id] { next[id] = patch.applied(to: row) }
            case .nodePurge(let id, _): next[id] = nil
            default: break
            }
        }
        var writes: [Write] = [.put(.meta, "librarySynced", true)]
        for (id, row) in next {
            let old = rows[id]
            if old != row { writes.append(.put(.nodes, id, row)) }
            // Deleted on another device: this device's copy of the board goes too.
            if row.kind == .canvas, row.deleted, let old, !old.deleted { writes.append(deps.boards.dropWrite(id)) }
        }
        for (id, old) in rows where next[id] == nil {
            writes.append(.delete(.nodes, id))
            if old.kind == .canvas { writes.append(deps.boards.dropWrite(id)) }
        }
        rows = next
        synced = true
        publish()
        try await deps.db.write(writes)
        let remote = deps.remote
        let days = trashDays
        Task { try? await LibraryStore.purge(remote, server, trashDays: days) }
    }

    /// Empty the trash of what has been in it for `trashDays`: a board's
    /// files that nothing else uses are deleted from Storage, then its row
    /// (which takes the board, its patches and its file rows with it). A
    /// folder goes once nothing is left inside it.
    public nonisolated static func purge(_ remote: Remote, _ rows: [NodeRow], trashDays: Int = TRASH_DAYS, now: Double = nowMs()) async throws {
        let cutoff = now - Double(trashDays) * DAY_MS
        let old = rows.filter { $0.deleted && parseTime($0.deleted_at ?? $0.updated_at) <= cutoff }
        var done = 0
        for row in old {
            if done >= PURGE_BATCH { return }
            if row.kind == .folder && rows.contains(where: { $0.parent_id == row.id }) { continue }
            if row.kind == .canvas {
                let unused = try await remote.unusedBoardFiles(row.id, [])
                try await remote.removeFiles(unused.map(\.path))
            }
            try await remote.deleteNode(row.id)
            done += 1
        }
    }
}
