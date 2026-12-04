// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import Foundation
@testable import CanvasStore

/// The sharing functions of §2.8 on the fake server (FakeSharing.swift).
extension FakeUserRemote {
    private var state: SharingState { server.sharing }

    private func ownerOnly(_ node: String) throws {
        guard server.ownerOf(node) == user else { throw notFound }
    }

    private func profileRequired() throws {
        if state.profiles[user] == nil { throw RemoteError(.rejected, "profile_required", "PT428") }
    }

    func sharingConfig() async throws -> SharingConfig {
        try server.enter("sharingConfig")
        return SharingConfig(sharingEnabled: state.enabled)
    }

    func boardAccess(_ boardId: String) async throws -> BoardAccess {
        try server.enter("boardAccess")
        return server.sync {
            guard let row = server.nodes[boardId], let role = server.role(boardId, user) else { return .gone }
            let owner = server.ownerOf(boardId)!
            let ids = server.scope(boardId)
            let root = ids.reversed().first { node in state.members.contains { $0.node == node && $0.user == user } }
            let paused = role != .owner && !server.active(owner)
            let answer: AccessState = role == .owner ? (server.readOnly.contains(boardId) ? .read_only : .ok) : (paused ? .paused : .ok)
            return BoardAccess(
                role: role, state: answer, title: row.name,
                owner: ShareOwner(userId: owner, displayName: self.state.profiles[owner]?.displayName, colour: self.state.profiles[owner]?.colour),
                shareRoot: role == .owner ? nil : root, liveEligible: true, epoch: self.state.epochs[boardId] ?? 0
            )
        }
    }

    func inviteToNode(_ node: String, _ email: String, _ role: ShareRole) async throws -> String {
        try server.enter("inviteToNode")
        return try server.sync {
            try ownerOnly(node)
            try profileRequired()
            guard state.enabled else { throw refusal("sharing_disabled") }
            guard let address = normaliseEmail(email) else { throw RemoteError(.rejected, "malformed address", "22023") }
            let id = createId()
            if let invitee = state.emails.first(where: { $0.value == address })?.key, invitee != user {
                state.members.removeAll { $0.node == node && $0.user == invitee }
                state.clock += 1
                state.members.append(.init(node: node, user: invitee, role: role, source: "email", created: state.clock))
                state.invites.append((id, node, address, role, false))
            } else if state.emails[user] != address {
                state.invites.removeAll { $0.node == node && $0.email == address && $0.open }
                state.invites.append((id, node, address, role, true))
            }
            return id
        }
    }

    func cancelInvite(_ invite: String) async throws {
        server.sync {
            if let index = state.invites.firstIndex(where: { $0.id == invite }) { state.invites[index].open = false }
        }
    }

    func redeemInvites() async throws -> Int {
        try server.enter("redeemInvites")
        return server.sync {
            guard let address = state.emails[user] else { return 0 }
            var redeemed = 0
            for index in state.invites.indices where state.invites[index].open && state.invites[index].email == address {
                let invite = state.invites[index]
                guard server.active(server.ownerOf(invite.node)) else { continue }
                state.invites[index].open = false
                state.clock += 1
                state.members.removeAll { $0.node == invite.node && $0.user == user }
                state.members.append(.init(node: invite.node, user: user, role: invite.role, source: "email", created: state.clock))
                redeemed += 1
            }
            return redeemed
        }
    }

    func setLinkAccess(_ node: String, _ mode: String, _ role: ShareRole) async throws -> LinkSharing {
        try server.sync {
            try ownerOnly(node)
            if mode == "link" && !state.enabled { throw refusal("sharing_disabled") }
            var link = state.links[node] ?? LinkSharing(mode: "restricted", role: .viewer, key: String(repeating: "k", count: 22))
            link.mode = mode
            link.role = role
            state.links[node] = link
            let linkMembers = state.members.filter { $0.node == node && $0.source == "link" }
            if mode == "restricted" {
                state.members.removeAll { $0.node == node && $0.source == "link" }
                if !linkMembers.isEmpty { server.rotate(server.boardsUnder(node)) }
            } else {
                for index in state.members.indices where state.members[index].node == node && state.members[index].source == "link" {
                    state.members[index].role = role
                }
                if role == .viewer, linkMembers.contains(where: { $0.role == .editor }) { server.rotate(server.boardsUnder(node)) }
            }
            return link
        }
    }

    func resetLink(_ node: String) async throws -> LinkSharing {
        try server.sync {
            try ownerOnly(node)
            var link = state.links[node] ?? LinkSharing(mode: "restricted", role: .viewer, key: "")
            link.key = String(createId().replacingOccurrences(of: "-", with: "").prefix(22))
            state.links[node] = link
            return link
        }
    }

    func getSharing(_ node: String) async throws -> LinkSharing {
        try server.sync {
            try ownerOnly(node)
            let link = state.links[node] ?? LinkSharing(mode: "restricted", role: .viewer, key: String(repeating: "k", count: 22))
            state.links[node] = link
            return link
        }
    }

