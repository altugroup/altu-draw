// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Everything the store asks of the backend (supabase/README.md), as one
/// small interface: the Supabase implementation (SupabaseRemote.swift), and
/// a fake for unit tests. Bodies are bytes here; how they travel is the
/// implementation's business. Mirrors web/src/app/_lib/store/remote.ts.

public enum NodeKind: String, Codable, Sendable {
    case folder, canvas
}

/// A row of `library_nodes`, with the server's column names.
public struct NodeRow: Codable, Equatable, Sendable {
    public var created_at: String
    public var deleted: Bool
    /// When it went into the Trash (set by the server); absent on a row this device has just changed.
    public var deleted_at: String?
    public var id: String
    public var kind: NodeKind
    public var name: String
    public var parent_id: String?
    public var sort_order: Double
    public var updated_at: String
    /// The account the node belongs to (collaboration §2.3): a row of
    /// someone else's shared tree has theirs. Nil on rows stored before
    /// sharing, which are always the account's own.
    public var owner_id: String?

    public init(
        created_at: String, deleted: Bool, deleted_at: String? = nil, id: String, kind: NodeKind, name: String, parent_id: String?,
        sort_order: Double, updated_at: String, owner_id: String? = nil
    ) {
        self.owner_id = owner_id
        self.created_at = created_at
        self.deleted = deleted
        self.deleted_at = deleted_at
        self.id = id
        self.kind = kind
        self.name = name
        self.parent_id = parent_id
        self.sort_order = sort_order
        self.updated_at = updated_at
    }
}

/// A change of some fields of a node. `parent_id` set to `.some(nil)` moves
/// the node to the top level.
public struct NodePatch: Codable, Equatable, Sendable {
    public var deleted: Bool?
    public var name: String?
    public var parent_id: String??
    public var sort_order: Double?

    public init(deleted: Bool? = nil, name: String? = nil, parent_id: String?? = nil, sort_order: Double? = nil) {
        self.deleted = deleted
        self.name = name
        self.parent_id = parent_id
        self.sort_order = sort_order
    }

    public var isEmpty: Bool { deleted == nil && name == nil && parent_id == nil && sort_order == nil }

    private enum Keys: String, CodingKey {
        case deleted, name, parent_id, sort_order, has_parent
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        deleted = try values.decodeIfPresent(Bool.self, forKey: .deleted)
        name = try values.decodeIfPresent(String.self, forKey: .name)
        sort_order = try values.decodeIfPresent(Double.self, forKey: .sort_order)
        if try values.decodeIfPresent(Bool.self, forKey: .has_parent) == true {
            parent_id = .some(try values.decodeIfPresent(String.self, forKey: .parent_id))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: Keys.self)
        try values.encodeIfPresent(deleted, forKey: .deleted)
        try values.encodeIfPresent(name, forKey: .name)
        try values.encodeIfPresent(sort_order, forKey: .sort_order)
        if let parent_id {
            try values.encode(true, forKey: .has_parent)
            try values.encodeIfPresent(parent_id, forKey: .parent_id)
        }
    }

    /// The JSON PostgREST takes: only the fields that change.
    public var json: [String: Any] {
        var out: [String: Any] = [:]
        if let deleted { out["deleted"] = deleted }
        if let name { out["name"] = name }
        if let sort_order { out["sort_order"] = sort_order }
        if let parent_id { out["parent_id"] = parent_id ?? NSNull() as Any }
        return out
    }

    func applied(to row: NodeRow) -> NodeRow {
        var next = row
        if let deleted { next.deleted = deleted }
        if let name { next.name = name }
        if let sort_order { next.sort_order = sort_order }
        if let parent_id { next.parent_id = parent_id }
        return next
    }
}

/// The account's row of `user_preferences` (spec §9.3): sent whole, the
/// server sets `updated_at`.
public struct PreferencesRow: Codable, Equatable, Sendable {
    public var custom_colours: [String]
    public var quick_colours: [String]
    public var updated_at: String?

