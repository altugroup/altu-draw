// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import Foundation

/// Boards on Supabase (docs/PLAN.md §5 "How data moves").
/// Mirrors web/src/app/_lib/store/boards.ts.
///
/// - **Open:** the device's copy is shown at once; then one `board_changes`
///   call fetches the snapshot and patches after the last seq this device has
///   seen, and they are merged per item, last writer wins. A board this
///   device has never held is fetched first.
/// - **Save:** every history step is folded into the replica; the changed
///   records go to the device's copy after 0.4 s of quiet and to the outbox as
///   one patch after 1.5 s — at once when the app leaves the foreground or
///   the board is left.
/// - **Change checks:** on open, when the app comes back, and every 30 s
///   while a board is open and visible (the caller's timer, `check`).
/// - **Compaction:** past 100 patches or 64 KiB of them, the whole board is
///   read from the server, merged, and written back as the new snapshot.
///
/// Every read and write of one board goes through a queue, so a merge and a
/// save can never interleave.
public let LOCAL_SAVE_MS = 400.0
public let UPLOAD_MS = 1500.0
public let COMPACT_PATCHES = 100
public let COMPACT_BYTES = 64 * 1024
/// A board in the library is looked at again at most this often.
public let BACKGROUND_CHECK_MS = 30_000.0

/// A board as this device keeps it (`boards` in the local database).
public struct BoardRow: Codable, Equatable, Sendable {
    /// The replica's Lamport clock.
    public var clock = 0
    /// Ids changed on this device that are not in an outbox patch yet.
    public var dirty: [String] = []
    /// Size of the server's patches after its snapshot, as far as seen.
    public var patchBytes = 0
    /// Every server patch up to this seq is merged into `state`.
    public var seq = 0
    /// The seq of the server's snapshot, as last seen.
    public var snapshotSeq = 0
    /// Everything this device knows of the board — the server's records and
    /// its own unsent changes — as a snapshot message in canonical form.
    public var state: Data

    public init(state: Data) {
        self.state = state
    }
}

public struct ActiveBoardHandlers {
    /// Fold won records into the live board (`current`) and each undo step.
    public var applyRemote: (_ apply: (Board, Bool) -> Board) -> Void
    public var getBoard: () -> Board

    public init(applyRemote: @escaping (_ apply: (Board, Bool) -> Board) -> Void, getBoard: @escaping () -> Board) {
        self.applyRemote = applyRemote
        self.getBoard = getBoard
    }
}

/// The board cannot be opened: why, in words for the page.
public struct BoardUnavailable: Error, Equatable, LocalizedError {
    public enum Reason: String, Sendable {
        case offline, update, error
    }

    public var reason: Reason
    public var message: String

    public var errorDescription: String? { message }
}

private let EMPTY_STATE = Data((try? encodeSnapshot(RecordSet())) ?? [])

public func emptyBoardRow() -> BoardRow { BoardRow(state: EMPTY_STATE) }

private func liveImage(_ record: BoardRecord) -> BoardImage? {
    if case .live(let live) = record, case .image(let image, _) = live.item { return image }
    return nil
}

private func liveImageHashes<S: Sequence>(_ records: S) -> Set<String> where S.Element == BoardRecord {
    Set(records.compactMap { liveImage($0)?.file.hash })
}

@MainActor
public final class BoardStore {
    /// How long the open board waits before sending its patch: UPLOAD_MS,
    /// or LIVE_UPLOAD_MS while others are on its channel (collaboration §4.5).
    public var uploadDelay: ((String) -> Double)?
    /// Records were merged into a board: its id and the records' ids, won or
    /// not, just before the won ones reach the open board (collaboration
    /// §6.3: a ghost goes in the turn its stroke appears).
    public var onMerged: ((String, Set<String>) -> Void)?

    public struct Deps {
        public var db: DbQueue
        public var device: String
        public var files: AccountFiles
        /// Whether the canvas was deleted in the library (nothing is saved then).
        public var isDeleted: (String) -> Bool
        /// Whether the canvas is read-only on the free plan (the server refuses writes).
        public var isReadOnly: (String) -> Bool
        public var outbox: Outbox
        public var remote: Remote
        /// Whether the board is the account's own (collaboration §2.8: a
        /// member's device compacts a shared board but leaves its files to the owner).
        public var isOwn: (String) -> Bool

