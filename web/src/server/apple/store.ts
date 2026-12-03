// SPDX-License-Identifier: AGPL-3.0-or-later

import "server-only";

import { beginEvent, finishEvent, upsertSubscription, type Admin, type SubscriptionRow } from "../core";

/**
 * What the Apple routes need from the database, as a small port so the
 * handlers can be tested without one.
 */
export type AppleStore = {
  /** Note an event before handling it; false when it was already handled to the end. */
  begin(eventId: string, type: string, extract: Record<string, unknown>): Promise<boolean>;
  /** The row for this originalTransactionId, or null. */
  find(originalTransactionId: string): Promise<SubscriptionRow | null>;
  /** Mark the event handled and store its final extract. */
  finish(eventId: string, extract: Record<string, unknown>): Promise<void>;
  /**
   * The newest Apple `signedDate` (ms) that has been applied to this
   * purchase's row, 0 when none. Read from the extracts of handled events.
   */
  newestApplied(originalTransactionId: string): Promise<number>;
  upsert(row: SubscriptionRow): Promise<void>;
  /** Whether an account with this id exists. */
  userExists(userId: string): Promise<boolean>;
};

const COLUMNS = "source,external_id,user_id,product_id,status,current_period_end,will_renew,environment";

export function supabaseAppleStore(client: Admin): AppleStore {
  return {
    begin: (eventId, type, extract) => beginEvent(client, "apple", eventId, type, extract),

    async find(originalTransactionId) {
      const { data, error } = await client
        .from("subscriptions")
        .select(COLUMNS)
        .eq("source", "apple")
        .eq("external_id", originalTransactionId)
        .maybeSingle();
      if (error) throw new Error(`subscriptions read failed: ${error.message}`);
      return (data as SubscriptionRow | null) ?? null;
    },

    finish: (eventId, extract) => finishEvent(client, "apple", eventId, extract),

    async newestApplied(originalTransactionId) {
      const { data, error } = await client
        .from("billing_events")
        .select("extract")
        .eq("source", "apple")
        .not("processed_at", "is", null)
        .contains("extract", { applied: true, original_transaction_id: originalTransactionId })
        .limit(1000);
      if (error) throw new Error(`billing_events read failed: ${error.message}`);
      let newest = 0;
      for (const row of (data ?? []) as { extract: { signed_date?: unknown } | null }[]) {
        const signed = Number(row.extract?.signed_date);
        if (Number.isFinite(signed) && signed > newest) newest = signed;
      }
      return newest;
    },

    upsert: (row) => upsertSubscription(client, row),

    async userExists(userId) {
      const { data, error } = await client.auth.admin.getUserById(userId);
      if (error) {
        if (error.status === 404 || /not found/i.test(error.message)) return false;
        throw new Error(`auth user lookup failed: ${error.message}`);
      }
      return Boolean(data.user);
    },
  };
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** The account an `appAccountToken` names: the lower-cased id when it is a UUID of an existing user, else null. */
export async function accountOfToken(store: AppleStore, token: string | undefined): Promise<string | null> {
  if (!token || !UUID.test(token)) return null;
  const id = token.toLowerCase();
  return (await store.userExists(id)) ? id : null;
}