    public init(custom_colours: [String], quick_colours: [String], updated_at: String? = nil) {
        self.custom_colours = custom_colours
        self.quick_colours = quick_colours
        self.updated_at = updated_at
    }
}

/// A row of `stickers`.
public struct StickerRow: Codable, Equatable, Sendable {
    /// The sticker's content message (spec/board-format.md §8.2).
    public var body: Data
    public var created_at: String
    public var deleted: Bool
    public var file_hashes: [String]
    public var height: Double
    public var id: String
    public var number: Int
    public var updated_at: String
    public var width: Double

    public init(
        body: Data, created_at: String, deleted: Bool, file_hashes: [String], height: Double, id: String, number: Int, updated_at: String,
        width: Double
    ) {
        self.body = body
        self.created_at = created_at
        self.deleted = deleted
        self.file_hashes = file_hashes
        self.height = height
        self.id = id
        self.number = number
        self.updated_at = updated_at
        self.width = width
    }
}

public enum ChangeKind: String, Sendable {
    case snapshot, patch
}

public struct Change: Sendable {
    public var body: [UInt8]
    public var kind: ChangeKind
    public var seq: Int

    public init(body: [UInt8], kind: ChangeKind, seq: Int) {
        self.body = body
        self.kind = kind
        self.seq = seq
    }
}

public struct UnusedFile: Sendable {
    public var ext: String
    public var hash: String
    public var path: String

    public init(ext: String, hash: String, path: String) {
        self.ext = ext
        self.hash = hash
        self.path = path
    }
}

/// `get_billing_state()` (docs/billing-contract.md).
public struct BillingState: Codable, Equatable, Sendable {
    public struct Limits: Codable, Equatable, Sendable {
        public var max_bytes: Double?
        public var max_canvases: Int?

        public init(max_bytes: Double? = nil, max_canvases: Int? = nil) {
            self.max_bytes = max_bytes
            self.max_canvases = max_canvases
        }
    }

    public struct Usage: Codable, Equatable, Sendable {
        public var bytes: Double
        public var canvases: Int

        public init(bytes: Double = 0, canvases: Int = 0) {
            self.bytes = bytes
            self.canvases = canvases
        }
    }

    public var billing_enabled: Bool
    public var entitled: Bool
    public var limits: Limits
    public var period_end: String?
    public var product_id: String?
    /// The canvases (also ones in the Trash) that are read-only on the free
    /// plan: open, export, move and delete work; content and name do not change.
    public var read_only_canvases: [String]?
    /// When the read-only set was chosen; nil when nothing is read-only.
    public var frozen_at: String?
    public var source: String?
    public var status: String?
    public var trial_eligible: Bool
    public var usage: Usage
    public var will_renew: Bool

    public init(
        billing_enabled: Bool, entitled: Bool, limits: Limits = Limits(), period_end: String? = nil, product_id: String? = nil,
        read_only_canvases: [String]? = nil, frozen_at: String? = nil, source: String? = nil, status: String? = nil,
        trial_eligible: Bool = false, usage: Usage = Usage(), will_renew: Bool = false
    ) {
        self.billing_enabled = billing_enabled
        self.entitled = entitled
        self.limits = limits
        self.period_end = period_end
        self.product_id = product_id
        self.read_only_canvases = read_only_canvases
        self.frozen_at = frozen_at
        self.source = source
        self.status = status
        self.trial_eligible = trial_eligible
        self.usage = usage
        self.will_renew = will_renew
    }
}

/// The server refuses with this code when a free-plan limit is reached.
public let PLAN_LIMIT_CODE = "PT402"
/// The server refuses a change to a read-only canvas with this code (message `board_read_only`).
public let READ_ONLY_CODE = "PT403"

/// Why a request failed, which decides what the outbox does with it:
/// - `offline`: the server was not reached, or had a passing problem — retry;
/// - `auth`: the session is missing or expired — retry after signing in;
/// - `rejected`: the server refused it for good — set it aside.
public enum RemoteFailure: String, Sendable {
    case offline, auth, rejected
}