        public init(
            db: DbQueue, device: String, files: AccountFiles, isDeleted: @escaping (String) -> Bool,
            isReadOnly: @escaping (String) -> Bool = { _ in false }, outbox: Outbox, remote: Remote,
            isOwn: @escaping (String) -> Bool = { _ in true }
        ) {
            self.isOwn = isOwn
            self.db = db
            self.device = device
            self.files = files
            self.isDeleted = isDeleted
            self.isReadOnly = isReadOnly
            self.outbox = outbox
            self.remote = remote
        }
    }

    final class Session {
        /// Image files to make sure of with the next save: hash → extension.
        var fileChecks: [String: String] = [:]
        var handlers: ActiveBoardHandlers?
        let id: String
        /// Ids of the images on the board, to tell a new one from a moved one.
        var images: Set<String> = []
        var localTimer: Task<Void, Never>?
        /// Changed records not yet in an outbox patch, by id.
        var pending: [String: BoardRecord] = [:]
        /// Records won before the page was ready to take them.
        var queued: [BoardRecord] = []
        var replica: BoardReplica?
        var row: BoardRow?
        var uploadTimer: Task<Void, Never>?

        init(id: String) {
            self.id = id
        }
    }

    private var active: Session?
    private var queues: [String: (token: Int, task: Task<Void, Never>)] = [:]
    private var queueToken = 0
    private var compacting: Set<String> = []
    private var checkedAt: [String: Double] = [:]
    private var listeners: [Int: () -> Void] = [:]
    private var nextListener = 0
    private var commentListeners: [Int: () -> Void] = [:]
    /// Bumped whenever a board's stored copy changes (thumbnails re-read).
    public private(set) var version = 0

    private let deps: Deps

    public init(_ deps: Deps) {
        self.deps = deps
    }

    public func subscribe(_ listener: @escaping () -> Void) -> () -> Void {
        nextListener += 1
        let id = nextListener
        listeners[id] = listener
        return { [weak self] in self?.listeners[id] = nil }
    }

    private func changed() {
        version += 1
        for listener in listeners.values { listener() }
    }

    @discardableResult
    private func enqueue<T>(_ id: String, _ task: @escaping @MainActor () async throws -> T) -> Task<T, Error> {
        let previous = queues[id]?.task
        let next = Task { @MainActor () throws -> T in
            await previous?.value
            return try await task()
        }
        queueToken += 1
        let token = queueToken
        let settled = Task { @MainActor [weak self] in
            _ = try? await next.value
            if self?.queues[id]?.token == token { self?.queues[id] = nil }
        }
        queues[id] = (token, settled)
        return next
    }

    /// Returns when nothing is queued for the board any more.
    public func idle(_ id: String) async {
        while let waiting = queues[id] { await waiting.task.value }
    }

    // ── Local rows ──────────────────────────────────────────────────────

    /// The local write that gives a new canvas its (empty) board.
    /// The local write that gives a new canvas its board: empty, or with a
    /// background (spec §13: a new board starts with the device's last
    /// background; `backgroundPatch` sends it).
    public func createWrite(_ id: String, _ background: BoardBackground? = nil) -> Write {
        guard let background else { return .put(.boards, id, emptyBoardRow()) }
        var row = emptyBoardRow()
        row.clock = 1
        row.state = Data((try? encodeSnapshot(backgroundSet(background))) ?? [])
        return .put(.boards, id, row)
    }

    /// The new board's background as the patch that sends it (after the canvas's node).
    public func backgroundPatch(_ id: String, _ background: BoardBackground) -> OutboxOp {
        .patch(boardId: id, body: Data((try? encodePatch(backgroundSet(background))) ?? []), patchId: createId())
    }

    /// A new board's only record: its background, written by this device at clock 1.
    private func backgroundSet(_ background: BoardBackground) -> RecordSet {
        RecordSet(records: [LiveRecord(.background(background), c: 1, oc: 1, op: deps.device, p: deps.device)])
    }

