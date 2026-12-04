// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import Foundation

/// The account's side of sharing (spec/collaboration.md): access to shared
/// boards, refused changes, Duplicate to my boards and Save as copy, opening
/// links, the profile. Mirrors the web's store/account.ts sharing parts.

/// Something the person should be told about (a toast or a notice).
public enum ShareNotice: Equatable, Sendable {
    /// A change only the owner may make was taken back (§3.4 `owner_only`).
    case ownerOnly
    /// The account can no longer read this board (§8.1).
    case accessLost(String)
}

/// How opening a board or folder link ended (§1.4).
public enum LinkOutcome: Equatable, Sendable {
    case open(SharedLinkKind, String)
    case needAccess
    case paused
    case full
    case disabled
    case profileRequired
    case offline
}

/// How Duplicate to my boards ended (§3.3).
public enum DuplicateOutcome: Equatable, Sendable {
    /// The new canvas or folder in the account's library.
    case done(String)
    /// The copies would pass the free plan's limit: nothing was copied.
    case paywall
    case failed
}

extension Account {
    // ── Access ──────────────────────────────────────────────────────────

    /// Whether the board must be read-only here: the owner's frozen board
    /// (the plan), or a shared board this account may not change now.
    public func isReadOnlyBoard(_ id: String) -> Bool {
        if shared.isShared(id) { return shared.isReadOnly(id) || live.overLimit(id) }
        return billing.isReadOnly(id)
    }

    /// The owner's courtesy `kick` (§4.3) after a change to `node`'s people:
    /// on the open board's channel, when that board is `node` or inside it.
    public func kick(_ node: String, userId: String, reason: String) {
        guard let open = live.openId else { return }
        var at: String? = open
        var steps = 0
        while let current = at, steps < 64 {
            if current == node {
                live.kick(open, userId: userId, reason: reason)
                return
            }
            at = library.get(current)?.parentId
            steps += 1
        }
    }

    /// Whether the board has other people on it: someone else's, or one of
    /// this account's with people on it or on a folder above it (§4.1).
    public func boardIsShared(_ id: String) -> Bool {
        if shared.isShared(id) { return true }
        var at: String? = id
        var steps = 0
        while let current = at, steps < 64 {
            if (shared.ownedCounts[current] ?? 0) > 0 { return true }
            at = library.get(current)?.parentId
            steps += 1
        }
        return false
    }

    /// Ask the server what this account may do with a board, and act on the
    /// answer: a shared board's access is remembered (read-only, paused), one
    /// that is `gone` is dropped (§8.1), and set-aside edits are sent again
    /// once it is editable. Nil when the server was not reached.
    @discardableResult
    public func checkAccess(_ id: String) async -> BoardAccess? {
        let answer: BoardAccess
        do {
            answer = try await remote.boardAccess(id)
        } catch {
            if let remote = error as? RemoteError, remote.code == "P0002" { answer = .gone } else { return nil }
        }
        live.updateAccess(id, answer)
        if answer.role == .owner || (!shared.isShared(id) && answer.state != .gone) {
            return answer
        }
        if answer.state == .gone && !shared.isShared(id) { return answer }
        let wasReadOnly = shared.isReadOnly(id)
        let editable = await shared.setAccess(id, answer)
        if answer.state == .gone {
            if boards.activeId == id { onNotice?(.accessLost(id)) }
            live.close(id)
        } else if editable {
            await resendSetAside(id)
        }
        if wasReadOnly != shared.isReadOnly(id) { publishChange() }
        return answer
    }

    /// The open board's change check: its access too when it is shared (§4.4).
    func checkOpenBoard() async {
        guard let id = boards.activeId else { return }
        if boardIsShared(id) { await checkAccess(id) }
        if boards.activeId == id { await boards.checkActive() }
        live.checked(id)
    }

    /// What was set aside for a board because of sharing goes again (§8.2).
    func resendSetAside(_ id: String) async {
        await outbox.retryFailed { entry in SharedStore.isShareRefusal(entry, id) }
    }

