// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import Foundation

/// The outbox (docs/PLAN.md §5 "Offline"): every change that has to reach the
/// server, kept in the device's database until it has, and sent in the order
/// it was made. Mirrors web/src/app/_lib/store/outbox.ts.
///
/// - An entry is written in the same local transaction as the change it
///   carries, so a change is never on the device without being queued.
/// - Sending is one entry at a time. Every operation is safe to repeat (a
///   patch by its `patch_id`, inserts that ignore an existing row, uploads
///   that treat "already exists" as done), so an entry is only removed once
///   the server has answered.
/// - A network or sign-in problem stops the queue; it is tried again later
///   (`flush`). An entry the server refuses for good is set aside with the
///   reason and the queue moves on.
/// - Patches of the same board that have not been tried yet are folded into
///   one, so a long offline session sends a few requests, not thousands.
public enum OutboxOp: Codable, Equatable, Sendable {
    case nodeInsert(row: NodeRow)
    case nodeUpdate(id: String, patch: NodePatch)
    /// Delete a node from the Trash for good: its unused files, then its row.
    case nodePurge(id: String, kind: NodeKind)
    /// A save: `body` is a patch in canonical (uncompressed) form.
    case patch(boardId: String, body: Data, patchId: String)
    /// Make sure the file is in Storage and recorded for the board.
    case file(boardId: String, ext: String, hash: String)
    case sticker(row: StickerRow)
    /// The account's preferences, whole (PreferencesStore).
    case preferences(row: PreferencesRow)

    /// The web's `t`.
    public var t: String {
        switch self {
        case .nodeInsert: return "node-insert"
        case .nodeUpdate: return "node-update"
        case .nodePurge: return "node-purge"
        case .patch: return "patch"
        case .file: return "file"
        case .sticker: return "sticker"
        case .preferences: return "preferences"
        }
    }
}

public struct OutboxEntry: Codable, Equatable, Sendable {
    /// The server's error code for a refused entry (e.g. PT402, P0002).
    public var code: String?
    /// Set when the server refused the entry; it is kept but not sent again.
    public var failed: String?
    public var op: OutboxOp
    public var tries: Int

    public init(op: OutboxOp, tries: Int = 0, failed: String? = nil, code: String? = nil) {
        self.op = op
        self.tries = tries
        self.failed = failed
        self.code = code
    }
}

public struct OutboxState: Equatable, Sendable {
    public var failed: Int
    public var pending: Int
}

@MainActor
public final class Outbox {
    public static var RETRY_MS: [Double] = [2000, 5000, 15000, 30000]

    private struct Item {
        var entry: OutboxEntry
        var key: String
    }

    private var entries: [Item] = []
    private var lastTime = 0.0
    private var counter = 0
    private var flushing: Task<Void, Never>?
    private var inFlight: String?
    private var retryTimer: Task<Void, Never>?
    private var retryStep = 0
    private var stopped = false
    /// Why the last flush stopped early, if it did.
    public private(set) var blocked: RemoteFailure?
    /// Unique to this launch, so two launches never write the same key.
    private let launch = String(UInt32.random(in: 0..<UInt32.max), radix: 36)

    private let db: DbQueue
    /// Carry out one entry against the server.
    private let send: (OutboxOp) async throws -> Void
    private let onChange: () -> Void
    /// Told when the server refuses an entry for good: the entry's key, what it carried, the server's code.
    private let onRejected: (String, OutboxOp, String?) -> Void

    public init(
        db: DbQueue, send: @escaping (OutboxOp) async throws -> Void, onChange: @escaping () -> Void = {},
        onRejected: @escaping (String, OutboxOp, String?) -> Void = { _, _, _ in }
    ) {
        self.db = db
        self.send = send
        self.onChange = onChange
        self.onRejected = onRejected
    }

    public func load() async {
        let stored = await db.all(OutboxEntry.self, .outbox)
        entries = stored.map { Item(entry: OutboxEntry(op: $0.value.op, tries: 0, failed: $0.value.failed, code: $0.value.code), key: $0.key) }
        onChange()
    }

    public var state: OutboxState {
        let failed = entries.filter { $0.entry.failed != nil }.count
        return OutboxState(failed: failed, pending: entries.count - failed)
    }

    /// The ops waiting to be sent, oldest first.
    public func pendingOps() -> [OutboxOp] {
        entries.filter { $0.entry.failed == nil }.map(\.entry.op)
    }

