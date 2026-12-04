// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import Foundation
@testable import CanvasStore

/// The sharing rules of supabase/migrations/20261204053500_collaboration.sql
/// on top of FakeRemote: member rows, link access, invites, profiles, epochs
/// and the access checks of the library, patches and files, for several
/// accounts at once. Each account talks through `server.as(user)`.
/// A node without `owner_id` is "user-1"'s (FakeRemote's own tests).
final class SharingState: @unchecked Sendable {
    struct Member {
        var node: String
        var user: String
        var role: ShareRole
        var source: String
        var created: Double
        var opened: String?
    }

    var members: [Member] = []
    var invites: [(id: String, node: String, email: String, role: ShareRole, open: Bool)] = []
    var links: [String: LinkSharing] = [:]
    var profiles: [String: Profile] = [:]
    var emails: [String: String] = [:]
    var epochs: [String: Int] = [:]
    var enabled = true
    /// Owners whose Plus has ended: their shares are paused.
    var lapsed: Set<String> = []
    var clock = 0.0
    /// `rotate` events the server sent: (board, old epoch, new epoch).
    var rotations: [(board: String, from: Int, to: Int)] = []
    /// Author tokens (collaboration §7.6.2): board → user → token.
    var authorTokens: [String: [String: String]] = [:]
    /// Accounts deleted on the server: their tokens no longer resolve.
    var deletedUsers: Set<String> = []
}

extension FakeRemote {
    func `as`(_ user: String) -> FakeUserRemote { FakeUserRemote(server: self, user: user) }

    // ── Rules (called inside `sync`) ────────────────────────────────────

    func ownerOf(_ id: String) -> String? { nodes[id].map { $0.owner_id ?? "user-1" } }

    func scope(_ id: String) -> [String] {
        var out: [String] = []
        var at: String? = id
        while let current = at, let row = nodes[current], out.count < 64 {
            out.insert(current, at: 0)
            at = row.parent_id
        }
        return out
    }

    func role(_ id: String, _ user: String) -> ShareRole? {
        guard let row = nodes[id] else { return nil }
        if (row.owner_id ?? "user-1") == user { return .owner }
        if row.deleted { return nil }
        let ids = Set(scope(id))
        // A node in the Trash hides everything below it from members.
        if ids.contains(where: { nodes[$0]?.deleted == true }) { return nil }
        return sharing.members.filter { $0.user == user && ids.contains($0.node) }.map(\.role).max()
    }

    func active(_ owner: String?) -> Bool {
        guard let owner else { return false }
        return sharing.enabled && !sharing.lapsed.contains(owner)
    }

    func canEdit(_ id: String, _ user: String) -> Bool {
        guard let role = role(id, user) else { return false }
        return role == .owner || (role == .editor && active(ownerOf(id)))
    }

    func rotate(_ boards: [String]) {
        for board in boards where nodes[board]?.kind == .canvas {
            let from = sharing.epochs[board] ?? 0
            sharing.epochs[board] = from + 1
            sharing.rotations.append((board, from, from + 1))
        }
    }

    /// Every board at or under the node.
    func boardsUnder(_ id: String) -> [String] {
        nodes.values.filter { $0.kind == .canvas && scope($0.id).contains(id) }.map(\.id)
    }
}

let notFound = RemoteError(.rejected, "not found", "P0002")

func refusal(_ message: String, _ code: String = "PT403") -> RemoteError { RemoteError(.rejected, message, code) }

/// One account's view of the fake server.
final class FakeUserRemote: Remote, @unchecked Sendable {
    let server: FakeRemote
    let user: String

    init(server: FakeRemote, user: String) {
        self.server = server
        self.user = user
    }

    private var state: SharingState { server.sharing }

    // ── Library ─────────────────────────────────────────────────────────

    func listNodes() async throws -> [NodeRow] {
        try server.enter("listNodes")
        return server.sync {
            server.nodes.values.filter { row in
                if (row.owner_id ?? "user-1") == user { return true }
                // Members read the shared trees, tombstones included (the
                // deviation from §2.7 the client filters).
                let ids = Set(server.scope(row.id))
                return state.members.contains { $0.user == user && ids.contains($0.node) }
            }.sorted { $0.id < $1.id }
        }
    }

    func insertNode(_ row: NodeRow) async throws {
        try server.enter("insertNode")
        try server.sync {
            if server.nodes[row.id] != nil { return }
            var next = row
            let owner = row.owner_id ?? user
            if owner != user {
                guard let parent = row.parent_id, server.ownerOf(parent) == owner else { throw refusal("new row violates row-level security", "42501") }
                guard server.role(parent, user) != nil else { throw notFound }
                guard server.canEdit(parent, user) else { throw refusal("sharing_paused") }
            }
            if row.kind == .canvas, let max = server.maxCanvases,
               server.nodes.values.filter({ $0.kind == .canvas && !$0.deleted && ($0.owner_id ?? "user-1") == owner }).count >= max
            {
                throw RemoteError(.rejected, "plan_limit_canvases", PLAN_LIMIT_CODE)
            }
            next.owner_id = owner
            server.nodes[row.id] = next
            if row.kind == .canvas { server.boards[row.id] = FakeRemote.ServerBoard() }
        }
    }

