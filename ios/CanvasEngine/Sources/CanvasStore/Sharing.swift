// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Shared boards and folders (spec/collaboration.md, issue #11): what the
/// server's sharing functions answer, as values. The functions themselves are
/// in supabase/migrations/20261204053500_collaboration.sql; the requests are
/// in SupabaseRemote.swift. Mirrors the web's store/sharing.ts.

/// A role on a board or folder (§1.1). The owner is never a member row.
public enum ShareRole: String, Codable, Sendable, Comparable {
    case owner, editor, viewer

    private var rank: Int { self == .owner ? 2 : self == .editor ? 1 : 0 }
    public static func < (a: ShareRole, b: ShareRole) -> Bool { a.rank < b.rank }

    /// Editors and the owner may write (while sharing is active).
    public var canEdit: Bool { self != .viewer }
}

/// `board_access().state` (§2.6).
public enum AccessState: String, Codable, Sendable {
    case ok, read_only, paused, gone
}

/// The board's owner as `board_access` and `shared_with_me` name them.
public struct ShareOwner: Codable, Equatable, Sendable {
    public var userId: String
    public var displayName: String?
    public var colour: Int?

    public init(userId: String, displayName: String? = nil, colour: Int? = nil) {
        self.userId = userId
        self.displayName = displayName
        self.colour = colour
    }
}

/// `board_access(p_board_id)`: what the client needs to show and enforce.
public struct BoardAccess: Codable, Equatable, Sendable {
    public var role: ShareRole?
    public var state: AccessState
    public var title: String?
    public var owner: ShareOwner?
    /// The node the caller's access comes from (nearest first).
    public var shareRoot: String?
    public var liveEligible: Bool
    public var epoch: Int?
    public var tuning: RealtimeTuning

    public init(
        role: ShareRole?, state: AccessState, title: String? = nil, owner: ShareOwner? = nil, shareRoot: String? = nil,
        liveEligible: Bool = true, epoch: Int? = nil, tuning: RealtimeTuning = RealtimeTuning()
    ) {
        self.role = role
        self.state = state
        self.title = title
        self.owner = owner
        self.shareRoot = shareRoot
        self.liveEligible = liveEligible
        self.epoch = epoch
        self.tuning = tuning
    }

    public static let gone = BoardAccess(role: nil, state: .gone, liveEligible: false)

    /// The engine must refuse writes: a viewer, a paused share, a frozen board, or no access.
    public var readOnly: Bool { state != .ok || role == .viewer || role == nil }

    /// From the function's JSON answer.
    public init(json: [String: Any]) {
        role = (json["role"] as? String).flatMap(ShareRole.init(rawValue:))
        state = (json["state"] as? String).flatMap(AccessState.init(rawValue:)) ?? .gone
        title = json["title"] as? String
        if let owner = json["owner"] as? [String: Any], let id = owner["userId"] as? String {
            self.owner = ShareOwner(userId: id, displayName: owner["displayName"] as? String, colour: (owner["colour"] as? NSNumber)?.intValue)
        }
        shareRoot = json["shareRoot"] as? String
        liveEligible = json["liveEligible"] as? Bool ?? false
        epoch = (json["epoch"] as? NSNumber)?.intValue
        tuning = RealtimeTuning(json: json["realtime_tuning"] as? [String: Any] ?? [:])
    }
}

/// A row of `shared_with_me()`: one share root (§1.9). `setAside` is this
/// device's own (§8.2); `gone` marks an entry the server no longer lists that
/// is kept only because of set-aside edits ("Not saved").
public struct SharedEntry: Codable, Equatable, Sendable, Identifiable {
    public var nodeId: String
    public var kind: NodeKind
    public var title: String
    public var role: ShareRole
    /// `email` or `link`.
    public var source: String
    /// `ok` or `paused`.
    public var state: String
    public var ownerId: String
    public var ownerName: String?
    public var ownerColour: Int?
    public var sharedAt: String
    public var openedAt: String?
    public var lastOpenedAt: String?
    public var editedAt: String?
    public var setAside = false
    public var gone = false

