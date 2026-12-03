// SPDX-License-Identifier: AGPL-3.0-or-later

import "server-only";

import type { JWSRenewalInfoDecodedPayload, JWSTransactionDecodedPayload } from "@apple/app-store-server-library";

import { admin, authenticate, configured, fail, json, notConfigured, type SubscriptionRow } from "../core";
import { statusLookupFromEnv, type StatusLookup } from "./api";
import { fromServerStatus, fromTransaction, grantsAccess, isSubscription, type SubscriptionState } from "./entitlement";
import { accountOfToken, supabaseAppleStore, type AppleStore } from "./store";
import { AppleRejected, appleVerifierFromEnv, type AppleVerifier } from "./verify";

/**
 * `POST /api/billing/apple/sync`: the iPad hands over the signed transaction
 * StoreKit gave it after a purchase or a restore, and the purchase is linked
 * to the signed-in account.
 *
 * A purchase belongs to one account. It is refused (409, nothing changes)
 * when its row already belongs to another account, or when the transaction
 * names another existing account in `appAccountToken`.
 */

export type SyncDeps = {
  /** Asks Apple for the subscription's current status; absent when the Server API is not configured. */
  lookup?: StatusLookup | null;
  /** Milliseconds. */
  now: () => number;
  store: AppleStore;
  verifier: AppleVerifier;
};

export type SyncAnswer = { body: Record<string, unknown>; status: number };

const refused = (status: number, error: string): SyncAnswer => ({ body: { error }, status });

function rejected(error: unknown): SyncAnswer {
  if (error instanceof AppleRejected && error.reason === "retryable") return refused(503, "verification_unavailable");
  return refused(400, "invalid_transaction");
}

export async function processSync(deps: SyncDeps, callerId: string, body: unknown): Promise<SyncAnswer> {
  const input = (body && typeof body === "object" ? body : {}) as { signedRenewalInfo?: unknown; signedTransaction?: unknown };
  if (typeof input.signedTransaction !== "string" || input.signedTransaction === "") return refused(400, "invalid_request");
  if (input.signedRenewalInfo !== undefined && typeof input.signedRenewalInfo !== "string") return refused(400, "invalid_request");

  let transaction: JWSTransactionDecodedPayload;
  let renewal: JWSRenewalInfoDecodedPayload | undefined;
  try {
    transaction = await deps.verifier.transaction(input.signedTransaction);
    if (input.signedRenewalInfo) renewal = await deps.verifier.renewalInfo(input.signedRenewalInfo);
  } catch (error) {
    return rejected(error);
  }
  const originalTransactionId = transaction.originalTransactionId;
  if (!originalTransactionId || !transaction.productId) return refused(400, "invalid_transaction");
  if (!isSubscription(transaction)) return refused(400, "not_a_subscription");
  if (renewal && renewal.originalTransactionId !== originalTransactionId) return refused(400, "invalid_transaction");

  const me = callerId.toLowerCase();
  try {
    const existing = await deps.store.find(originalTransactionId);
    if (existing?.user_id && existing.user_id.toLowerCase() !== me) return refused(409, "belongs_to_another_account");
    const named = await accountOfToken(deps.store, transaction.appAccountToken);
    if (named && named !== me) return refused(409, "belongs_to_another_account");

    const now = deps.now();
    let state: SubscriptionState | null = null;
    let signedDate = Math.max(transaction.signedDate ?? 0, renewal?.signedDate ?? 0);

    // Apple's own answer, when the Server API is configured: it knows a
    // grace period or a billing retry, which one transaction cannot show.
    if (deps.lookup) {
      try {
        const latest = await deps.lookup(transaction.transactionId ?? originalTransactionId, originalTransactionId, transaction.environment);
        if (latest?.signedTransactionInfo) {
          const latestTransaction = await deps.verifier.transaction(latest.signedTransactionInfo);
          const latestRenewal = latest.signedRenewalInfo ? await deps.verifier.renewalInfo(latest.signedRenewalInfo) : undefined;
          if (latestTransaction.originalTransactionId === originalTransactionId) {
            state = fromServerStatus(latest.status, latestTransaction, latestRenewal, now);
            signedDate = Math.max(signedDate, latestTransaction.signedDate ?? 0, latestRenewal?.signedDate ?? 0);
          }
        }
      } catch {
        state = null; // Apple did not answer: fall back to the transaction itself.
      }
    }

    if (!state) {
      const derived = fromTransaction(transaction, renewal, now);
      const newest = existing ? await deps.store.newestApplied(originalTransactionId) : 0;
      if (existing && newest >= signedDate) {
        // A notification signed later has already set the row: only the link is new.
        state = existing;
      } else if (existing && derived.status === "expired" && (existing.status === "grace" || existing.status === "billing_retry")) {
        // The transaction only shows that its period is over, which a grace
        // period or a billing retry already says more precisely.
        state = existing;
      } else {
        state = { ...derived, will_renew: renewal || !existing ? derived.will_renew : derived.status === "active" && existing.will_renew };
      }
    }

    const row: SubscriptionRow = {
      current_period_end: state.current_period_end,
      environment: state.environment,
      external_id: originalTransactionId,
      product_id: state.product_id || transaction.productId,
      source: "apple",
      status: state.status,
      user_id: existing?.user_id ?? callerId,
      will_renew: state.will_renew,
    };
    await deps.store.upsert(row);

    // Kept with the notifications so that out-of-order protection sees it.
    const applied = state !== existing;
    const eventId = `sync:${originalTransactionId}:${signedDate}`;
    const extract = {
      applied,
      environment: transaction.environment ?? null,
      linked: true,
      original_transaction_id: originalTransactionId,
      period_end: row.current_period_end,
      product_id: row.product_id,
      result: applied ? "applied" : "linked",
      signed_date: signedDate,
      status: row.status,
      transaction_id: transaction.transactionId ?? null,
    };
    await deps.store.begin(eventId, "SYNC", extract);
    await deps.store.finish(eventId, extract);

    return {
      body: {
        entitled: grantsAccess(row, now),
        period_end: row.current_period_end,
        product_id: row.product_id,
        status: row.status,
        will_renew: row.will_renew,
      },
      status: 200,
    };
  } catch {
    return refused(500, "sync_failed");
  }
}

/** `POST /api/billing/apple/sync`. */
export async function syncRoute(request: Request, deps?: SyncDeps & { authenticate?: typeof authenticate }): Promise<Response> {
  let resolved = deps;
  if (!resolved) {
    const verifier = configured("SUPABASE_SERVICE_ROLE_KEY") ? appleVerifierFromEnv() : null;
    if (!verifier) return notConfigured();
    resolved = { lookup: statusLookupFromEnv(), now: Date.now, store: supabaseAppleStore(admin()), verifier };
  }
  const caller = await (deps?.authenticate ?? authenticate)(request);
  if (!caller) return fail(401, "unauthorized");
  let body: unknown;
  try {
    body = await request.json();
  } catch {
    return fail(400, "invalid_request");
  }
  const result = await processSync(resolved, caller.id, body);
  return json(result.body, result.status);
}
