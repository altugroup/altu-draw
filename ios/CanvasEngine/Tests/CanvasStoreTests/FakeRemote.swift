// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import Foundation
@testable import CanvasStore

/// A server in memory with the rules of supabase/migrations that the store
/// relies on: patches numbered per board, a patch stored once per patch id,
/// compaction that folds patches up to a seq, soft deletes, and the plan's
/// refusals (PT402, PT403). The twin of the fake in
/// web/src/app/_lib/store/store.test.ts.
final class FakeRemote: Remote, @unchecked Sendable {
    struct ServerBoard {
        var snapshot: [UInt8]?
        var snapshotSeq = 0
        var headSeq = 0
        var patches: [(seq: Int, id: String, body: [UInt8])] = []
    }

    private let lock = NSLock()
    var offline = false
    var nodes: [String: NodeRow] = [:]
    var boards: [String: ServerBoard] = [:]
    var stickers: [String: StickerRow] = [:]
    var preferences: PreferencesRow?
    var files: [String: Data] = [:]
    var boardFiles: [String: Set<String>] = [:]
    /// The free plan's limit; nil for none.
    var maxCanvases: Int?
    var readOnly: Set<String> = []
    /// The whole answer of `get_billing_state`, when a test sets one.
    var billing: BillingState?
    var calls: [String] = []
    /// Members, links, invites and profiles (FakeSharing.swift).
    let sharing = SharingState()

    func enter(_ name: String) throws {
        lock.lock()
        defer { lock.unlock() }
        if offline { throw RemoteError(.offline, "Failed to fetch") }
        calls.append(name)
    }

    func sync<T>(_ work: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try work()
    }

    func appendPatch(_ boardId: String, _ patchId: String, _ body: [UInt8]) async throws -> Int {
        try enter("appendPatch")
        return try sync {
            guard nodes[boardId] != nil, var board = boards[boardId] else { throw RemoteError(.rejected, "board not found", "P0002") }
            if readOnly.contains(boardId) { throw RemoteError(.rejected, "board_read_only", READ_ONLY_CODE) }
            if let known = board.patches.first(where: { $0.id == patchId }) { return known.seq }
            board.headSeq += 1
            board.patches.append((board.headSeq, patchId, body))
            boards[boardId] = board
            return board.headSeq
        }
    }

    func billingState() async throws -> BillingState {
        try enter("billingState")
        return sync {
            billing ?? BillingState(
                billing_enabled: maxCanvases != nil, entitled: false, limits: .init(max_canvases: maxCanvases),
                read_only_canvases: Array(readOnly).sorted()
            )
        }
    }

    func boardChanges(_ boardId: String, _ afterSeq: Int) async throws -> [Change] {
        try enter("boardChanges")
        return sync {
            guard let board = boards[boardId] else { return [] }
            var out: [Change] = []
            if let snapshot = board.snapshot, board.snapshotSeq > afterSeq { out.append(Change(body: snapshot, kind: .snapshot, seq: board.snapshotSeq)) }
            for patch in board.patches where patch.seq > afterSeq { out.append(Change(body: patch.body, kind: .patch, seq: patch.seq)) }
            return out
        }
    }

    func compactBoard(_ boardId: String, _ snapshot: [UInt8], _ seq: Int) async throws -> Bool {
        try enter("compactBoard")
        return sync {
            guard var board = boards[boardId], seq > board.snapshotSeq else { return false }
            board.snapshot = snapshot
            board.snapshotSeq = seq
            board.patches.removeAll { $0.seq <= seq }
            boards[boardId] = board
            return true
        }
    }

    func deleteNode(_ id: String) async throws {
        try enter("deleteNode")
        sync {
            nodes[id] = nil
            boards[id] = nil
            boardFiles[id] = nil
        }
    }

    func downloadFile(_ path: String) async throws -> Data? {
        try enter("downloadFile")
        return sync { files[path] }
    }

    func fileExists(_ path: String) async throws -> Bool {
        try enter("fileExists")
        return sync { files[path] != nil }
    }