    public var id: String { nodeId }
    public var paused: Bool { state == "paused" }
    public var isNew: Bool { openedAt == nil && !gone }

    public init(
        nodeId: String, kind: NodeKind, title: String, role: ShareRole, source: String = "email", state: String = "ok", ownerId: String,
        ownerName: String? = nil, ownerColour: Int? = nil, sharedAt: String, openedAt: String? = nil, lastOpenedAt: String? = nil,
        editedAt: String? = nil
    ) {
        self.nodeId = nodeId
        self.kind = kind
        self.title = title
        self.role = role
        self.source = source
        self.state = state
        self.ownerId = ownerId
        self.ownerName = ownerName
        self.ownerColour = ownerColour
        self.sharedAt = sharedAt
        self.openedAt = openedAt
        self.lastOpenedAt = lastOpenedAt
        self.editedAt = editedAt
    }

    public init?(json row: [String: Any]) {
        guard let id = row["node_id"] as? String, let kind = NodeKind(rawValue: row["kind"] as? String ?? ""),
              let role = ShareRole(rawValue: row["role"] as? String ?? ""), let owner = row["owner_id"] as? String
        else { return nil }
        self.init(
            nodeId: id, kind: kind, title: row["title"] as? String ?? "", role: role, source: row["source"] as? String ?? "email",
            state: row["state"] as? String ?? "ok", ownerId: owner, ownerName: row["owner_name"] as? String,
            ownerColour: (row["owner_colour"] as? NSNumber)?.intValue, sharedAt: row["shared_at"] as? String ?? "",
            openedAt: row["opened_at"] as? String, lastOpenedAt: row["last_opened_at"] as? String, editedAt: row["edited_at"] as? String
        )
    }
}

/// A row of `node_people(p_node)` (§2.8).
public struct SharePerson: Equatable, Sendable, Identifiable {
    public var userId: String?
    public var displayName: String?
    public var colour: Int?
    public var role: ShareRole
    public var source: String?
    /// The folder the access is inherited from; nil when it is on this node.
    public var via: String?
    public var viaName: String?
    /// The owner only sees addresses.
    public var email: String?
    /// `owner`, `member` or `invited`.
    public var status: String
    public var joinedAt: String?
    /// The pending invite's id (owner only); invites have no user.
    public var inviteId: String?

    public var id: String { userId ?? inviteId ?? email ?? UUID().uuidString }
    public var invited: Bool { status == "invited" }

    public init(
        userId: String?, displayName: String? = nil, colour: Int? = nil, role: ShareRole, source: String? = nil, via: String? = nil,
        viaName: String? = nil, email: String? = nil, status: String = "member", joinedAt: String? = nil, inviteId: String? = nil
    ) {
        self.userId = userId
        self.displayName = displayName
        self.colour = colour
        self.role = role
        self.source = source
        self.via = via
        self.viaName = viaName
        self.email = email
        self.status = status
        self.joinedAt = joinedAt
        self.inviteId = inviteId
    }

    public init?(json row: [String: Any]) {
        guard let role = ShareRole(rawValue: row["role"] as? String ?? "") else { return nil }
        self.init(
            userId: row["user_id"] as? String, displayName: row["display_name"] as? String, colour: (row["colour"] as? NSNumber)?.intValue,
            role: role, source: row["source"] as? String, via: row["via"] as? String, viaName: row["via_name"] as? String,
            email: row["email"] as? String, status: row["status"] as? String ?? "member", joinedAt: row["joined_at"] as? String,
            inviteId: row["invite_id"] as? String
        )
    }
}

/// General access of a node (`get_sharing`, `set_link_access`, `reset_link`).
public struct LinkSharing: Equatable, Sendable {
    /// `restricted` or `link`.
    public var mode: String
    public var role: ShareRole
    public var key: String

