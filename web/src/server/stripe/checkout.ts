// SPDX-License-Identifier: AGPL-3.0-or-later

import "server-only";

import { authenticate, configured, env, fail, json, notConfigured, type Admin, type Caller } from "../core";
import type { FormParams, StripeClient } from "./api";
import { guarded, managedPayments, readBody, stripeFor, type Deps } from "./deps";
import { billingEnabled, customerOf, isEntitled, recordConsents, saveCustomer, subscriptionsOf } from "./store";
import { WITHDRAWAL_INFO_VERSION } from "./withdrawal-info";

/** The free trial: on the yearly plan only, once per account. */
export const TRIAL_DAYS = 7;

export const CHECKOUT_KEYS = ["SUPABASE_SERVICE_ROLE_KEY", "STRIPE_SECRET_KEY", "STRIPE_PRICE_MONTHLY", "STRIPE_PRICE_YEARLY"];

/** The account's Stripe customer, created on first use (`metadata.user_id` ties it back). */
export async function findOrCreateCustomer(db: Admin, stripe: StripeClient, caller: Caller): Promise<string> {
  const known = await customerOf(db, caller.id);
  if (known) return known;
  const created = await stripe.post<{ id: string }>(
    "/v1/customers",
    { email: caller.email || undefined, metadata: { user_id: caller.id } },
    `customer:${caller.id}`
  );
  return saveCustomer(db, caller.id, created.id);
}

/**
 * `POST /api/billing/stripe/checkout` — a Stripe Checkout Session
 * (subscription mode) for the signed-in account. Answers `{ url }`.
 *
 * When Altu is the seller (plain Stripe) the order needs `immediate_start:
 * true`, and two `billing_consents` rows are stored once the session exists:
 * `immediate_start`, and `withdrawal_info` with `WITHDRAWAL_INFO_VERSION`.
 */
export function handleCheckout(request: Request, deps: Deps): Promise<Response> {
  return guarded("stripe checkout", async () => {
    if (!configured(...CHECKOUT_KEYS)) return notConfigured();
    const db = deps.admin();
    const caller = await authenticate(request, db);
    if (!caller) return fail(401, "unauthorized");

    const body = await readBody(request);
    const plan = body.plan;
    if (plan !== "monthly" && plan !== "yearly") return fail(400, "bad_request");
    const lang = body.lang === "en" || body.lang === "sv" ? body.lang : undefined;

    if (!(await billingEnabled(db))) return fail(409, "billing_disabled");
    if (await isEntitled(db, caller.id)) return fail(409, "already_entitled");
    const history = await subscriptionsOf(db, caller.id);
    // A Stripe subscription whose payment is failing is fixed in the portal, not doubled by a second one.
    if (history.some((row) => row.source === "stripe" && row.status === "billing_retry")) {
      return fail(409, "subscription_exists");
    }

    const managed = managedPayments();
    // Altu as the seller: the express request to start at once (checklist B4) is a condition of the order.
    if (!managed && body.immediate_start !== true) return fail(400, "consent_required");
    // A client that says which withdrawal information it showed must have shown the current one (a stale tab reloads).
    const shown = body.withdrawal_info_version;
    if (!managed && shown !== undefined && shown !== WITHDRAWAL_INFO_VERSION) return fail(409, "withdrawal_info_outdated");

    const stripe = stripeFor(deps);
    const customer = await findOrCreateCustomer(db, stripe, caller);
    const origin = new URL(request.url).origin;
    const trial = plan === "yearly" && history.length === 0;

    const params: FormParams = {
      cancel_url: `${origin}/app?checkout=cancelled`,
      client_reference_id: caller.id,
      customer,
      line_items: [{ price: env(plan === "yearly" ? "STRIPE_PRICE_YEARLY" : "STRIPE_PRICE_MONTHLY"), quantity: 1 }],
      locale: lang,
      managed_payments: managed ? { enabled: true } : undefined,
      metadata: { plan, user_id: caller.id },
      mode: "subscription",
      subscription_data: { metadata: { user_id: caller.id }, trial_period_days: trial ? TRIAL_DAYS : undefined },
      success_url: `${origin}/app?checkout=success`,
    };
    const session = await stripe.post<{ id: string; url: string | null }>(
      "/v1/checkout/sessions",
      params,
      `checkout:${caller.id}:${deps.uuid()}`
    );
    if (!session.url) throw new Error("checkout session without a url");

    if (!managed) {
      // Both with the session id and one time: the request to start at once (B4), and that the
      // withdrawal information was shown before the purchase, with its version and language.
      await recordConsents(db, caller.id, deps.now(), [
        { kind: "immediate_start", reference: session.id },
        {
          details: { confirmed_by_client: shown === WITHDRAWAL_INFO_VERSION, lang: lang ?? null, plan, surface: "web_checkout" },
          kind: "withdrawal_info",
          reference: session.id,
          version: WITHDRAWAL_INFO_VERSION,
        },
      ]);
    }
    return json({ url: session.url });
  });
}