    func openNodeLink(_ node: String, _ key: String) async throws -> OpenedLink {
        try server.enter("openNodeLink")
        return try server.sync {
            try profileRequired()
            guard let row = server.nodes[node], !row.deleted else { throw notFound }
            if let role = server.role(node, user) { return OpenedLink(nodeId: node, kind: row.kind, role: role) }
            guard let link = state.links[node], link.mode == "link", link.key == key else { throw notFound }
            guard state.enabled else { throw refusal("sharing_disabled") }
            guard server.active(server.ownerOf(node)) else { throw refusal("sharing_paused") }
            state.clock += 1
            state.members.append(.init(node: node, user: user, role: link.role, source: "link", created: state.clock))
            return OpenedLink(nodeId: node, kind: row.kind, role: link.role)
        }
    }

    func leaveNode(_ node: String) async throws {
        try server.enter("leaveNode")
        server.sync { state.members.removeAll { $0.node == node && $0.user == user } }
    }

    func setMemberRole(_ node: String, _ member: String, _ role: ShareRole) async throws {
        try server.sync {
            try ownerOnly(node)
            for index in state.members.indices where state.members[index].node == node && state.members[index].user == member {
                if state.members[index].role == .editor && role == .viewer { server.rotate(server.boardsUnder(node)) }
                state.members[index].role = role
            }
        }
    }

    func removeMember(_ node: String, _ member: String) async throws {
        try server.sync {
            try ownerOnly(node)
            state.members.removeAll { $0.node == node && $0.user == member }
            server.rotate(server.boardsUnder(node))
        }
    }

    func markNodeOpened(_ node: String) async throws {
        server.sync {
            let ids = Set(server.scope(node))
            for index in state.members.indices where state.members[index].user == user && ids.contains(state.members[index].node) {
                if state.members[index].opened == nil { state.members[index].opened = isoString() }
            }
        }
    }

    func nodePeople(_ node: String) async throws -> [SharePerson] {
        server.sync {
            guard let role = server.role(node, user), let owner = server.ownerOf(node) else { return [] }
            let isOwner = role == .owner
            var out = [SharePerson(userId: owner, displayName: state.profiles[owner]?.displayName, role: .owner, status: "owner")]
            for member in state.members where member.node == node {
                if !isOwner && member.opened == nil { continue }
                out.append(SharePerson(
                    userId: member.user, displayName: member.opened == nil ? nil : state.profiles[member.user]?.displayName, role: member.role,
                    source: member.source, email: isOwner ? state.emails[member.user] : nil, status: member.opened == nil ? "invited" : "member"
                ))
            }
            if isOwner {
                for invite in state.invites where invite.node == node && invite.open {
                    out.append(SharePerson(userId: nil, role: invite.role, email: invite.email, status: "invited", inviteId: invite.id))
                }
            }
            return out
        }
    }

    func sharedWithMe() async throws -> [SharedEntry] {
        try server.enter("sharedWithMe")
        return server.sync {
            state.members.filter { $0.user == user }.compactMap { member -> SharedEntry? in
                guard let row = server.nodes[member.node], !row.deleted, let owner = server.ownerOf(member.node), owner != user else { return nil }
                let above = server.scope(member.node).dropLast()
                if above.contains(where: { node in state.members.contains { $0.user == user && $0.node == node } }) { return nil }
                return SharedEntry(
                    nodeId: row.id, kind: row.kind, title: row.name, role: member.role, source: member.source,
                    state: server.active(owner) ? "ok" : "paused", ownerId: owner, ownerName: state.profiles[owner]?.displayName,
                    sharedAt: isoString(1_700_000_000_000 + member.created * 1000), openedAt: member.opened, lastOpenedAt: member.opened
                )
            }
        }
    }

    func ownedShareCounts() async throws -> [String: Int] {
        server.sync {
            var out: [String: Int] = [:]
            for member in state.members where server.ownerOf(member.node) == user { out[member.node, default: 0] += 1 }
            for invite in state.invites where invite.open && server.ownerOf(invite.node) == user { out[invite.node, default: 0] += 1 }
            return out
        }
    }

    func getProfile() async throws -> Profile? { server.sync { state.profiles[user] } }

    /// `get_or_create_author_token`: needs can_edit_board, else 42501.
    func authorToken(_ boardId: String) async throws -> String {
        try server.enter("authorToken")
        return try server.sync {
            guard server.canEdit(boardId, user) else { throw refusal("not allowed", "42501") }
            if let token = state.authorTokens[boardId]?[user] { return token }
            let token = UUID().uuidString.lowercased()
            state.authorTokens[boardId, default: [:]][user] = token
            return token
        }
    }

    /// `comment_authors`: anyone who can read the board sees every token's account.
    func commentAuthors(_ boardId: String) async throws -> [CommentAuthorRow] {
        try server.enter("commentAuthors")
        return server.sync {
            guard server.role(boardId, user) != nil else { return [] }
            return (state.authorTokens[boardId] ?? [:]).filter { !state.deletedUsers.contains($0.key) }.map { owner, token in
                CommentAuthorRow(token: token, userId: owner, displayName: state.profiles[owner]?.displayName, colour: state.profiles[owner]?.colour)
            }.sorted { $0.token < $1.token }
        }
    }

    func saveProfile(_ profile: Profile) async throws { server.sync { state.profiles[user] = profile } }
}