    public init(mode: String, role: ShareRole, key: String) {
        self.mode = mode
        self.role = role
        self.key = key
    }

    public var anyoneWithLink: Bool { mode == "link" }

    public init(json: [String: Any]) {
        mode = json["mode"] as? String ?? "restricted"
        role = ShareRole(rawValue: json["role"] as? String ?? "") ?? .viewer
        key = json["key"] as? String ?? ""
    }
}

/// `open_node_link`'s answer.
public struct OpenedLink: Equatable, Sendable {
    public var nodeId: String
    public var kind: NodeKind
    public var role: ShareRole

    public init(nodeId: String, kind: NodeKind, role: ShareRole) {
        self.nodeId = nodeId
        self.kind = kind
        self.role = role
    }
}

/// The account's own `profiles` row (§2.1).
public struct Profile: Codable, Equatable, Sendable {
    public var displayName: String
    public var colour: Int

    public init(displayName: String, colour: Int) {
        self.displayName = displayName
        self.colour = colour
    }
}

/// What the client reads of `app_config` for sharing (§2.13, §4.8).
public struct SharingConfig: Codable, Equatable, Sendable {
    /// Off: every sharing control is hidden (the phase-1 flag).
    public var sharingEnabled = false
    public var shareMaxMembers: Int? = 30
    public var tuning = RealtimeTuning()
    /// Live editors at once, owner included (§1.5, §6.1); nil: no limit.
    public var shareMaxLiveEditors: Int? = 10

    public init(sharingEnabled: Bool = false, shareMaxMembers: Int? = 30, tuning: RealtimeTuning = RealtimeTuning(), shareMaxLiveEditors: Int? = 10) {
        self.sharingEnabled = sharingEnabled
        self.shareMaxMembers = shareMaxMembers
        self.tuning = tuning
        self.shareMaxLiveEditors = shareMaxLiveEditors
    }

    private enum CodingKeys: String, CodingKey { case sharingEnabled, shareMaxMembers, tuning, shareMaxLiveEditors }

    /// A copy saved by an older version lacks the newer keys: they take their defaults.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sharingEnabled = try c.decodeIfPresent(Bool.self, forKey: .sharingEnabled) ?? false
        shareMaxMembers = try c.decodeIfPresent(Int.self, forKey: .shareMaxMembers)
        tuning = try c.decodeIfPresent(RealtimeTuning.self, forKey: .tuning) ?? RealtimeTuning()
        shareMaxLiveEditors = c.contains(.shareMaxLiveEditors) ? try c.decodeIfPresent(Int.self, forKey: .shareMaxLiveEditors) : 10
    }
}

/// The sharing errors of §3.4, by `code` and `message`.
public enum ShareError: String, Sendable {
    case planRequired = "plan_required_sharing"
    case planLimitCanvases = "plan_limit_canvases"
    case readOnly = "board_read_only"
    case viewOnly = "board_view_only"
    case paused = "sharing_paused"
    case disabled = "sharing_disabled"
    case ownerOnly = "owner_only"
    case full = "board_full"
    case profileRequired = "profile_required"
    case rateLimited = "invite_rate_limited"
    case notFound = "not_found"
    case offline = "offline"
    case other = "other"

    /// Which one a server answer is.
    public static func of(_ error: Error) -> ShareError {
        guard let remote = error as? RemoteError else { return .other }
        if remote.failure != .rejected { return remote.failure == .offline ? .offline : .other }
        let message = remote.message.lowercased()
        switch remote.code {
        case "P0002": return .notFound
        case "PT402": return message.contains("plan_required_sharing") ? .planRequired : .planLimitCanvases
        case "PT403":
            for candidate in [ShareError.viewOnly, .paused, .disabled, .ownerOnly, .readOnly] where message.contains(candidate.rawValue) {
                return candidate
            }
            return .readOnly
        case "PT409": return .full
        case "PT428": return .profileRequired
        case "PT429": return .rateLimited
        default: return .other
        }
    }
}