    func publishChange() {
        shared.outboxChanged()
    }

    // ── Sharing state ───────────────────────────────────────────────────

    /// `app_config`'s switch, the profile, and pending invites (`redeem_invites`
    /// after sign-in, on start and in front, §1.3).
    func syncSharing(redeem: Bool) async {
        guard let config = try? await remote.sharingConfig() else { return }
        let changed = config != sharingConfig
        sharingConfig = config
        try? await db.write([.put(.meta, "sharingConfig", config)])
        guard config.sharingEnabled else {
            if changed { publishChange() }
            return
        }
        do {
            let found = try await remote.getProfile()
            profile = found
            profileKnown = true
            try? await db.write([found.map { .put(.meta, "profile", $0) } ?? .delete(.meta, "profile")])
        } catch {
            // Not reached: what this device knows stays.
        }
        if redeem, let redeemed = try? await remote.redeemInvites(), redeemed > 0 {
            try? await shared.refresh()
        }
        // A share that is active again takes the library changes it refused while paused.
        if outbox.failedEntries().contains(where: { $0.code == "PT403" && ($0.failed ?? "").contains("sharing_paused") }) {
            await outbox.retryFailed { entry in
                guard entry.code == "PT403", (entry.failed ?? "").contains("sharing_paused") else { return false }
                switch entry.op {
                case .nodeInsert(let row): return !(self.shared.row(row.parent_id ?? "").map { self.shared.paused($0.id) } ?? true)
                case .nodeUpdate(let id, _): return !self.shared.paused(id)
                default: return false
                }
            }
        }
        publishChange()
    }

    /// Save the profile others see (§1.4 step 2, Settings → Account).
    public func saveProfile(_ next: Profile) async throws {
        try await remote.saveProfile(next)
        profile = next
        profileKnown = true
        try? await db.write([.put(.meta, "profile", next)])
        live.retrack()
        publishChange()
    }

    /// The person must choose a display name before sharing or opening a share (§1.4).
    public var needsProfile: Bool { profile == nil }

    // ── Refused changes (§3.4, §8.2) ────────────────────────────────────

    /// A refusal that belongs to sharing; true when handled here.
    func sharingRefused(_ key: String, _ op: OutboxOp, _ code: String?) -> Bool {
        let message = outbox.entry(key: key)?.failed ?? ""
        var board: String?
        switch op {
        case .patch(let id, _, _), .file(let id, _, _): board = id
        default: break
        }
        if code == "PT403", message.contains("owner_only") {
            // Take the change back: the server's version comes with the next reload.
            Task {
                await self.outbox.discard(key: key)
                try? await self.library.refresh()
            }
            onNotice?(.ownerOnly)
            return true
        }
        if code == "PT403", message.contains("board_view_only") || message.contains("sharing_paused") {
            // Kept on this device, sent again when the access allows (§8.2).
            if let board { Task { await self.checkAccess(board) } }
            publishChange()
            return true
        }
        if code == "P0002", let board, shared.isShared(board) {
            Task { await self.checkAccess(board) }
            publishChange()
            return true
        }
        return false
    }

    // ── Duplicate to my boards, Save as copy (§3.3, §8.2) ───────────────

