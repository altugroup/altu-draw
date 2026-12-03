// SPDX-License-Identifier: AGPL-3.0-or-later

/** For tests only: the Apple routes' database port, in memory. */

import type { SubscriptionRow } from "../core";
import type { AppleStore } from "./store";

export type MemoryStore = AppleStore & {
  events: Map<string, { extract: Record<string, unknown>; processed: boolean; type: string }>;
  /** Make the next upsert fail once (a database hiccup). */
  failNextUpsert: boolean;
  rows: Map<string, SubscriptionRow>;
  upserts: number;
  users: Set<string>;
};

export function memoryStore(users: string[] = []): MemoryStore {
  const store: MemoryStore = {
    events: new Map(),
    failNextUpsert: false,
    rows: new Map(),
    upserts: 0,
    users: new Set(users),

    async begin(eventId, type, extract) {
      if (store.events.get(eventId)?.processed) return false;
      store.events.set(eventId, { extract, processed: false, type });
      return true;
    },
    async find(originalTransactionId) {
      const row = store.rows.get(originalTransactionId);
      return row ? { ...row } : null;
    },
    async finish(eventId, extract) {
      const event = store.events.get(eventId);
      if (event) store.events.set(eventId, { ...event, extract, processed: true });
    },
    async newestApplied(originalTransactionId) {
      let newest = 0;
      for (const event of store.events.values()) {
        if (!event.processed || event.extract.applied !== true) continue;
        if (event.extract.original_transaction_id !== originalTransactionId) continue;
        newest = Math.max(newest, Number(event.extract.signed_date) || 0);
      }
      return newest;
    },
    async upsert(row) {
      if (store.failNextUpsert) {
        store.failNextUpsert = false;
        throw new Error("database unavailable");
      }
      store.upserts += 1;
      store.rows.set(row.external_id, { ...row });
    },
    async userExists(userId) {
      return store.users.has(userId);
    },
  };
  return store;
}