    /// The local write that drops a deleted canvas's board.
    public func dropWrite(_ id: String) -> Write {
        if let active, active.id == id {
            cancelTimers(active)
            // Nothing of it is written again (a shared board this account lost, §8.1).
            active.row = nil
            active.pending = [:]
        }
        return .delete(.boards, id)
    }

    private func restore(_ row: BoardRow) throws -> BoardReplica {
        BoardReplica.restore(deps.device, try decodeSnapshot([UInt8](row.state)), row.clock)
    }

    /// The board as stored on this device, for a thumbnail; nil if absent.
    public func stored(_ id: String) async -> Board? {
        guard let row = await deps.db.get(BoardRow.self, .boards, id) else { return nil }
        return try? restore(row).board()
    }

    private func mark(_ row: BoardRow, _ replica: BoardReplica) -> String { "\(row.seq)/\(row.snapshotSeq)/\(replica.clock)" }

    /// Run `work` on a board's replica and row — the open board's own, or ones
    /// read from the device — and store the result. Inside the board's queue.
    /// `work` gets the row to change and answers the row as it now is.
    private func withBoard<T>(
        _ id: String, _ work: @escaping @MainActor (BoardReplica, inout BoardRow, Session?) async throws -> T
    ) -> Task<T, Error> {
        enqueue(id) { [self] in
            if let session = active, session.id == id, let replica = session.replica, var row = session.row {
                let before = mark(row, replica)
                defer { if active === session || session.row != nil { session.row = row } }
                let result = try await work(replica, &row, session)
                session.row = row
                if before != mark(row, replica), active === session { await writeRow(session) }
                return result
            }
            let stored = await deps.db.get(BoardRow.self, .boards, id)
            var row = stored ?? emptyBoardRow()
            let replica = try restore(row)
            let before = mark(row, replica)
            let result = try await work(replica, &row, nil)
            if !deps.isDeleted(id), before != mark(row, replica) {
                row.state = Data(try encodeSnapshot(replica.toRecordSet()))
                row.clock = replica.clock
                try await deps.db.write([.put(.boards, id, row)])
                changed()
            }
            return result
        }
    }

    /// Store the open board's row as it stands (inside the queue).
    private func writeRow(_ session: Session, _ extra: [Write] = []) async {
        guard let replica = session.replica, var row = session.row, !deps.isDeleted(session.id) else { return }
        do {
            row.state = Data(try encodeSnapshot(replica.toRecordSet()))
        } catch {
            NSLog("Altu Draw: the board could not be encoded: \(error)")
            return
        }
        row.clock = replica.clock
        row.dirty = Array(session.pending.keys)
        session.row = row
        try? await deps.db.write([.put(.boards, session.id, row)] + extra)
        changed()
    }

    // ── Catching up with the server ─────────────────────────────────────

    /// A change's records. A message from a newer format version stops
    /// everything (the app must be updated, and nothing may be written over
    /// it); a damaged patch is skipped, so one bad save cannot lock the board.
    private func decode(_ change: Change) throws -> RecordSet {
        do {
            return change.kind == .snapshot ? try unpackSnapshot(change.body) : try unpackPatch(change.body)
        } catch {
            if let codec = error as? CodecError, codec.code == .version {
                throw BoardUnavailable(reason: .update, message: "This board was saved by a newer version of Altu Draw. Update to open it.")
            }
            if change.kind == .patch {
                NSLog("Altu Draw: a saved change could not be read and is skipped (seq \(change.seq)): \(error)")
                return RecordSet()
            }
            throw error
        }
    }

    /// One change check: fetch what is new and merge it. Returns what won.
    private func catchUp(_ id: String, _ replica: BoardReplica, _ row: inout BoardRow) async throws -> [BoardRecord] {
        let changes = try await deps.remote.boardChanges(id, row.seq)
        checkedAt[id] = nowMs()
        var won: [BoardRecord] = []
        var ids = Set<String>()
        defer { if !ids.isEmpty { onMerged?(id, ids) } }
        for change in changes {
            let set = try decode(change)
            let records = recordsOf(set)
            for record in records { ids.insert(record.id) }
            won.append(contentsOf: replica.merge(records))
            if change.kind == .snapshot {
                row.snapshotSeq = max(row.snapshotSeq, change.seq)
                row.patchBytes = 0
            } else {
                row.patchBytes += change.body.count
            }
            row.seq = max(row.seq, change.seq)
        }
        return won
    }

