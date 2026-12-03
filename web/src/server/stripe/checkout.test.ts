// SPDX-License-Identifier: AGPL-3.0-or-later

import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import { handleCheckout } from "./checkout";
import { call, TEST_ENV, USER_A, world } from "./fakes";
import { handlePortal } from "./portal";
import { WITHDRAWAL_INFO_VERSION } from "./withdrawal-info";

const SESSIONS = "/v1/checkout/sessions";

beforeEach(() => {
  for (const [name, value] of Object.entries(TEST_ENV)) vi.stubEnv(name, value);
  vi.spyOn(console, "error").mockImplementation(() => {});
});
afterEach(() => {
  vi.unstubAllEnvs();
  vi.restoreAllMocks();
});

function setup() {
  const w = world();
  const token = w.db.addUser(USER_A, "anna@example.test");
  const checkout = (body: unknown, as: string | undefined = token) => handleCheckout(call("/api/billing/stripe/checkout", { body, token: as }), w.deps);
  return { ...w, checkout, token };
}
const error = async (response: Response) => ((await response.json()) as { error: string }).error;

describe("POST /api/billing/stripe/checkout", () => {
  it("answers 401 without a valid session", async () => {
    const { checkout, stripe } = setup();
    expect((await checkout({ immediate_start: true, plan: "yearly" }, "")).status).toBe(401);
    const response = await checkout({ immediate_start: true, plan: "yearly" }, "token-of-nobody");
    expect(response.status).toBe(401);
    expect(await error(response)).toBe("unauthorized");
    expect(stripe.requests).toHaveLength(0);
  });

  it.each(["SUPABASE_SERVICE_ROLE_KEY", "STRIPE_SECRET_KEY", "STRIPE_PRICE_MONTHLY", "STRIPE_PRICE_YEARLY"])("answers 404 when %s is absent", async (name) => {
    const { checkout, stripe } = setup();
    vi.stubEnv(name, "");
    const response = await checkout({ immediate_start: true, plan: "yearly" });
    expect(response.status).toBe(404);
    expect(stripe.requests).toHaveLength(0);
  });

  it("refuses a body without a known plan", async () => {
    const { checkout } = setup();
    for (const body of [{}, { plan: "weekly" }, "not json"]) {
      const response = await checkout(body);
      expect(response.status).toBe(400);
      expect(await error(response)).toBe("bad_request");
    }
  });

  it("refuses when billing is disabled", async () => {
    const { checkout, db, stripe } = setup();
    db.setBilling(false);
    const response = await checkout({ immediate_start: true, plan: "monthly" });
    expect(response.status).toBe(409);
    expect(await error(response)).toBe("billing_disabled");
    expect(stripe.requests).toHaveLength(0);
  });

  it.each(["apple", "manual", "stripe"])("refuses 409 already_entitled when a %s subscription grants access", async (source) => {
    const { checkout, db, stripe } = setup();
    db.seed("subscriptions", { current_period_end: "2027-06-01T00:00:00.000Z", external_id: "x1", product_id: "p", source, status: "active", user_id: USER_A });
    const response = await checkout({ immediate_start: true, plan: "monthly" });
    expect(response.status).toBe(409);
    expect(await error(response)).toBe("already_entitled");
    expect(stripe.requests).toHaveLength(0);
  });

  it("refuses a second Stripe subscription while one is in billing retry", async () => {
    const { checkout, db } = setup();
    db.seed("subscriptions", { current_period_end: "2026-12-01T00:00:00.000Z", external_id: "sub_1", product_id: "p", source: "stripe", status: "billing_retry", user_id: USER_A });
    const response = await checkout({ immediate_start: true, plan: "monthly" });
    expect(response.status).toBe(409);
    expect(await error(response)).toBe("subscription_exists");
  });

  it("plain Stripe: requires the express request to start at once", async () => {
    const { checkout, db, stripe } = setup();
    for (const body of [{ plan: "yearly" }, { immediate_start: false, plan: "yearly" }, { immediate_start: "true", plan: "yearly" }]) {
      const response = await checkout(body);
      expect(response.status).toBe(400);
      expect(await error(response)).toBe("consent_required");
    }
    expect(stripe.requests).toHaveLength(0);
    expect(db.tables.billing_consents).toHaveLength(0);
  });

  it("plain Stripe: creates the customer and the session, stores the consent, answers the url", async () => {
    const { checkout, db, stripe } = setup();
    const response = await checkout({ immediate_start: true, lang: "sv", plan: "yearly" });
    expect(response.status).toBe(200);
    const { url } = (await response.json()) as { url: string };
    expect(url).toBe("https://checkout.stripe.com/c/pay/cs_test_0002");

    const [customer] = stripe.sent("POST", "/v1/customers");
    expect(customer.params).toEqual({ email: "anna@example.test", "metadata[user_id]": USER_A });
    expect(customer.idempotencyKey).toBe(`customer:${USER_A}`);
    expect(db.tables.billing_customers).toMatchObject([{ stripe_customer_id: "cus_0001", user_id: USER_A }]);

    const [session] = stripe.sent("POST", SESSIONS);
    expect(session.params).toEqual({
      cancel_url: "https://draw.example.test/app?checkout=cancelled",
      client_reference_id: USER_A,
      customer: "cus_0001",
      "line_items[0][price]": "price_yearly",
      "line_items[0][quantity]": "1",
      locale: "sv",
      "metadata[plan]": "yearly",
      "metadata[user_id]": USER_A,
      mode: "subscription",
      "subscription_data[metadata][user_id]": USER_A,
      "subscription_data[trial_period_days]": "7",
      success_url: "https://draw.example.test/app?checkout=success",
    });
    expect(session.idempotencyKey).toBe(`checkout:${USER_A}:uuid-1`);
    expect(session.headers["stripe-version"]).toBeTruthy();

    // Two rows, same session and time: the request to start at once, and that the withdrawal information was shown.
    expect(db.tables.billing_consents).toHaveLength(2);
    expect(db.tables.billing_consents).toMatchObject([
      { created_at: "2026-12-02T12:00:00.000Z", details: {}, kind: "immediate_start", reference: "cs_test_0002", user_id: USER_A, version: null },
      {
        created_at: "2026-12-02T12:00:00.000Z",
        details: { confirmed_by_client: false, lang: "sv", plan: "yearly", surface: "web_checkout" },
        kind: "withdrawal_info",
        reference: "cs_test_0002",
        user_id: USER_A,
        version: "2026-12-02",
      },
    ]);
    expect(WITHDRAWAL_INFO_VERSION).toBe("2026-12-02");
  });

  it("plain Stripe: records that the client stated the version it showed, and the language when it gave none", async () => {
    const { checkout, db } = setup();
    expect((await checkout({ immediate_start: true, lang: "en", plan: "monthly", withdrawal_info_version: WITHDRAWAL_INFO_VERSION })).status).toBe(200);
    expect((await checkout({ immediate_start: true, plan: "monthly" })).status).toBe(200);
    const shown = db.tables.billing_consents.filter((row) => row.kind === "withdrawal_info");
    expect(shown).toMatchObject([
      { details: { confirmed_by_client: true, lang: "en", plan: "monthly", surface: "web_checkout" }, version: WITHDRAWAL_INFO_VERSION },
      { details: { confirmed_by_client: false, lang: null, plan: "monthly", surface: "web_checkout" }, version: WITHDRAWAL_INFO_VERSION },
    ]);
    // Codes and ids only.
    expect(JSON.stringify(db.tables.billing_consents)).not.toContain("example.test");
  });

  it("plain Stripe: refuses 409 withdrawal_info_outdated when the client showed another version", async () => {
    const { checkout, db, stripe } = setup();
    for (const stated of ["2025-01-01", "", 7, null]) {
      const response = await checkout({ immediate_start: true, plan: "yearly", withdrawal_info_version: stated });
      expect(response.status).toBe(409);
      expect(await error(response)).toBe("withdrawal_info_outdated");
    }
    expect(stripe.requests).toHaveLength(0);
    expect(db.tables.billing_consents).toHaveLength(0);
  });

  it("stores both consent rows or neither", async () => {
    const { checkout, db } = setup();
    db.failNext("billing_consents", "insert");
    expect((await checkout({ immediate_start: true, plan: "monthly" })).status).toBe(500);
    expect(db.tables.billing_consents).toHaveLength(0);
  });

  it("Managed Payments: sends the flag, needs no consent and stores none", async () => {
    const { checkout, db, stripe } = setup();
    vi.stubEnv("STRIPE_MANAGED_PAYMENTS", "1");
    const response = await checkout({ lang: "en", plan: "monthly" });
    expect(response.status).toBe(200);
    const [session] = stripe.sent("POST", SESSIONS);
    expect(session.params["managed_payments[enabled]"]).toBe("true");
    expect(session.params["line_items[0][price]"]).toBe("price_monthly");
    expect(session.params.locale).toBe("en");
    expect(db.tables.billing_consents).toHaveLength(0);
    // The seller is Link: what the client says it showed is neither checked nor stored.
    expect((await checkout({ plan: "monthly", withdrawal_info_version: "old" })).status).toBe(200);
    expect(db.tables.billing_consents).toHaveLength(0);
  });

  it("plain Stripe: the Managed Payments flag is absent", async () => {
    const { checkout, stripe } = setup();
    await checkout({ immediate_start: true, plan: "monthly" });
    const [session] = stripe.sent("POST", SESSIONS);
    expect(Object.keys(session.params).some((key) => key.startsWith("managed_payments"))).toBe(false);
    expect("locale" in session.params).toBe(false);
  });

  it("offers the trial only on yearly and only to an account that never had a subscription", async () => {
    const trialOf = async (plan: string, history: boolean) => {
      const { checkout, db, stripe } = setup();
      if (history) {
        db.seed("subscriptions", { current_period_end: "2026-01-01T00:00:00.000Z", external_id: "old", product_id: "p", source: "apple", status: "expired", user_id: USER_A });
      }
      expect((await checkout({ immediate_start: true, plan })).status).toBe(200);
      return stripe.sent("POST", SESSIONS)[0].params["subscription_data[trial_period_days]"];
    };
    expect(await trialOf("yearly", false)).toBe("7");
    expect(await trialOf("monthly", false)).toBeUndefined();
    expect(await trialOf("yearly", true)).toBeUndefined();
    expect(await trialOf("monthly", true)).toBeUndefined();
  });

  it("reuses the account's Stripe customer", async () => {
    const { checkout, stripe } = setup();
    await checkout({ immediate_start: true, plan: "monthly" });
    await checkout({ immediate_start: true, plan: "monthly" });
    expect(stripe.sent("POST", "/v1/customers")).toHaveLength(1);
    const sessions = stripe.sent("POST", SESSIONS);
    expect(sessions).toHaveLength(2);
    expect(sessions[1].params.customer).toBe("cus_0001");
    expect(sessions[1].idempotencyKey).not.toBe(sessions[0].idempotencyKey);
  });

  it("answers 500 without a url when Stripe fails, and stores no consent", async () => {
    const { checkout, db, stripe } = setup();
    stripe.failNext(500);
    const response = await checkout({ immediate_start: true, plan: "monthly" });
    expect(response.status).toBe(500);
    expect(await response.json()).toEqual({ error: "server_error" });
    expect(db.tables.billing_consents).toHaveLength(0);
  });
});

