// SPDX-License-Identifier: AGPL-3.0-or-later

import "server-only";

import { parseAppleToken, revokeAppleSignIn, siwaConfigFromEnv, type AppleToken, type RevokeOutcome } from "../apple/siwa";
import { admin, authenticate, configured, env, fail, json, notConfigured, type Admin } from "../core";

/**
 * `POST /api/account/delete`: erases the signed-in account (engineering
 * checklist A2–A4; App Store guideline 5.1.1(v)).
 *
 * In this order, each step safe to repeat, so a call that failed half-way is
 * finished by calling again:
 *
 *   1. consents link the account's consent records to their Stripe
 *               subscription where the webhook has not done so yet
 *   2. stripe   delete the Stripe customer, which cancels its subscriptions
 *   3. storage  remove every object under files/{user id}/ (Storage API)
 *   4. log      write the deletion log row (user id + time, nothing else)
 *   5. auth     delete the auth user: every row of the account goes with it
 *               (cascade) and its sessions end
 *
 * One kind of row outlives the account: `billing_consents` (that the
 * withdrawal information was shown, that an immediate start was asked for,
 * that the contract was withdrawn from). The database keeps the rows that
 * name a Stripe subscription, without the account: `user_id` and the
 * checkout session id are removed, the Stripe subscription id stays, and
 * `prune_operational_data()` deletes them three years later (migration
 * 20261202000700_consent_retention.sql). Rows of a checkout that was never
 * completed go with the account. Step 1 is what makes sure a completed
 * checkout's rows carry their subscription id by then.
 *
 * The log row is written before the user is removed: if a backup from before
 * this moment is ever restored, the restore runbook deletes the account
 * again from that log (selfhost/reapply-erasures.sh).
 *
 * An App Store subscription cannot be cancelled from here. With one active,
 * the call is refused until the user has seen the warning
 * (`acknowledge_apple: true`).
 *
 * Sign in with Apple (Apple's rule for apps that offer it, TN3194): an
 * account that uses it confirms the deletion by signing in with Apple once
 * more, and the client sends what that gave it as `apple` (the web: Apple's
 * token of that sign-in; the iPad: the sheet's authorization code). Before
 * anything is deleted, step 0 `apple` revokes the grant at Apple
 * (src/server/apple/siwa.ts). Nothing of Apple's is stored for this.
 *   - Apple unreachable or failing: the call stops there, nothing deleted,
 *     `step: "apple"`; the client confirms with Apple again and retries.
 *     This may only pause the deletion (GDPR art. 17): when Apple is still
 *     unreachable on the second attempt, the client offers "Delete anyway",
 *     which sends `skip_apple_revoke: true`; the server then deletes without
 *     revoking and logs that the person chose to.
 *   - Apple refuses the token, or this server has no Sign in with Apple key
 *     (a self-hosted copy): a warning is logged and the deletion goes on.
 *     Erasure is never held back by Apple; the person can still remove the
 *     app under Sign in with Apple in their Apple Account settings.
 */

/** How recently the caller must have proved who they are (an emailed one-time code). */
export const REAUTH_WINDOW_SECONDS = 10 * 60;

const BUCKET = "files";
const LIST_PAGE = 1000;
const REMOVE_BATCH = 100;
/** Stops a Storage fault from looping for ever: 10 000 pages is ten million files. */
const MAX_PASSES = 10_000;

export type DeletionStep = "check" | "apple" | "consents" | "stripe" | "storage" | "log" | "auth";

export type DeletionPorts = {
  /** Whether the account has an Apple subscription that is `active` or `grace`. */
  appleSubscriptionActive(userId: string): Promise<boolean>;
  /** Deletes the auth user (cascades to all rows, ends sessions). An account already gone counts as done. */
  deleteUser(userId: string): Promise<void>;
  /** Stores the Stripe subscription a checkout led to on the account's consent rows of that checkout. */
  linkConsents(userId: string, sessionId: string, subscriptionId: string): Promise<void>;
  /** The checkout session ids of the account's consent rows that name no Stripe subscription yet. */
  unlinkedCheckouts(userId: string): Promise<string[]>;
  /** Up to `limit` object names under files/{user id}/, as full paths. */
  listFiles(userId: string, limit: number): Promise<string[]>;
  /** Writes `account_deletions (user_id)`; a row already there is kept. */
  logDeletion(userId: string): Promise<void>;
  /** Removes objects through the Storage API; returns how many were removed. */
  removeFiles(paths: string[]): Promise<number>;
  /** Stripe, or null when `STRIPE_SECRET_KEY` is not set. */
  stripe: {
    /** Deletes the customer (Stripe cancels its subscriptions). Already gone counts as done. */
    deleteCustomer(customerId: string): Promise<void>;
    /** The subscription a checkout session led to; null when it was never completed (or is unknown to Stripe). */
    subscriptionOfCheckout(sessionId: string): Promise<string | null>;
  } | null;
  /** The account's Stripe customer id (`billing_customers`), or null. */
  stripeCustomer(userId: string): Promise<string | null>;
  /**
   * Ends a Sign in with Apple grant at Apple; null when this server has no
   * Sign in with Apple key (APPLE_SIWA_*). Throws when Apple cannot be reached.
   */
  revokeApple: ((token: AppleToken) => Promise<RevokeOutcome>) | null;
  /** Where warnings go (the server log). Never given a token or an address. */
  warn(message: string): void;
};