    private func deliver(_ session: Session?, _ won: [BoardRecord]) {
        guard let session, !won.isEmpty, let replica = session.replica else { return }
        if won.contains(where: { record in
            if case .live(let live) = record, case .comment = live.item { return true }
            return isTombstone(record)
        }) { commentsChanged() }
        for record in won {
            // A change of ours that lost is not worth sending any more.
            session.pending[record.id] = nil
            if isTombstone(record) { session.images.remove(record.id) } else if liveImage(record) != nil { session.images.insert(record.id) }
        }
        if let handlers = session.handlers {
            handlers.applyRemote { board, current in replica.applyTo(board, won, current) }
        } else {
            session.queued.append(contentsOf: won)
        }
    }

    /// Ask the server for changes to a board (the open one, or one in the
    /// library) and merge them. Then compact if the board has grown past the
    /// limits. Network problems are the caller's to ignore.
    public func check(_ id: String) async throws {
        try await withBoard(id) { [self] replica, row, session in
            deliver(session, try await catchUp(id, replica, &row))
        }.value
        await maybeCompact(id)
    }

    /// Background catch-up for boards shown in the library, one at a time.
    public func refresh(_ ids: [String]) async {
        for id in ids {
            if active?.id == id || deps.isDeleted(id) { continue }
            if nowMs() - (checkedAt[id] ?? 0) < BACKGROUND_CHECK_MS { continue }
            do {
                try await check(id)
            } catch {
                if let remote = error as? RemoteError, remote.failure != .rejected { return }
            }
        }
    }

    /// The outbox sent one of this device's patches; the server numbered it.
    /// Answers whether it was stored just now (newer than anything merged),
    /// not a retry answered with an older seq: only those are broadcast
    /// (collaboration §4.3).
    @discardableResult
    public func patchSent(_ id: String, _ seq: Int, _ size: Int) async -> Bool {
        let fresh = (try? await withBoard(id) { [self] replica, row, session -> Bool in
            let fresh = seq > row.seq
            if seq == row.seq + 1 {
                row.seq = seq
                row.patchBytes += size
            } else if seq > row.seq {
                // Another device saved in between: fetch what this one has missed.
                deliver(session, try await catchUp(id, replica, &row))
            }
            return fresh
        }.value) ?? false
        await maybeCompact(id)
        return fresh
    }

    // ── Pushed sync (collaboration §4.4) ────────────────────────────────

    /// A `patch` broadcast from another device: merged when it is the next
    /// seq and its body decodes, else the caller catches up (after
    /// GAP_WAIT_MS). `body` is the patch as stored (deflated or not).
    public func receivePatch(_ id: String, seq: Int, body: [UInt8]?) async -> PatchDecision {
        (try? await withBoard(id) { [self] replica, row, session -> PatchDecision in
            var set: RecordSet?
            if let body, seq == row.seq + 1 { set = try? unpackPatch(body) }
            let decision = patchDecision(seq: seq, rowSeq: row.seq, hasBody: body != nil, decodes: set != nil)
            if decision == .merge, let set, let body {
                let records = recordsOf(set)
                onMerged?(id, Set(records.map(\.id)))
                deliver(session, replica.merge(records))
                row.seq = seq
                row.patchBytes += body.count
            }
            return decision
        }.value) ?? .catchUp
    }

    /// The highest seq merged into the board on this device.
    public func mergedSeq(_ id: String) async -> Int {
        if let active, active.id == id, let row = active.row { return row.seq }
        return await deps.db.get(BoardRow.self, .boards, id)?.seq ?? 0
    }

    /// Whether another device has written the item since this one did
    /// (collaboration §5.2): the open board's record of it has another `p`.
    public func isForeign(_ id: String, _ itemId: String) -> Bool {
        guard let active, active.id == id, let record = active.replica?.records[itemId] else { return false }
        return record.p != deps.device
    }

