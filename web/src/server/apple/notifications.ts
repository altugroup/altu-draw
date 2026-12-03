// SPDX-License-Identifier: AGPL-3.0-or-later

import "server-only";

import { admin, configured, fail, json, notConfigured } from "../core";
import { fromNotification } from "./entitlement";
import { accountOfToken, supabaseAppleStore, type AppleStore } from "./store";
import { AppleRejected, appleVerifierFromEnv, type AppleVerifier } from "./verify";

/**
 * App Store Server Notifications, version 2: Apple posts `{ signedPayload }`
 * whenever a subscription changes.
 *
 * What Apple gets back, and why:
 * - 200 when the notification was handled, was handled before (same
 *   `notificationUUID`), is older than the state already stored, or is for
 *   another app or environment than this deployment accepts. Apple stops.
 * - 400 when the body is not a notification signed by Apple. Apple treats
 *   every non-2xx answer the same way (it sends again, up to five times over
 *   three days in production), so a wrong 400 costs nothing: if the fault is
 *   ours (a root certificate missing, say) the notification comes back after
 *   the fix, and a forged one changes nothing however often it is sent.
 * - 500 when handling failed (the database, or the certificate revocation
 *   check could not answer). The event row stays unfinished, so the retry is
 *   handled in full.
 *
 * Out of order: Apple does not promise delivery order, and a retry can
 * arrive days late. Every handled event stores Apple's `signedDate` in its
 * `billing_events.extract`; a notification signed before the newest one
 * already applied to the same purchase is acknowledged and changes nothing.
 * (The row's `updated_at` would not do: it is when this server wrote, not
 * when Apple signed, so two notifications signed seconds apart and delivered
 * the wrong way round would be judged wrongly.)
 */

export type NotificationDeps = {
  /** Milliseconds. */
  now: () => number;
  store: AppleStore;
  verifier: AppleVerifier;
};

export type NotificationAnswer = { body: Record<string, unknown>; status: 200 | 400 | 500 };

const answer = (status: NotificationAnswer["status"], body: Record<string, unknown>): NotificationAnswer => ({ body, status });

export async function processNotification(deps: NotificationDeps, signedPayload: unknown): Promise<NotificationAnswer> {
  if (typeof signedPayload !== "string" || signedPayload === "") return answer(400, { error: "invalid_request" });

  let verified;
  try {
    verified = await deps.verifier.notification(signedPayload);
  } catch (error) {
    const reason = error instanceof AppleRejected ? error.reason : "invalid";
    if (reason === "mismatch") return answer(200, { ignored: "not_for_this_deployment" });
    if (reason === "retryable") return answer(500, { error: "verification_unavailable" });
    return answer(400, { error: "invalid_signature" });
  }

  const { payload, renewal, transaction } = verified;
  const eventId = payload.notificationUUID;
  const type = payload.notificationType;
  if (!eventId || !type) return answer(400, { error: "invalid_request" });

  const originalTransactionId = transaction?.originalTransactionId ?? renewal?.originalTransactionId ?? null;
  const signedDate = payload.signedDate ?? deps.now();
  // Identifiers, status and dates only (checklist B8): no payload, no email.
  const extract: Record<string, unknown> = {
    applied: false,
    environment: payload.data?.environment ?? null,
    original_transaction_id: originalTransactionId,
    product_id: transaction?.productId ?? null,
    signed_date: signedDate,
    subtype: payload.subtype ?? null,
    transaction_id: transaction?.transactionId ?? null,
  };

  try {
    if (!(await deps.store.begin(eventId, type, extract))) return answer(200, { duplicate: true });

    if (!originalTransactionId || !transaction) {
      await deps.store.finish(eventId, { ...extract, result: "acknowledged" });
      return answer(200, { acknowledged: true });
    }

    if (signedDate < (await deps.store.newestApplied(originalTransactionId))) {
      await deps.store.finish(eventId, { ...extract, result: "stale" });
      return answer(200, { stale: true });
    }

    const existing = await deps.store.find(originalTransactionId);
    const outcome = fromNotification({ existing, now: deps.now(), renewal, subtype: payload.subtype, transaction, type });
    if (outcome.kind === "ignore") {
      await deps.store.finish(eventId, { ...extract, result: outcome.reason });
      return answer(200, { acknowledged: true });
    }

    // Whose it is: the account already on the row always stays (a
    // notification never moves a purchase to another account); else the
    // account the app named in appAccountToken, if it exists; else nobody
    // yet (bought from the App Store page: /apple/sync links it later).
    const userId =
      existing?.user_id ?? (await accountOfToken(deps.store, transaction.appAccountToken ?? renewal?.appAccountToken));

    await deps.store.upsert({ ...outcome.state, external_id: originalTransactionId, source: "apple", user_id: userId });
    await deps.store.finish(eventId, {
      ...extract,
      applied: true,
      linked: userId !== null,
      period_end: outcome.state.current_period_end,
      result: "applied",
      status: outcome.state.status,
    });
    return answer(200, { applied: true });
  } catch {
    return answer(500, { error: "processing_failed" });
  }
}

/** `POST /api/billing/apple/notifications`. */
export async function notificationsRoute(request: Request, deps?: NotificationDeps): Promise<Response> {
  let resolved = deps;
  if (!resolved) {
    const verifier = configured("SUPABASE_SERVICE_ROLE_KEY") ? appleVerifierFromEnv() : null;
    if (!verifier) return notConfigured();
    resolved = { now: Date.now, store: supabaseAppleStore(admin()), verifier };
  }
  let signedPayload: unknown;
  try {
    const text = await request.text();
    if (text.length > 512 * 1024) return fail(400, "invalid_request");
    signedPayload = (JSON.parse(text) as { signedPayload?: unknown } | null)?.signedPayload;
  } catch {
    return fail(400, "invalid_request");
  }
  const result = await processNotification(resolved, signedPayload);
  return json(result.body, result.status);
}