describe("POST /api/billing/stripe/portal", () => {
  const portal = (w: ReturnType<typeof setup>, token?: string, body: unknown = {}) => handlePortal(call("/api/billing/stripe/portal", { body, token }), w.deps);

  it("answers 401 signed out, 404 unconfigured, 404 no_customer before any checkout", async () => {
    const w = setup();
    expect((await portal(w)).status).toBe(401);
    const none = await portal(w, w.token);
    expect(none.status).toBe(404);
    expect(await error(none)).toBe("no_customer");
    vi.stubEnv("STRIPE_SECRET_KEY", "");
    const off = await portal(w, w.token);
    expect(off.status).toBe(404);
    expect(await off.text()).toBe("Not found");
    expect(w.stripe.requests).toHaveLength(0);
  });

  it("opens a portal session for the account's customer, returning to /app", async () => {
    const w = setup();
    await w.checkout({ immediate_start: true, plan: "monthly" });
    const response = await portal(w, w.token, { lang: "sv" });
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({ url: "https://billing.stripe.com/p/session/bps_0003" });
    const [sent] = w.stripe.sent("POST", "/v1/billing_portal/sessions");
    expect(sent.params).toEqual({ customer: "cus_0001", locale: "sv", return_url: "https://draw.example.test/app" });
    expect(sent.idempotencyKey).toBeTruthy();
  });
});
