// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Reporting and blocking (spec/collaboration.md §13, App Store guideline
/// 1.2): reports of boards, comments and people, and blocks. The server side
/// is supabase/migrations/20261205090000_report_block.sql. Mirrors the web's
/// store (shareRemote.ts, sharing.ts).

/// A report's reason, in the order the sheet lists them (§13.1).
public enum ReportReason: String, CaseIterable, Codable, Sendable {
    case spam, harassment, sexual, violence, illegal, other
}

/// What is reported: a board, a comment on it, or a person seen on it.
public struct AbuseReport: Equatable, Sendable {
    public var boardId: String
    public var itemId: String?
    public var reportedUserId: String?
    public var reason: ReportReason
    public var details: String?

    public init(boardId: String, itemId: String? = nil, reportedUserId: String? = nil, reason: ReportReason, details: String? = nil) {
        self.boardId = boardId
        self.itemId = itemId
        self.reportedUserId = reportedUserId
        self.reason = reason
        self.details = details
    }
}

/// The longest a report's details may be (§13.1), in characters.
public let REPORT_DETAILS_MAX = 1000

/// How sending a report ended.
public enum ReportOutcome: Equatable, Sendable {
    case sent
    case offline
    /// `PT429 report_rate_limited`: 20 in 24 hours.
    case rateLimited
    case failed
}

/// A row of `blocked_users()`.
public struct BlockedUser: Equatable, Sendable, Identifiable {
    public var userId: String
    public var displayName: String?
    public var colour: Int?
    public var blockedAt: String?

    public var id: String { userId }

    public init(userId: String, displayName: String? = nil, colour: Int? = nil, blockedAt: String? = nil) {
        self.userId = userId
        self.displayName = displayName
        self.colour = colour
        self.blockedAt = blockedAt
    }
}

/// Which outcome a failed report call is.
public func reportOutcome(_ error: Error) -> ReportOutcome {
    guard let remote = error as? RemoteError else { return .offline }
    // PT429 answers HTTP 429, which `classify` counts as "try later".
    if remote.code == "PT429" || remote.message == "report_rate_limited" { return .rateLimited }
    if remote.failure == .offline { return .offline }
    return .failed
}

extension SupabaseRemote {
    public func reportAbuse(_ report: AbuseReport) async throws {
        var row: [String: Any] = ["board_id": report.boardId, "reason": report.reason.rawValue]
        if let item = report.itemId { row["item_id"] = item }
        if let user = report.reportedUserId { row["reported_user_id"] = user }
        if let details = report.details?.trimmingCharacters(in: .whitespacesAndNewlines), !details.isEmpty {
            row["details"] = String(details.prefix(REPORT_DETAILS_MAX))
        }
        // Insert only: there is no select grant, so nothing may come back.
        _ = try await send("POST", "/rest/v1/abuse_reports", json: row, headers: ["Prefer": "return=minimal"])
    }

    public func blockUser(_ user: String) async throws {
        _ = try await rpc("block_user", ["p_user": user])
    }

    public func unblockUser(_ user: String) async throws {
        _ = try await rpc("unblock_user", ["p_user": user])
    }

    public func blockedUsers() async throws -> [BlockedUser] {
        rows(try await rpc("blocked_users", [:])).compactMap { row in
            guard let id = row["user_id"] as? String else { return nil }
            return BlockedUser(
                userId: id, displayName: row["display_name"] as? String, colour: (row["colour"] as? NSNumber)?.intValue,
                blockedAt: row["blocked_at"] as? String
            )
        }
    }
}

extension Account {
    /// Send a report (§13.1).
    public func report(_ report: AbuseReport) async -> ReportOutcome {
        do {
            try await remote.reportAbuse(report)
            return .sent
        } catch {
            return reportOutcome(error)
        }
    }

    /// Block someone (§13.2): the server leaves their boards and removes them
    /// from this account's; here their shares are dropped from the device, and
    /// an open board of theirs closes as after losing access (§8.1).
    public func block(_ user: String) async throws {
        let open = boards.activeId
        let openOwned = open.map { shared.isShared($0) && shared.ownerOf($0) == user } ?? false
        try await remote.blockUser(user)
        blockedIds.insert(user)
        if let open, openOwned {
            live.close(open)
            onNotice?(.accessLost(open))
        }
        await refreshShares()
        if let open, openOwned { await shared.lost(open) }
    }

    public func unblock(_ user: String) async throws {
        try await remote.unblockUser(user)
        blockedIds.remove(user)
    }

    /// The blocked people, newest first; also remembered for "Also block" (§13.1).
    public func blockedUsers() async throws -> [BlockedUser] {
        let list = try await remote.blockedUsers()
        blockedIds = Set(list.map(\.userId))
        return list
    }
}