    func updateNode(_ id: String, _ patch: NodePatch) async throws {
        try server.enter("updateNode")
        try server.sync {
            guard let row = server.nodes[id] else { return }
            if (row.owner_id ?? "user-1") != user {
                guard server.role(id, user) != nil else { throw notFound }
                // The guard of §2.7: edit access through a folder above.
                guard let parent = row.parent_id, let parentRole = server.role(parent, user), parentRole != .viewer else {
                    throw refusal("owner_only")
                }
                if !server.active(server.ownerOf(id)) { throw refusal("sharing_paused") }
                if patch.deleted == false { throw refusal("owner_only") }
                if let target = patch.parent_id {
                    guard let target, server.canEdit(target, user) else { throw refusal("owner_only") }
                }
            }
            var next = patch.applied(to: row)
            if patch.deleted == true { next.deleted_at = isoString() }
            server.nodes[id] = next
            if let target = patch.parent_id, row.parent_id != target {
                // Out of a shared folder: the moved boards' channels rotate (§2.10).
                let before = Set(server.scope(row.parent_id ?? ""))
                let after = Set(target.map { server.scope($0) } ?? [])
                if before.contains(where: { node in !after.contains(node) && state.members.contains { $0.node == node } }) {
                    server.rotate(server.boardsUnder(id))
                }
            }
        }
    }

    func deleteNode(_ id: String) async throws {
        guard server.sync({ server.ownerOf(id) == user }) else { throw notFound }
        try await server.deleteNode(id)
        server.sync { state.members.removeAll { $0.node == id } }
    }

    // ── Boards ──────────────────────────────────────────────────────────

    private func writable(_ boardId: String) throws {
        guard server.nodes[boardId] != nil, let role = server.role(boardId, user) else { throw RemoteError(.rejected, "board not found", "P0002") }
        if server.readOnly.contains(boardId) { throw refusal("board_read_only") }
        if role == .viewer { throw refusal("board_view_only") }
        if role != .owner && !server.active(server.ownerOf(boardId)) { throw refusal("sharing_paused") }
    }

    func appendPatch(_ boardId: String, _ patchId: String, _ body: [UInt8]) async throws -> Int {
        try server.enter("appendPatch")
        return try server.sync {
            guard server.nodes[boardId] != nil, server.role(boardId, user) != nil, var board = server.boards[boardId] else {
                throw RemoteError(.rejected, "board not found", "P0002")
            }
            if let known = board.patches.first(where: { $0.id == patchId }) { return known.seq }
            try writable(boardId)
            board.headSeq += 1
            board.patches.append((board.headSeq, patchId, body))
            server.boards[boardId] = board
            return board.headSeq
        }
    }

    func boardChanges(_ boardId: String, _ afterSeq: Int) async throws -> [Change] {
        guard server.sync({ server.role(boardId, user) != nil }) else {
            try server.enter("boardChanges")
            return []
        }
        return try await server.boardChanges(boardId, afterSeq)
    }

    func compactBoard(_ boardId: String, _ snapshot: [UInt8], _ seq: Int) async throws -> Bool {
        try server.sync { try writable(boardId) }
        return try await server.compactBoard(boardId, snapshot, seq)
    }

    func billingState() async throws -> BillingState { try await server.billingState() }
    func downloadFile(_ path: String) async throws -> Data? { try await server.downloadFile(path) }
    func fileExists(_ path: String) async throws -> Bool { try await server.fileExists(path) }
    func forgetBoardFiles(_ boardId: String, _ keep: [String], _ before: String) async throws {
        try await server.forgetBoardFiles(boardId, keep, before)
    }
    func listStickers() async throws -> [StickerRow] { try await server.listStickers() }
    func recordBoardFile(_ boardId: String, _ hash: String, _ ext: String, _ byteSize: Int, owner: String?) async throws {
        try server.sync {
            guard server.canEdit(boardId, user) else { throw notFound }
            guard (owner ?? user) == server.ownerOf(boardId) else { throw refusal("violates foreign key", "23503") }
        }
        try await server.recordBoardFile(boardId, hash, ext, byteSize, owner: owner)
    }
    func removeFiles(_ paths: [String]) async throws { try await server.removeFiles(paths) }
    func unusedBoardFiles(_ boardId: String, _ keep: [String]) async throws -> [UnusedFile] { try await server.unusedBoardFiles(boardId, keep) }
    func uploadFile(_ path: String, _ bytes: Data, _ contentType: String) async throws {
        let folder = String(path.split(separator: "/").first ?? "")
        try server.sync {
            // Storage: one's own folder, or the folder of an owner whose board one can edit (§2.12).
            if folder != user, !server.nodes.values.contains(where: { ($0.owner_id ?? "user-1") == folder && server.canEdit($0.id, user) }) {
                throw refusal("new row violates row-level security policy", "403")
            }
        }
        try await server.uploadFile(path, bytes, contentType)
    }
    func upsertSticker(_ row: StickerRow) async throws { try await server.upsertSticker(row) }
    func getPreferences() async throws -> PreferencesRow? { nil }
    func upsertPreferences(_ row: PreferencesRow) async throws {}
}