export type DeletionAnswer = { body: Record<string, unknown>; status: number };

export async function processDeletion(
  ports: DeletionPorts,
  caller: { authenticatedAt: number; id: string },
  body: unknown,
  nowSeconds: number
): Promise<DeletionAnswer> {
  if (!caller.authenticatedAt || nowSeconds - caller.authenticatedAt > REAUTH_WINDOW_SECONDS) {
    return { body: { error: "reauth_required" }, status: 403 };
  }
  const input = (body && typeof body === "object" ? body : {}) as { acknowledge_apple?: unknown; apple?: unknown; confirm?: unknown; skip_apple_revoke?: unknown };
  if (input.confirm !== true) return { body: { error: "confirm_required" }, status: 400 };
  const appleToken = input.apple === undefined || input.apple === null ? null : parseAppleToken(input.apple);
  if (input.apple !== undefined && input.apple !== null && !appleToken) return { body: { error: "bad_apple_token" }, status: 400 };

  let step: DeletionStep = "check";
  let appleRevoked = false;
  try {
    const appleActive = await ports.appleSubscriptionActive(caller.id);
    if (appleActive && input.acknowledge_apple !== true) {
      return { body: { error: "apple_subscription_active" }, status: 409 };
    }

    step = "apple";
    if (input.skip_apple_revoke === true) {
      // Apple stayed unreachable and the person asked to delete anyway: erasure is not held back.
      ports.warn("account deletion: the person chose to delete without revoking Sign in with Apple (Apple was unreachable); the grant at Apple was not revoked");
    } else if (appleToken) {
      if (!ports.revokeApple) {
        ports.warn("account deletion: Sign in with Apple is not configured (APPLE_SIWA_*); the grant at Apple was not revoked");
      } else {
        const outcome = await ports.revokeApple(appleToken);
        appleRevoked = outcome === "revoked";
        if (outcome === "not_configured") {
          ports.warn(`account deletion: no client id for the ${appleToken.client} Sign in with Apple client; the grant at Apple was not revoked`);
        } else if (outcome === "refused") {
          ports.warn(`account deletion: Apple refused to revoke the ${appleToken.client} Sign in with Apple grant; the deletion goes on`);
        }
      }
    }

    step = "consents";
    if (ports.stripe) {
      for (const sessionId of await ports.unlinkedCheckouts(caller.id)) {
        const subscriptionId = await ports.stripe.subscriptionOfCheckout(sessionId);
        if (subscriptionId) await ports.linkConsents(caller.id, sessionId, subscriptionId);
      }
    }

    step = "stripe";
    if (ports.stripe) {
      const customer = await ports.stripeCustomer(caller.id);
      if (customer) await ports.stripe.deleteCustomer(customer);
    }

    step = "storage";
    for (let pass = 0; ; pass += 1) {
      if (pass >= MAX_PASSES) throw new Error("the account's folder does not empty");
      const paths = await ports.listFiles(caller.id, LIST_PAGE);
      if (paths.length === 0) break;
      let removed = 0;
      for (let from = 0; from < paths.length; from += REMOVE_BATCH) {
        removed += await ports.removeFiles(paths.slice(from, from + REMOVE_BATCH));
      }
      if (removed === 0) throw new Error("Storage listed files but removed none");
    }

    step = "log";
    await ports.logDeletion(caller.id);

    step = "auth";
    await ports.deleteUser(caller.id);

    return {
      body: { ...(appleToken || input.skip_apple_revoke === true ? { apple_revoked: appleRevoked } : {}), apple_subscription_active: appleActive, deleted: true },
      status: 200,
    };
  } catch {
    return { body: { error: "deletion_failed", step }, status: 500 };
  }
}