    func forgetBoardFiles(_ boardId: String, _ keep: [String], _ before: String) async throws {
        try enter("forgetBoardFiles")
    }

    private func liveCanvases() -> Int { nodes.values.filter { $0.kind == .canvas && !$0.deleted }.count }

    func insertNode(_ row: NodeRow) async throws {
        try enter("insertNode")
        try sync {
            if nodes[row.id] != nil { return }
            if row.kind == .canvas, let maxCanvases, liveCanvases() >= maxCanvases {
                throw RemoteError(.rejected, "plan_limit_canvases", PLAN_LIMIT_CODE)
            }
            nodes[row.id] = row
            if row.kind == .canvas { boards[row.id] = ServerBoard() }
        }
    }

    func listNodes() async throws -> [NodeRow] {
        try enter("listNodes")
        return sync { nodes.values.sorted { $0.id < $1.id } }
    }

    func listStickers() async throws -> [StickerRow] {
        try enter("listStickers")
        return sync { stickers.values.sorted { $0.id < $1.id } }
    }

    func recordBoardFile(_ boardId: String, _ hash: String, _ ext: String, _ byteSize: Int, owner: String?) async throws {
        try enter("recordBoardFile")
        sync { boardFiles[boardId, default: []].insert(hash) }
    }

    func removeFiles(_ paths: [String]) async throws {
        try enter("removeFiles")
        sync { for path in paths { files[path] = nil } }
    }

    func unusedBoardFiles(_ boardId: String, _ keep: [String]) async throws -> [UnusedFile] {
        try enter("unusedBoardFiles")
        return []
    }

    func updateNode(_ id: String, _ patch: NodePatch) async throws {
        try enter("updateNode")
        try sync {
            guard let row = nodes[id] else { return }
            if patch.name != nil, readOnly.contains(id) { throw RemoteError(.rejected, "board_read_only", READ_ONLY_CODE) }
            if patch.deleted == false, row.deleted, row.kind == .canvas, let maxCanvases, liveCanvases() >= maxCanvases {
                throw RemoteError(.rejected, "plan_limit_canvases", PLAN_LIMIT_CODE)
            }
            var next = patch.applied(to: row)
            if patch.deleted == true { next.deleted_at = isoString() }
            if patch.deleted == false { next.deleted_at = nil }
            nodes[id] = next
        }
    }

    func uploadFile(_ path: String, _ bytes: Data, _ contentType: String) async throws {
        try enter("uploadFile")
        sync { files[path] = bytes }
    }

    func upsertSticker(_ row: StickerRow) async throws {
        try enter("upsertSticker")
        sync { stickers[row.id] = row }
    }

    func getPreferences() async throws -> PreferencesRow? {
        try enter("getPreferences")
        return sync { preferences }
    }

    func upsertPreferences(_ row: PreferencesRow) async throws {
        try enter("upsertPreferences")
        sync { preferences = row }
    }

    func serverPreferences() -> PreferencesRow? { sync { preferences } }

    // What the tests read.

    func patchCount(_ id: String) -> Int { sync { boards[id]?.patches.count ?? 0 } }
    func serverBoard(_ id: String) -> ServerBoard? { sync { boards[id] } }
    func node(_ id: String) -> NodeRow? { sync { nodes[id] } }
    func setOffline(_ value: Bool) { sync { offline = value } }

    /// The board the server holds: its snapshot and patches merged.
    func merged(_ id: String) throws -> Board {
        let board = sync { boards[id] } ?? ServerBoard()
        let snapshot = try board.snapshot.map { try unpackSnapshot($0) }
        let patches = try board.patches.map { try unpackPatch($0.body) }
        return boardOfRecords(mergeAll(snapshot, patches)).board
    }
}

func stroke(_ id: String, x: Double = 0, color: String = "#ffffff") -> Stroke {
    Stroke(color: color, geometry: .line(from: Point(x: x, y: 0), to: Point(x: x + 10, y: 10)), id: id, width: 4, precision: 3)
}

func hexId(_ n: Int) -> String {
    let text = String(n, radix: 16)
    return String(repeating: "0", count: 16 - text.count) + text
}