public struct RemoteError: Error, Equatable, Sendable, LocalizedError {
    public var failure: RemoteFailure
    public var message: String
    public var code: String?

    public init(_ failure: RemoteFailure, _ message: String, _ code: String? = nil) {
        self.failure = failure
        self.message = message
        self.code = code
    }

    public var errorDescription: String? { message }
}

public protocol Remote: AnyObject, Sendable {
    func appendPatch(_ boardId: String, _ patchId: String, _ body: [UInt8]) async throws -> Int
    /// The account's plan, limits and usage.
    func billingState() async throws -> BillingState
    /// The snapshot (when newer than `afterSeq`) and every patch after it.
    func boardChanges(_ boardId: String, _ afterSeq: Int) async throws -> [Change]
    func compactBoard(_ boardId: String, _ snapshot: [UInt8], _ seq: Int) async throws -> Bool
    /// Hard delete (purge): cascades to the board, its patches and file rows.
    func deleteNode(_ id: String) async throws
    /// The file's bytes, or nil when the server does not have it.
    func downloadFile(_ path: String) async throws -> Data?
    func fileExists(_ path: String) async throws -> Bool
    /// Remove the board's `board_files` rows for files it no longer shows:
    /// every hash not in `keep`, recorded before `before` (an ISO time).
    func forgetBoardFiles(_ boardId: String, _ keep: [String], _ before: String) async throws
    /// Create a folder or canvas. A row that already exists is left alone.
    func insertNode(_ row: NodeRow) async throws
    func listNodes() async throws -> [NodeRow]
    func listStickers() async throws -> [StickerRow]
    /// `owner` is the board's owner (collaboration §2.12): the file is in their folder.
    func recordBoardFile(_ boardId: String, _ hash: String, _ ext: String, _ byteSize: Int, owner: String?) async throws
    func removeFiles(_ paths: [String]) async throws
    func unusedBoardFiles(_ boardId: String, _ keep: [String]) async throws -> [UnusedFile]
    func updateNode(_ id: String, _ patch: NodePatch) async throws
    /// Add the file. One that is already there (409) is the same file.
    func uploadFile(_ path: String, _ bytes: Data, _ contentType: String) async throws
    func upsertSticker(_ row: StickerRow) async throws
    /// The account's preferences row, or nil when it has none yet.
    func getPreferences() async throws -> PreferencesRow?
    /// Write the account's preferences row (insert or replace).
    func upsertPreferences(_ row: PreferencesRow) async throws

    // ── Sharing (spec/collaboration.md §2.8) ────────────────────────────
    /// `app_config`'s sharing columns.
    func sharingConfig() async throws -> SharingConfig
    func boardAccess(_ boardId: String) async throws -> BoardAccess
    /// Returns the invite's id.
    func inviteToNode(_ node: String, _ email: String, _ role: ShareRole) async throws -> String
    func cancelInvite(_ invite: String) async throws
    func redeemInvites() async throws -> Int
    func setLinkAccess(_ node: String, _ mode: String, _ role: ShareRole) async throws -> LinkSharing
    func resetLink(_ node: String) async throws -> LinkSharing
    func getSharing(_ node: String) async throws -> LinkSharing
    func openNodeLink(_ node: String, _ key: String) async throws -> OpenedLink
    func leaveNode(_ node: String) async throws
    func setMemberRole(_ node: String, _ user: String, _ role: ShareRole) async throws
    func removeMember(_ node: String, _ user: String) async throws
    func markNodeOpened(_ node: String) async throws
    /// `node_people`; for the owner with each pending invite's id filled in.
    func nodePeople(_ node: String) async throws -> [SharePerson]
    func shareSuggestions(_ prefix: String) async throws -> [(email: String, displayName: String?)]
    func sharedWithMe() async throws -> [SharedEntry]
    func ownedShareCounts() async throws -> [String: Int]
    /// This account's author token on a board (collaboration §7.6.2); needs edit access.
    func authorToken(_ boardId: String) async throws -> String
    /// `comment_authors`: every author token on the board and whose it is.
    func commentAuthors(_ boardId: String) async throws -> [CommentAuthorRow]
    /// The account's own `profiles` row, or nil when it has none yet.
    func getProfile() async throws -> Profile?
    func saveProfile(_ profile: Profile) async throws

