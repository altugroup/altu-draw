// SPDX-License-Identifier: AGPL-3.0-or-later

import { DEFAULT_COLOUR_PREFS, normalizeColourPrefs, type ColourPrefs } from "../board/quickColours";
import type { ColourBackend } from "../colours";
import type { LocalDb } from "./local";
import type { Outbox } from "./outbox";
import type { PreferencesRow, Remote } from "./remote";

/**
 * The account's preferences: its one row of `user_preferences`
 * (supabase/README.md) — today the quick colours and "My colours"
 * (spec §9.3, §20).
 *
 * Offline first: a change applies at once, is kept in the device's database
 * (`meta` → `preferences`) and queued in the outbox, which sends the whole
 * row (an upsert). The last row to reach the server wins. Catching up takes
 * the server's row unless a change of this device is still waiting to be
 * sent. No row anywhere: the defaults.
 */

const KEY = "preferences";

export const rowOfColourPrefs = (prefs: ColourPrefs): PreferencesRow => ({
  custom_colours: [...prefs.custom],
  quick_colours: [...prefs.quick],
});

const prefsOfRow = (row: PreferencesRow): ColourPrefs =>
  normalizeColourPrefs({ custom: row.custom_colours, quick: row.quick_colours });

const sameRow = (a: PreferencesRow, b: PreferencesRow) =>
  a.quick_colours.join() === b.quick_colours.join() && a.custom_colours.join() === b.custom_colours.join();

export class PreferencesStore implements ColourBackend {
  private prefs: ColourPrefs = DEFAULT_COLOUR_PREFS;
  private readonly listeners = new Set<() => void>();
  private refreshing: Promise<void> | null = null;
  /** Serialises local writes, so the database ends with the latest change. */
  private queue: Promise<unknown> = Promise.resolve();

  constructor(
    private readonly db: LocalDb,
    private readonly remote: Remote,
    private readonly outbox: Outbox
  ) {}

  async load() {
    const row = await this.db.get<PreferencesRow>("meta", KEY);
    if (row) this.publish(prefsOfRow(row));
  }

  private publish(next: ColourPrefs) {
    this.prefs = next;
    for (const listener of this.listeners) listener();
  }

  get = () => this.prefs;

  subscribe = (listener: () => void) => {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  };

  set(next: ColourPrefs) {
    const prefs = normalizeColourPrefs(next);
    const row = rowOfColourPrefs(prefs);
    if (sameRow(row, rowOfColourPrefs(this.prefs))) return;
    this.publish(prefs);
    const run = this.queue.then(async () => {
      // Only the newest unsent row matters: older ones are dropped.
      await this.outbox.discard((entry) => entry.op.t === "preferences" && !entry.failed && entry.tries === 0);
      await this.db.write([{ key: KEY, store: "meta", value: row }, ...this.outbox.queue([{ row, t: "preferences" }])]);
      void this.outbox.flush();
    });
    this.queue = run.catch((error) => console.error("[preferences] save failed", error));
  }

  /** Take the server's row, unless a change of this device is still waiting. */
  refresh(): Promise<void> {
    this.refreshing ??= this.reload().finally(() => {
      this.refreshing = null;
    });
    return this.refreshing;
  }

  private async reload() {
    const server = await this.remote.getPreferences();
    if (!server) return;
    await this.queue;
    if (this.outbox.pendingOps().some((op) => op.t === "preferences")) return;
    if (sameRow(server, rowOfColourPrefs(this.prefs))) return;
    await this.db.write([{ key: KEY, store: "meta", value: { custom_colours: server.custom_colours, quick_colours: server.quick_colours } }]);
    this.publish(prefsOfRow(server));
  }
}