    /// Queue ops. Returns the local writes that store them; the caller commits
    /// them together with its own (`db.write(own + queued)`).
    public func queue(_ ops: [OutboxOp]) -> [Write] {
        var writes: [Write] = []
        for op in ops {
            if case .patch(let boardId, let body, _) = op, let last = entries.last, case .patch(let lastBoard, let lastBody, _) = last.entry.op,
               lastBoard == boardId, last.entry.tries == 0, last.entry.failed == nil, last.key != inFlight,
               let a = try? decodePatch([UInt8](lastBody)), let b = try? decodePatch([UInt8](body)),
               let merged = try? encodePatch(mergeAll(nil, [a, b]))
            {
                let entry = OutboxEntry(op: .patch(boardId: boardId, body: Data(merged), patchId: createId()))
                entries[entries.count - 1].entry = entry
                writes.append(.put(.outbox, last.key, entry))
                continue
            }
            let item = Item(entry: OutboxEntry(op: op), key: nextKey())
            entries.append(item)
            writes.append(.put(.outbox, item.key, item.entry))
        }
        onChange()
        return writes
    }

    /// Keys sort by the time they were made.
    private func nextKey() -> String {
        lastTime = max(nowMs(), lastTime)
        counter += 1
        let time = String(Int(lastTime))
        let count = String(counter)
        return String(repeating: "0", count: max(0, 14 - time.count)) + time + "-" + String(repeating: "0", count: max(0, 8 - count.count)) + count + "-" + launch
    }

    /// Send what is queued. Returns when the queue is empty or blocked.
    public func flush() async {
        if stopped { return }
        if let flushing {
            await flushing.value
            return
        }
        let task = Task { @MainActor in
            await self.run()
            self.flushing = nil
        }
        flushing = task
        await task.value
    }

    private func run() async {
        retryTimer?.cancel()
        retryTimer = nil
        while true {
            guard let index = entries.firstIndex(where: { $0.entry.failed == nil }), !stopped else {
                blocked = nil
                retryStep = 0
                onChange()
                return
            }
            let key = entries[index].key
            inFlight = key
            entries[index].entry.tries += 1
            let op = entries[index].entry.op
            do {
                try await send(op)
            } catch {
                inFlight = nil
                let remote = error as? RemoteError
                let failure = remote?.failure ?? .rejected
                guard let at = entries.firstIndex(where: { $0.key == key }) else { continue }
                if failure == .rejected {
                    NSLog("Altu Draw: the server refused a change; it is set aside (\(op.t)): \(error.localizedDescription)")
                    entries[at].entry.failed = remote?.message ?? "refused"
                    entries[at].entry.code = remote?.code
                    let entry = entries[at].entry
                    try? await db.write([.put(.outbox, key, entry)])
                    onChange()
                    onRejected(key, op, entry.code)
                    continue
                }
                blocked = failure
                try? await db.write([.put(.outbox, key, entries[at].entry)])
                onChange()
                if !stopped {
                    let wait = Outbox.RETRY_MS[min(retryStep, Outbox.RETRY_MS.count - 1)]
                    retryStep += 1
                    retryTimer = Task { @MainActor [weak self] in
                        try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000))
                        if Task.isCancelled { return }
                        await self?.flush()
                    }
                }
                return
            }
            inFlight = nil
            entries.removeAll { $0.key == key }
            try? await db.write([.delete(.outbox, key)])
            onChange()
        }
    }

    /// The entries the server refused, oldest first.
    public func failedEntries() -> [OutboxEntry] {
        entries.filter { $0.entry.failed != nil }.map(\.entry)
    }

    /// Give refused entries another go, in their original order. Used when
    /// the reason has gone away: a plan limit (PT402) after subscribing, and
    /// what was refused behind it (a patch for a canvas the server had not
    /// been allowed to create: P0002).
    public func retryFailed(_ match: (OutboxEntry) -> Bool) async {
        var writes: [Write] = []
        for index in entries.indices where entries[index].entry.failed != nil && match(entries[index].entry) {
            entries[index].entry = OutboxEntry(op: entries[index].entry.op)
            writes.append(.put(.outbox, entries[index].key, entries[index].entry))
        }
        if writes.isEmpty { return }
        try? await db.write(writes)
        onChange()
        await flush()
    }

    /// The entry under `key`, if it is still there.
    public func entry(key: String) -> OutboxEntry? { entries.first { $0.key == key }?.entry }

    /// Drop every entry `match` names: waiting ones, or with `failed` the
    /// set-aside ones (collaboration §8.1: a shared board this account lost,
    /// or set-aside edits thrown away). One in flight is left alone.
    public func discardWhere(failed: Bool = false, _ match: (OutboxOp) -> Bool) async {
        let doomed = entries.filter { ($0.entry.failed != nil) == failed && $0.key != inFlight && match($0.entry.op) }.map(\.key)
        if doomed.isEmpty { return }
        entries.removeAll { doomed.contains($0.key) }
        try? await db.write(doomed.map { .delete(.outbox, $0) })
        onChange()
    }

    /// Drop entries for good (what they carried was undone on the device).
    public func discard(key: String) async {
        guard entries.contains(where: { $0.key == key }) else { return }
        entries.removeAll { $0.key == key }
        try? await db.write([.delete(.outbox, key)])
        onChange()
    }

    public func stop() {
        stopped = true
        retryTimer?.cancel()
        retryTimer = nil
    }
}