    // ── Reporting and blocking (spec/collaboration.md §13) ──────────────
    /// Insert into `abuse_reports` (no answer comes back).
    func reportAbuse(_ report: AbuseReport) async throws
    func blockUser(_ user: String) async throws
    func unblockUser(_ user: String) async throws
    func blockedUsers() async throws -> [BlockedUser]
}

/// A server without sharing (an older fake): every sharing call is refused
/// as `sharing_disabled`, and the flag reads as off.
extension Remote {
    private var unsupported: RemoteError { RemoteError(.rejected, "sharing_disabled", "PT403") }
    public func sharingConfig() async throws -> SharingConfig { SharingConfig() }
    public func boardAccess(_ boardId: String) async throws -> BoardAccess { throw unsupported }
    public func inviteToNode(_ node: String, _ email: String, _ role: ShareRole) async throws -> String { throw unsupported }
    public func cancelInvite(_ invite: String) async throws { throw unsupported }
    public func redeemInvites() async throws -> Int { 0 }
    public func setLinkAccess(_ node: String, _ mode: String, _ role: ShareRole) async throws -> LinkSharing { throw unsupported }
    public func resetLink(_ node: String) async throws -> LinkSharing { throw unsupported }
    public func getSharing(_ node: String) async throws -> LinkSharing { throw unsupported }
    public func openNodeLink(_ node: String, _ key: String) async throws -> OpenedLink { throw unsupported }
    public func leaveNode(_ node: String) async throws { throw unsupported }
    public func setMemberRole(_ node: String, _ user: String, _ role: ShareRole) async throws { throw unsupported }
    public func removeMember(_ node: String, _ user: String) async throws { throw unsupported }
    public func markNodeOpened(_ node: String) async throws {}
    public func nodePeople(_ node: String) async throws -> [SharePerson] { [] }
    public func shareSuggestions(_ prefix: String) async throws -> [(email: String, displayName: String?)] { [] }
    public func sharedWithMe() async throws -> [SharedEntry] { [] }
    public func ownedShareCounts() async throws -> [String: Int] { [:] }
    public func authorToken(_ boardId: String) async throws -> String { throw unsupported }
    public func commentAuthors(_ boardId: String) async throws -> [CommentAuthorRow] { [] }
    public func getProfile() async throws -> Profile? { nil }
    public func saveProfile(_ profile: Profile) async throws { throw unsupported }
    public func reportAbuse(_ report: AbuseReport) async throws { throw unsupported }
    public func blockUser(_ user: String) async throws { throw unsupported }
    public func unblockUser(_ user: String) async throws { throw unsupported }
    public func blockedUsers() async throws -> [BlockedUser] { [] }
}

/// PostgREST answers at most this many rows per request (`max_rows`).
public let PAGE = 1000

private func matches(_ text: String, _ pattern: String) -> Bool {
    text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
}

/// Which kind of failure an answer is. `status` is the HTTP status, nil when
/// there was no answer.
public func classify(code: String?, message: String?, status: Int?) -> RemoteError {
    let text = (message?.isEmpty == false ? message : nil) ?? "request failed"
    if status == 401 || code == "PGRST301" || code == "PGRST303" || code == "28000" || matches(text, "jwt") {
        return RemoteError(.auth, text, code)
    }
    guard let status, status != 0 else { return RemoteError(.offline, text, code) }
    if status == 408 || status == 429 || status >= 500 || matches(text, "failed to fetch|networkerror|load failed|fetch failed") {
        return RemoteError(.offline, text, code)
    }
    return RemoteError(.rejected, text, code)
}
