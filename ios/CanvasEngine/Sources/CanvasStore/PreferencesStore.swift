// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import Foundation

/// The account's preferences: its one row of `user_preferences`
/// (supabase/README.md) — today the quick colours and My colours (spec §9.3,
/// §20). Mirrors web/src/app/_lib/store/preferences.ts.
///
/// Offline first: a change applies at once, is kept in the device's database
/// (`meta` → `preferences`) and queued in the outbox, which sends the whole
/// row (an upsert). The last row to reach the server wins. Catching up takes
/// the server's row unless a change of this device is still waiting to be
/// sent. No row anywhere: the defaults.

private let KEY = "preferences"

public func rowOfColourPrefs(_ prefs: ColourPrefs) -> PreferencesRow {
    PreferencesRow(custom_colours: prefs.custom, quick_colours: prefs.quick)
}

func prefsOfRow(_ row: PreferencesRow) -> ColourPrefs {
    normalizeColourPrefs(["custom": row.custom_colours, "quick": row.quick_colours])
}

@MainActor
public final class PreferencesStore {
    public private(set) var prefs = DEFAULT_COLOUR_PREFS
    private var listeners: [Int: () -> Void] = [:]
    private var nextListener = 0
    private var refreshing: Task<Void, Error>?
    /// The last local write (tests wait on it).
    public private(set) var lastCommit: Task<Void, Never>?

    private let db: DbQueue
    private let remote: Remote
    private let outbox: Outbox

    public init(db: DbQueue, remote: Remote, outbox: Outbox) {
        self.db = db
        self.remote = remote
        self.outbox = outbox
    }

    public func load() async {
        if let row = await db.get(PreferencesRow.self, .meta, KEY) { publish(prefsOfRow(row)) }
    }

    private func publish(_ next: ColourPrefs) {
        prefs = next
        for listener in listeners.values { listener() }
    }

    public func get() -> ColourPrefs { prefs }

    public func subscribe(_ listener: @escaping () -> Void) -> () -> Void {
        nextListener += 1
        let id = nextListener
        listeners[id] = listener
        return { [weak self] in self?.listeners[id] = nil }
    }

    /// Apply at once, keep on the device, send when online.
    public func set(_ next: ColourPrefs) {
        let clean = normalizeColourPrefs(["custom": next.custom, "quick": next.quick])
        if clean == prefs { return }
        publish(clean)
        let row = rowOfColourPrefs(clean)
        let writes = [Write.put(.meta, KEY, row)] + outbox.queue([.preferences(row: row)])
        let db = self.db
        let outbox = self.outbox
        let previous = lastCommit
        lastCommit = Task { @MainActor in
            await previous?.value
            do {
                try await db.write(writes)
                await outbox.flush()
            } catch {
                NSLog("Altu Draw: saving the preferences failed: \(error)")
            }
        }
    }

    /// Take the server's row, unless a change of this device is still waiting.
    public func refresh() async throws {
        if let refreshing {
            try await refreshing.value
            return
        }
        let task = Task { @MainActor in
            defer { self.refreshing = nil }
            try await self.reload()
        }
        refreshing = task
        try await task.value
    }

    private func reload() async throws {
        guard let server = try await remote.getPreferences() else { return }
        await lastCommit?.value
        if outbox.pendingOps().contains(where: { if case .preferences = $0 { return true } else { return false } }) { return }
        let next = prefsOfRow(server)
        if next == prefs { return }
        try await db.write([Write.put(.meta, KEY, PreferencesRow(custom_colours: server.custom_colours, quick_colours: server.quick_colours))])
        publish(next)
    }
}