    /// A new board holding a copy of `board` as fresh items (collaboration
    /// §3.3): new item ids, stamps from this device from clock 1 in paint
    /// order, the background copied. The local write and the patch that sends it.
    public func copyWrite(_ id: String, _ board: Board, newId: () -> String = createItemId) -> (write: Write, op: OutboxOp?) {
        var copy = board
        for index in copy.strokes.indices { copy.strokes[index].id = newId() }
        for index in copy.texts.indices { copy.texts[index].id = newId() }
        for index in copy.images.indices { copy.images[index].id = newId() }
        let replica = BoardReplica(deps.device)
        _ = replica.commit(copy)
        var row = emptyBoardRow()
        let set = replica.toRecordSet()
        guard let state = try? encodeSnapshot(set), let patch = try? encodePatch(set) else { return (.put(.boards, id, row), nil) }
        row.clock = replica.clock
        row.state = Data(state)
        let empty = set.records.isEmpty && set.tombstones.isEmpty
        return (.put(.boards, id, row), empty ? nil : .patch(boardId: id, body: Data(patch), patchId: createId()))
    }

    // ── Compaction ──────────────────────────────────────────────────────

    private func maybeCompact(_ id: String) async {
        let row: BoardRow?
        if let active, active.id == id { row = active.row } else { row = await deps.db.get(BoardRow.self, .boards, id) }
        guard let row, !compacting.contains(id), !deps.isReadOnly(id) else { return }
        if row.seq - row.snapshotSeq < COMPACT_PATCHES && row.patchBytes < COMPACT_BYTES { return }
        compacting.insert(id)
        defer { compacting.remove(id) }
        do {
            _ = try await compact(id)
        } catch {
            if !(error is RemoteError) { NSLog("Altu Draw: compaction failed: \(error)") }
        }
    }

    /// Write a new snapshot: the server's whole board — its snapshot and every
    /// patch — merged. Read fresh from the server rather than taken from this
    /// device's copy, so the snapshot holds exactly the patches up to its seq
    /// and nothing that is still waiting in this device's outbox.
    ///
    /// `compact_board` answers false when another device got there first;
    /// either way the board on the server is at least at that seq.
    @discardableResult
    public func compact(_ id: String) async throws -> Bool {
        let changes = try await deps.remote.boardChanges(id, 0)
        if changes.isEmpty { return false }
        var snapshot: RecordSet?
        var patches: [RecordSet] = []
        var seq = 0
        for change in changes {
            let set = try decode(change)
            if change.kind == .snapshot { snapshot = set } else { patches.append(set) }
            seq = max(seq, change.seq)
        }
        let merged = mergeAll(snapshot, patches)
        // No patches: another device has just compacted; only take note of it.
        var written = false
        if !patches.isEmpty { written = try await deps.remote.compactBoard(id, try packSnapshot(merged), seq) }

        let top = seq
        let keep = try await withBoard(id) { [self] replica, row, session -> Set<String> in
            // The whole board was just read: this device has caught up to `seq`.
            deliver(session, replica.merge(recordsOf(merged)))
            row.seq = max(row.seq, top)
            row.snapshotSeq = max(row.snapshotSeq, top)
            row.patchBytes = 0
            return liveImageHashes(recordsOf(merged)).union(liveImageHashes(replica.records.values))
        }.value
        if written, deps.isOwn(id) { try? await deps.files.cleanupBoard(id, Array(keep)) }
        return written
    }

    /// The whole board for the account export: caught up with the server when
    /// it can be reached, as a snapshot message in canonical form (what
    /// spec/board-format.md calls a board file) and as the board itself. Works
    /// for a canvas in the Trash too. Throws only when this device has no copy
    /// and the server cannot be reached.
    public func exportState(_ id: String) async throws -> (board: Board, bytes: [UInt8]) {
        try await withBoard(id) { [self] replica, row, session in
            var known = session != nil
            if !known { known = await deps.db.has(.boards, id) }
            do {
                deliver(session, try await catchUp(id, replica, &row))
            } catch {
                guard known, let remote = error as? RemoteError, remote.failure != .rejected else { throw error }
            }
            return (replica.board(), try encodeSnapshot(replica.toRecordSet()))
        }.value
    }

