// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import Foundation

/// The account's plan as the server reports it (`get_billing_state`,
/// docs/billing-contract.md), kept on the device so the app knows it offline.
/// Mirrors web/src/app/_lib/store/billing.ts.
///
/// The server decides: its SQL refuses a board beyond the free plan's limit
/// whatever this says. This copy only lets the app show the paywall before
/// trying, and hide everything about buying when billing is off (a
/// self-hosted copy: `billing_enabled` false, everything unlocked).
@MainActor
public final class BillingStore {
    private static let KEY = "billing"

    /// Nil until the server has been asked once on this device.
    public private(set) var state: BillingState?
    private var refreshing: Task<Void, Error>?

    private let db: DbQueue
    private let remote: Remote
    private let onChange: (BillingState?, BillingState) -> Void

    public init(db: DbQueue, remote: Remote, onChange: @escaping (BillingState?, BillingState) -> Void) {
        self.db = db
        self.remote = remote
        self.onChange = onChange
    }

    public func load() async {
        state = await db.get(BillingState.self, .meta, BillingStore.KEY)
    }

    /// Ask the server. Concurrent calls share one request.
    public func refresh() async throws {
        if let refreshing {
            try await refreshing.value
            return
        }
        let task = Task { @MainActor in
            defer { self.refreshing = nil }
            let next = try await self.remote.billingState()
            let previous = self.state
            self.state = next
            try? await self.db.write([.put(.meta, BillingStore.KEY, next)])
            self.onChange(previous, next)
        }
        refreshing = task
        try await task.value
    }

    /// Whether anything about buying is shown at all.
    public var enabled: Bool { state?.billing_enabled == true }

    /// Whether the free plan's limits apply to this account.
    public var limited: Bool { state.map { $0.billing_enabled && !$0.entitled } ?? false }

    /// Whether the board is read-only on the free plan (the server's list,
    /// as last heard). The server refuses changes to it whatever this says.
    public func isReadOnly(_ id: String) -> Bool {
        limited && (state?.read_only_canvases?.contains(id) ?? false)
    }

    /// Whether `more` boards can be added to `live` existing ones.
    public func canAddCanvases(_ live: Int, _ more: Int = 1) -> Bool {
        guard limited, let max = state?.limits.max_canvases else { return true }
        return live + more <= max
    }
}

/// The id this device stamps its changes with for one account
/// (spec/board-format.md §3): 8 random bytes. Mirrors
/// web/src/app/_lib/store/device.ts.
///
/// An id belongs to **one account on this device** and never outlives it: it
/// is kept in the account's own database (`meta` → `devices`), which sign-out
/// deletes. So a new sign-in — by the same person or by the next one on a
/// shared iPad — starts with a fresh random id, and nothing that identifies
/// the device is left in the app's settings or carried from one account's
/// boards into another's. (The web keeps a short list, one id per open tab;
/// the app is one process and uses one.)
public func acquireDeviceId(_ db: DbQueue) async -> String {
    let known = (await db.get([String].self, .meta, "devices") ?? []).filter(isId)
    if let first = known.first { return first }
    let created = randomId()
    try? await db.write([.put(.meta, "devices", [created])])
    return created
}