    /// Copy a shared board or folder into this account's library, at the
    /// top level. `copyName` makes "{title} (copy)" in the person's language.
    public func duplicateToMine(_ id: String, copyName: (String) -> String) async -> DuplicateOutcome {
        let kind: NodeKind
        let title: String
        if let entry = shared.entry(id) {
            kind = entry.kind
            title = entry.title
        } else if let row = shared.row(id) {
            kind = row.kind
            title = row.name
        } else {
            return .failed
        }
        let inside = kind == .folder ? shared.below(id) : []
        let canvases = kind == .canvas ? 1 : inside.filter { $0.kind == .canvas }.count
        if let state = billing.state, state.billing_enabled, !state.entitled,
           !duplicateFits(canvases: canvases, used: library.liveCanvases(), limit: state.limits.max_canvases)
        {
            return .paywall
        }
        let owner = shared.ownerOf(id)
        // Every board is read first (fetched when this device has never held it).
        var contents: [String: Board] = [:]
        for boardId in kind == .canvas ? [id] : inside.filter({ $0.kind == .canvas }).map(\.id) {
            guard let state = try? await boards.exportState(boardId) else { return .failed }
            contents[boardId] = state.board
            for image in state.board.images { _ = await files.load(image.file, owner: owner) }
        }
        func seed(_ board: Board) -> (String) -> (write: Write, ops: [OutboxOp]) {
            { newId in
                let copy = self.boards.copyWrite(newId, board)
                var ops: [OutboxOp] = []
                var seen = Set<String>()
                for image in board.images where seen.insert(image.file.hash).inserted {
                    ops.append(.file(boardId: newId, ext: image.file.format.fileExtension, hash: image.file.hash))
                }
                if let op = copy.op { ops.append(op) }
                return (copy.write, ops)
            }
        }
        if kind == .canvas {
            return .done(library.create(.canvas, copyName(title), nil, content: seed(contents[id] ?? Board())))
        }
        let top = library.create(.folder, copyName(title), nil)
        // Folders first, then boards, each in the owner's order.
        func copyChildren(of source: String, into target: String) {
            let children = inside.filter { $0.parent_id == source }.sorted { ($0.sort_order, $0.id) < ($1.sort_order, $1.id) }
            for child in children where child.kind == .folder {
                copyChildren(of: child.id, into: library.create(.folder, child.name, target))
            }
            for child in children where child.kind == .canvas {
                library.create(.canvas, child.name, target, content: seed(contents[child.id] ?? Board()))
            }
        }
        copyChildren(of: id, into: top)
        return .done(top)
    }

    /// Save as copy (§8.2): Duplicate to my boards from this device's copy,
    /// set-aside edits included; then the set-aside entries are discarded.
    public func saveAsCopy(_ id: String, copyName: (String) -> String) async -> DuplicateOutcome {
        let outcome = await duplicateToMine(id, copyName: copyName)
        if case .done = outcome { await shared.discardSetAside(shared.rootOf(id) ?? id) }
        return outcome
    }

    // ── Opening links (§1.2, §1.4, §1.8) ────────────────────────────────

    /// Open a board or folder link: the account's own item opens; a member's
    /// opens; with a key, `open_node_link` lets the account in first.
    public func openLink(_ link: SharedLink) async -> LinkOutcome {
        if library.get(link.id) != nil { return .open(link.kind, link.id) }
        if let key = link.key {
            do {
                let opened = try await remote.openNodeLink(link.id, key)
                await refreshShares()
                return .open(opened.kind == .folder ? .folder : .board, opened.nodeId)
            } catch {
                switch ShareError.of(error) {
                case .notFound: break // No access through the link: perhaps as a member already.
                case .paused: return .paused
                case .full: return .full
                case .disabled: return .disabled
                case .profileRequired: return .profileRequired
                case .offline: return shared.isShared(link.id) ? .open(link.kind, link.id) : .offline
                default: return .needAccess
                }
            }
        }
        if link.kind == .board {
            guard let access = await checkAccess(link.id) else {
                return shared.isShared(link.id) ? .open(.board, link.id) : .offline
            }
            if access.state == .gone { return .needAccess }
            if !shared.isShared(link.id) { await refreshShares() }
            return .open(.board, link.id)
        }
        if shared.isShared(link.id) { return .open(.folder, link.id) }
        await refreshShares()
        return shared.isShared(link.id) ? .open(.folder, link.id) : .needAccess
    }

    /// Read the share roots and the shared rows again.
    public func refreshShares() async {
        try? await shared.refresh()
        try? await library.refresh()
    }
}