    // ── The open board ──────────────────────────────────────────────────

    /// Open a canvas for editing. `board` gives the board to show: the
    /// device's copy, or — for a board this device has never held — what the
    /// server has.
    public func open(_ id: String) -> (board: Task<Board, Error>, release: () -> Void) {
        if let active { release(active) }
        let session = Session(id: id)
        active = session
        let board = enqueue(id) { [self] () throws -> Board in
            let stored = await deps.db.get(BoardRow.self, .boards, id)
            var row = stored ?? emptyBoardRow()
            let replica = try restore(row)
            if stored == nil {
                do {
                    _ = try await catchUp(id, replica, &row)
                } catch let error as BoardUnavailable {
                    throw error
                } catch {
                    let offline = (error as? RemoteError).map { $0.failure != .rejected } ?? false
                    throw BoardUnavailable(
                        reason: offline ? .offline : .error,
                        message: offline
                            ? "This board has not been opened on this device yet. Connect to the internet to open it."
                            : "This board could not be opened."
                    )
                }
            }
            session.replica = replica
            session.row = row
            for dirty in row.dirty {
                if let record = replica.records[dirty] { session.pending[dirty] = record }
            }
            for record in replica.records.values where liveImage(record) != nil { session.images.insert(record.id) }
            if stored == nil, active === session { await writeRow(session) }
            Task { @MainActor [weak self] in self?.commentsChanged() }
            return replica.board()
        }
        // The device's copy is on screen; now see what the server has.
        Task { @MainActor [weak self] in
            guard (try? await board.value) != nil, let self, self.active === session else { return }
            await self.checkActive()
        }
        return (board, { [weak self] in
            guard let self, self.active === session else { return }
            self.release(session)
        })
    }

    private func release(_ session: Session) {
        guard active === session else { return }
        save(session)
        active = nil
    }

    /// The page has the board on screen: start feeding it.
    public func attach(_ id: String, _ handlers: ActiveBoardHandlers) -> () -> Void {
        guard let session = active, session.id == id else { return {} }
        session.handlers = handlers
        if !session.queued.isEmpty, let replica = session.replica {
            let won = session.queued
            session.queued = []
            handlers.applyRemote { board, current in replica.applyTo(board, won, current) }
        }
        return { [weak self] in
            guard let self, self.active === session else { return }
            self.save(session)
            session.handlers = nil
        }
    }

    /// Fold a local change on the open board in; it is saved soon.
    public func commitLocal(_ id: String, _ board: Board) {
        guard let session = active, session.id == id, let replica = session.replica else { return }
        for record in replica.commit(board) {
            session.pending[record.id] = record
            if isTombstone(record) {
                session.images.remove(record.id)
            } else if let image = liveImage(record), !session.images.contains(record.id) {
                // A picture new to the board — imported, pasted, or brought back by
                // undo: make sure its file is (still) on the server.
                session.images.insert(record.id)
                session.fileChecks[image.file.hash] = image.file.format.fileExtension
            }
        }
        saveSoon()
    }

    // ── Comments (collaboration §7.6) ───────────────────────────────────

    /// Comments on the open board changed (written here or merged).
    public func subscribeComments(_ listener: @escaping () -> Void) -> () -> Void {
        nextListener += 1
        let id = nextListener
        commentListeners[id] = listener
        return { [weak self] in self?.commentListeners[id] = nil }
    }

    private func commentsChanged() {
        for listener in commentListeners.values { listener() }
    }

    /// Every record of the open board (comments are read from it), or none.
    public func commentRecords(_ id: String) -> [BoardRecord] {
        guard let session = active, session.id == id, let replica = session.replica else { return [] }
        return Array(replica.records.values)
    }

    /// Write a comment on the open board (new or changed); saved like any edit.
    @discardableResult
    public func putComment(_ id: String, _ comment: BoardComment) -> Bool {
        guard let session = active, session.id == id, let replica = session.replica, !deps.isDeleted(id) else { return false }
        let record = replica.putComment(comment)
        session.pending[record.id] = .live(record)
        saveSoon()
        commentsChanged()
        return true
    }