/** Stripe's REST API, form-encoded, through `fetch`: the one call deletion needs. */
export function stripeDeletion(secretKey: string, fetcher: typeof fetch = fetch): NonNullable<DeletionPorts["stripe"]> {
  return {
    async deleteCustomer(customerId) {
      const response = await fetcher(`https://api.stripe.com/v1/customers/${encodeURIComponent(customerId)}`, {
        headers: { authorization: `Bearer ${secretKey}`, "content-type": "application/x-www-form-urlencoded" },
        method: "DELETE",
      });
      // 404: the customer is already gone (an earlier attempt got this far).
      if (!response.ok && response.status !== 404) throw new Error(`Stripe answered ${response.status}`);
    },
    async subscriptionOfCheckout(sessionId) {
      const response = await fetcher(`https://api.stripe.com/v1/checkout/sessions/${encodeURIComponent(sessionId)}`, {
        headers: { authorization: `Bearer ${secretKey}` },
        method: "GET",
      });
      if (response.status === 404) return null;
      if (!response.ok) throw new Error(`Stripe answered ${response.status}`);
      const session = (await response.json()) as { subscription?: string | { id?: string } | null };
      const subscription = typeof session.subscription === "string" ? session.subscription : session.subscription?.id;
      return subscription || null;
    },
  };
}

export function supabaseDeletionPorts(client: Admin, stripeKey: string | undefined, fetcher: typeof fetch = fetch): DeletionPorts {
  const siwa = siwaConfigFromEnv();
  return {
    revokeApple: siwa ? (token) => revokeAppleSignIn(siwa, token, Math.floor(Date.now() / 1000), fetcher) : null,
    warn: (message) => console.warn(`[account] ${message}`),

    async appleSubscriptionActive(userId) {
      const { data, error } = await client
        .from("subscriptions")
        .select("external_id")
        .eq("user_id", userId)
        .eq("source", "apple")
        .in("status", ["active", "grace"])
        .limit(1);
      if (error) throw new Error(`subscriptions read failed: ${error.message}`);
      return (data ?? []).length > 0;
    },

    async deleteUser(userId) {
      const { error } = await client.auth.admin.deleteUser(userId);
      if (error && error.status !== 404 && !/not found/i.test(error.message)) {
        throw new Error(`auth user delete failed: ${error.message}`);
      }
    },

    async linkConsents(userId, sessionId, subscriptionId) {
      const { error } = await client
        .from("billing_consents")
        .update({ stripe_subscription_id: subscriptionId })
        .eq("user_id", userId)
        .eq("reference", sessionId);
      if (error) throw new Error(`billing_consents update failed: ${error.message}`);
    },

    async unlinkedCheckouts(userId) {
      const { data, error } = await client
        .from("billing_consents")
        .select("reference")
        .eq("user_id", userId)
        .is("stripe_subscription_id", null)
        .like("reference", "cs_%");
      if (error) throw new Error(`billing_consents read failed: ${error.message}`);
      return [...new Set(((data ?? []) as { reference: string }[]).map((row) => row.reference))];
    },

    async listFiles(userId, limit) {
      const { data, error } = await client.storage.from(BUCKET).list(userId, { limit });
      if (error) throw new Error(`storage list failed: ${error.message}`);
      return (data ?? []).map((object) => `${userId}/${object.name}`);
    },

    async logDeletion(userId) {
      const { error } = await client.from("account_deletions").upsert({ user_id: userId }, { ignoreDuplicates: true, onConflict: "user_id" });
      if (error) throw new Error(`account_deletions write failed: ${error.message}`);
    },

    async removeFiles(paths) {
      const { data, error } = await client.storage.from(BUCKET).remove(paths);
      if (error) throw new Error(`storage remove failed: ${error.message}`);
      return (data ?? []).length;
    },

    stripe: stripeKey ? stripeDeletion(stripeKey, fetcher) : null,

    async stripeCustomer(userId) {
      const { data, error } = await client.from("billing_customers").select("stripe_customer_id").eq("user_id", userId).maybeSingle();
      if (error) throw new Error(`billing_customers read failed: ${error.message}`);
      return (data as { stripe_customer_id: string } | null)?.stripe_customer_id ?? null;
    },
  };
}

export type DeletionRouteDeps = {
  authenticate: typeof authenticate;
  /** Seconds. */
  now: () => number;
  ports: DeletionPorts;
};

/** `POST /api/account/delete`. */
export async function deleteAccountRoute(request: Request, deps?: DeletionRouteDeps): Promise<Response> {
  let resolved = deps;
  if (!resolved) {
    if (!configured("SUPABASE_SERVICE_ROLE_KEY")) return notConfigured();
    resolved = { authenticate, now: () => Math.floor(Date.now() / 1000), ports: supabaseDeletionPorts(admin(), env("STRIPE_SECRET_KEY")) };
  }
  const caller = await resolved.authenticate(request);
  if (!caller) return fail(401, "unauthorized");
  let body: unknown = null;
  try {
    body = await request.json();
  } catch {
    body = null; // No usable body: answered below as "confirm_required" (after the re-authentication check).
  }
  // Only the id and the sign-in time go further: the email address never does.
  const result = await processDeletion(resolved.ports, { authenticatedAt: caller.authenticatedAt, id: caller.id }, body, resolved.now());
  return json(result.body, result.status);
}
