// SPDX-License-Identifier: AGPL-3.0-or-later

import "server-only";

import { authenticate, configured, fail, json, notConfigured } from "../core";
import { guarded, readBody, stripeFor, type Deps } from "./deps";
import { customerOf } from "./store";

export const PORTAL_KEYS = ["SUPABASE_SERVICE_ROLE_KEY", "STRIPE_SECRET_KEY"];

/**
 * `POST /api/billing/stripe/portal` — a Customer Portal session for the
 * signed-in account's Stripe customer (cancel, payment method, invoices).
 * Answers `{ url }`; 404 `no_customer` when the account never checked out.
 */
export function handlePortal(request: Request, deps: Deps): Promise<Response> {
  return guarded("stripe portal", async () => {
    if (!configured(...PORTAL_KEYS)) return notConfigured();
    const db = deps.admin();
    const caller = await authenticate(request, db);
    if (!caller) return fail(401, "unauthorized");
    const body = await readBody(request);
    const lang = body.lang === "en" || body.lang === "sv" ? body.lang : undefined;

    const customer = await customerOf(db, caller.id);
    if (!customer) return fail(404, "no_customer");

    const session = await stripeFor(deps).post<{ url: string }>(
      "/v1/billing_portal/sessions",
      { customer, locale: lang, return_url: `${new URL(request.url).origin}/app` },
      `portal:${caller.id}:${deps.uuid()}`
    );
    return json({ url: session.url });
  });
}