    /// Delete comments on the open board (a reply, or a thread's root and replies).
    @discardableResult
    public func deleteComments(_ id: String, _ ids: [String]) -> Bool {
        guard let session = active, session.id == id, let replica = session.replica, !deps.isDeleted(id) else { return false }
        for tombstone in replica.deleteComments(ids) { session.pending[tombstone.id] = .tombstone(tombstone) }
        saveSoon()
        commentsChanged()
        return true
    }

    /// Save the open board soon: the device's copy first, then the server.
    public func saveSoon() {
        guard let session = active else { return }
        session.localTimer?.cancel()
        session.localTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(LOCAL_SAVE_MS * 1_000_000))
            guard !Task.isCancelled, let self else { return }
            session.localTimer = nil
            if self.active === session { self.enqueue(session.id) { await self.writeRow(session) } }
        }
        session.uploadTimer?.cancel()
        session.uploadTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((self?.uploadDelay?(session.id) ?? UPLOAD_MS) * 1_000_000))
            guard !Task.isCancelled, let self else { return }
            session.uploadTimer = nil
            if self.active === session { self.save(session) }
        }
    }

    private func cancelTimers(_ session: Session) {
        session.localTimer?.cancel()
        session.uploadTimer?.cancel()
        session.localTimer = nil
        session.uploadTimer = nil
    }

    /// Save now: one patch with every record changed since the last save goes
    /// into the outbox, in the same local transaction as the board's copy,
    /// and the outbox is sent. The task ends when that is done (the app keeps
    /// a background task open for it when it leaves the foreground; the web
    /// hands the patch to the browser as a keep-alive request instead).
    @discardableResult
    private func save(_ session: Session) -> Task<Void, Never> {
        cancelTimers(session)
        guard let replica = session.replica, session.row != nil, !deps.isDeleted(session.id) else { return Task {} }
        _ = replica
        var ops: [OutboxOp] = []
        if !session.pending.isEmpty {
            var records: [LiveRecord] = []
            var tombstones: [Tombstone] = []
            for record in session.pending.values {
                switch record {
                case .live(let live): records.append(live)
                case .tombstone(let tombstone): tombstones.append(tombstone)
                }
            }
            let body: [UInt8]
            do {
                body = try encodePatch(RecordSet(records: records, tombstones: tombstones))
            } catch {
                NSLog("Altu Draw: the change could not be encoded: \(error)")
                return Task {}
            }
            session.pending = [:]
            for (hash, ext) in session.fileChecks.sorted(by: { $0.key < $1.key }) { ops.append(.file(boardId: session.id, ext: ext, hash: hash)) }
            session.fileChecks = [:]
            ops.append(.patch(boardId: session.id, body: Data(body), patchId: createId()))
        }
        // Queued here, not inside the task: the order of saves is the order of calls.
        let queued = ops.isEmpty ? [] : deps.outbox.queue(ops)
        let written = enqueue(session.id) { [self] in await writeRow(session, queued) }
        let send = !ops.isEmpty
        return Task { @MainActor [deps] in
            _ = try? await written.value
            if send { await deps.outbox.flush() }
        }
    }

    /// Save the open board at once (the app is leaving the foreground).
    @discardableResult
    public func saveNow() -> Task<Void, Never> {
        guard let active else { return Task {} }
        return save(active)
    }

    /// A change check for the open board; problems reaching the server pass.
    public func checkActive() async {
        guard let session = active else { return }
        do {
            try await check(session.id)
        } catch {
            // A board saved by a newer version keeps working from this device's
            // copy; opening it elsewhere is where the person is told to update.
            if !(error is RemoteError) && !(error is BoardUnavailable) { NSLog("Altu Draw: change check failed: \(error)") }
        }
    }

    /// Whether the open board has changes that are not in the outbox yet.
    public var unsaved: Bool {
        guard let session = active else { return false }
        return !session.pending.isEmpty || session.uploadTimer != nil
    }

    public var activeId: String? { active?.id }

    /// The open board as the engine has it (tests and diagnostics).
    public func liveBoard() -> Board { active?.handlers?.getBoard() ?? Board() }
}
