// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// The sharing functions of spec/collaboration.md §2.8 over PostgREST, the
/// same calls the web's store/remote.ts makes with supabase-js.
extension SupabaseRemote {
    private func json(_ data: Data) -> [String: Any] {
        ((try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) as? [String: Any]) ?? [:]
    }

    public func sharingConfig() async throws -> SharingConfig {
        let data = try await send(
            "GET", "/rest/v1/app_config", query: [("select", "sharing_enabled,share_max_members,share_max_live_editors,realtime_tuning"), ("limit", "1")]
        )
        guard let row = rows(data).first else { return SharingConfig() }
        return SharingConfig(
            sharingEnabled: row["sharing_enabled"] as? Bool ?? false,
            shareMaxMembers: (row["share_max_members"] as? NSNumber)?.intValue,
            tuning: RealtimeTuning(json: row["realtime_tuning"] as? [String: Any] ?? [:]),
            shareMaxLiveEditors: row.keys.contains("share_max_live_editors") ? (row["share_max_live_editors"] as? NSNumber)?.intValue : 10
        )
    }

    public func boardAccess(_ boardId: String) async throws -> BoardAccess {
        BoardAccess(json: json(try await rpc("board_access", ["p_board_id": boardId])))
    }

    public func inviteToNode(_ node: String, _ email: String, _ role: ShareRole) async throws -> String {
        let answer = json(try await rpc("invite_to_node", ["p_node": node, "p_email": email, "p_role": role.rawValue]))
        return answer["inviteId"] as? String ?? ""
    }

    public func cancelInvite(_ invite: String) async throws {
        _ = try await rpc("cancel_invite", ["p_invite": invite])
    }

    public func redeemInvites() async throws -> Int {
        let data = try await rpc("redeem_invites", [:])
        return ((try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) as? NSNumber)?.intValue ?? 0
    }

    public func setLinkAccess(_ node: String, _ mode: String, _ role: ShareRole) async throws -> LinkSharing {
        LinkSharing(json: json(try await rpc("set_link_access", ["p_node": node, "p_mode": mode, "p_role": role.rawValue])))
    }

    public func resetLink(_ node: String) async throws -> LinkSharing {
        LinkSharing(json: json(try await rpc("reset_link", ["p_node": node])))
    }

    public func getSharing(_ node: String) async throws -> LinkSharing {
        LinkSharing(json: json(try await rpc("get_sharing", ["p_node": node])))
    }

    public func openNodeLink(_ node: String, _ key: String) async throws -> OpenedLink {
        let answer = json(try await rpc("open_node_link", ["p_node": node, "p_key": key]))
        return OpenedLink(
            nodeId: answer["nodeId"] as? String ?? node, kind: NodeKind(rawValue: answer["kind"] as? String ?? "") ?? .canvas,
            role: ShareRole(rawValue: answer["role"] as? String ?? "") ?? .viewer
        )
    }

    public func leaveNode(_ node: String) async throws {
        _ = try await rpc("leave_node", ["p_node": node])
    }

    public func setMemberRole(_ node: String, _ user: String, _ role: ShareRole) async throws {
        _ = try await rpc("set_member_role", ["p_node": node, "p_user": user, "p_role": role.rawValue])
    }

    public func removeMember(_ node: String, _ user: String) async throws {
        _ = try await rpc("remove_member", ["p_node": node, "p_user": user])
    }

    public func markNodeOpened(_ node: String) async throws {
        _ = try await rpc("mark_node_opened", ["p_node": node])
    }

    public func nodePeople(_ node: String) async throws -> [SharePerson] {
        var people = rows(try await rpc("node_people", ["p_node": node])).compactMap(SharePerson.init(json:))
        // The owner cancels a pending invite by its id: node_invites is
        // readable by the node's owner only (no rows for anyone else).
        guard people.contains(where: { $0.invited && $0.userId == nil }) else { return people }
        let data = try await send(
            "GET", "/rest/v1/node_invites",
            query: [
                ("select", "id,email_normalised"), ("node_id", "eq.\(node)"), ("accepted_at", "is.null"), ("cancelled_at", "is.null"),
            ]
        )
        var ids: [String: String] = [:]
        for row in rows(data) {
            if let email = row["email_normalised"] as? String, let id = row["id"] as? String { ids[email] = id }
        }
        for index in people.indices where people[index].invited && people[index].userId == nil {
            people[index].inviteId = people[index].email.flatMap { ids[$0] }
        }
        return people
    }

    public func authorToken(_ boardId: String) async throws -> String {
        let data = try await rpc("get_or_create_author_token", ["p_board_id": boardId])
        return ((try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) as? String) ?? ""
    }

    public func commentAuthors(_ boardId: String) async throws -> [CommentAuthorRow] {
        rows(try await rpc("comment_authors", ["p_board_id": boardId])).compactMap { row in
            guard let token = row["token"] as? String, let userId = row["user_id"] as? String else { return nil }
            return CommentAuthorRow(token: token, userId: userId, displayName: row["display_name"] as? String, colour: (row["colour"] as? NSNumber)?.intValue)
        }
    }

    public func shareSuggestions(_ prefix: String) async throws -> [(email: String, displayName: String?)] {
        rows(try await rpc("share_suggestions", ["p_prefix": prefix])).compactMap { row in
            guard let email = row["email"] as? String else { return nil }
            return (email, row["display_name"] as? String)
        }
    }

    public func sharedWithMe() async throws -> [SharedEntry] {
        rows(try await rpc("shared_with_me", [:])).compactMap(SharedEntry.init(json:))
    }

    public func ownedShareCounts() async throws -> [String: Int] {
        var out: [String: Int] = [:]
        for row in rows(try await rpc("owned_share_counts", [:])) {
            if let id = row["node_id"] as? String { out[id] = (row["people"] as? NSNumber)?.intValue ?? 0 }
        }
        return out
    }

    public func getProfile() async throws -> Profile? {
        let data = try await send("GET", "/rest/v1/profiles", query: [("select", "display_name,colour"), ("limit", "1")])
        guard let row = rows(data).first, let name = row["display_name"] as? String else { return nil }
        return Profile(displayName: name, colour: (row["colour"] as? NSNumber)?.intValue ?? 0)
    }

    public func saveProfile(_ profile: Profile) async throws {
        // user_id defaults to auth.uid() on insert; the row is the caller's own (RLS).
        _ = try await send(
            "POST", "/rest/v1/profiles", query: [("on_conflict", "user_id")],
            json: ["display_name": profile.displayName, "colour": profile.colour],
            headers: ["Prefer": "resolution=merge-duplicates,return=minimal"]
        )
    }
}
