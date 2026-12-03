// SPDX-License-Identifier: AGPL-3.0-or-later

import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import { call, TEST_ENV, unix, USER_A, USER_B, world, type FakeSubscriptionInput } from "./fakes";
import { signStripePayload } from "./signature";
import { handleWebhook, mapStatus, productIdOf, subscriptionOfEvent, WEBHOOK_EVENTS, willRenew } from "./webhook";

beforeEach(() => {
  for (const [name, value] of Object.entries(TEST_ENV)) vi.stubEnv(name, value);
  vi.spyOn(console, "error").mockImplementation(() => {});
});
afterEach(() => {
  vi.unstubAllEnvs();
  vi.restoreAllMocks();
});

const END = unix("2027-01-02T12:00:00Z");

function setup() {
  const w = world();
  w.db.addUser(USER_A, "anna@example.test");
  w.db.addUser(USER_B, "bo@example.test");
  const seed = (extra: Partial<FakeSubscriptionInput> = {}) =>
    w.stripe.addSubscription({ current_period_end: END, id: "sub_1", metadata: { user_id: USER_A }, price: "price_yearly", status: "active", ...extra });
  const deliver = (event: Record<string, unknown>, options: { secret?: string; signature?: string } = {}) => {
    const payload = JSON.stringify(event);
    const signature = options.signature ?? signStripePayload(payload, options.secret ?? TEST_ENV.STRIPE_WEBHOOK_SECRET, w.now().getTime());
    return handleWebhook(call("/api/billing/stripe/webhook", { body: payload, headers: { "stripe-signature": signature } }), w.deps);
  };
  const upserts = () => w.db.writes.filter((write) => write.table === "subscriptions");
  return { ...w, deliver, seed, upserts };
}

const subEvent = (id: string, type = "customer.subscription.updated", object: Record<string, unknown> = { id: "sub_1" }) => ({
  data: { object },
  id,
  livemode: false,
  object: "event",
  type,
});

describe("POST /api/billing/stripe/webhook", () => {
  it("answers 404 when a key is absent", async () => {
    for (const name of ["SUPABASE_SERVICE_ROLE_KEY", "STRIPE_SECRET_KEY", "STRIPE_WEBHOOK_SECRET"]) {
      const { deliver } = setup();
      vi.stubEnv(name, "");
      expect((await deliver(subEvent("evt_1"))).status).toBe(404);
      vi.stubEnv(name, "x");
    }
  });

  it("answers 400 to a bad signature and does nothing", async () => {
    const { db, deliver, seed, stripe } = setup();
    seed();
    for (const options of [{ secret: "whsec_other" }, { signature: "" }, { signature: "t=1,v1=00" }]) {
      const response = await deliver(subEvent("evt_1"), options);
      expect(response.status).toBe(400);
      expect(await response.json()).toEqual({ error: "bad_signature" });
    }
    expect(stripe.requests).toHaveLength(0);
    expect(db.tables.billing_events).toHaveLength(0);
    expect(db.tables.subscriptions).toHaveLength(0);
  });

  it("re-fetches the subscription and does not trust the event's snapshot", async () => {
    const { db, deliver, seed, stripe } = setup();
    seed({ cancel_at_period_end: true, status: "active" });
    // The event claims another account, another status, another period and another price.
    const snapshot = {
      cancel_at_period_end: false,
      current_period_end: unix("2030-01-01T00:00:00Z"),
      id: "sub_1",
      items: { data: [{ price: { id: "price_monthly" } }] },
      metadata: { user_id: USER_B },
      status: "canceled",
    };
    expect((await deliver(subEvent("evt_1", "customer.subscription.updated", snapshot))).status).toBe(200);
    expect(stripe.sent("GET", "/v1/subscriptions/sub_1")).toHaveLength(1);
    expect(db.tables.subscriptions).toMatchObject([
      {
        current_period_end: "2027-01-02T12:00:00.000Z",
        environment: "test",
        external_id: "sub_1",
        product_id: "se.altu.draw.plus.yearly",
        source: "stripe",
        status: "active",
        user_id: USER_A,
        will_renew: false,
      },
    ]);
  });

  it("is idempotent: the same event twice makes one upsert", async () => {
    const { db, deliver, seed, stripe, upserts } = setup();
    seed();
    expect((await deliver(subEvent("evt_1"))).status).toBe(200);
    const again = await deliver(subEvent("evt_1"));
    expect(again.status).toBe(200);
    expect(await again.json()).toEqual({ duplicate: true, received: true });
    expect(upserts()).toHaveLength(1);
    expect(stripe.sent("GET", /subscriptions/)).toHaveLength(1);
    expect(db.tables.billing_events).toHaveLength(1);
    expect(db.tables.billing_events[0].processed_at).toBeTruthy();
  });

  it("a failed processing answers 500, leaves the event unprocessed, and the retry processes it", async () => {
    const { db, deliver, seed, stripe, upserts } = setup();
    seed();
    stripe.failNext(503);
    const failed = await deliver(subEvent("evt_1"));
    expect(failed.status).toBe(500);
    expect(await failed.json()).toEqual({ error: "processing_failed" });
    expect(db.tables.billing_events).toMatchObject([{ event_id: "evt_1", processed_at: null }]);
    expect(upserts()).toHaveLength(0);

    expect((await deliver(subEvent("evt_1"))).status).toBe(200);
    expect(upserts()).toHaveLength(1);
    expect(db.tables.billing_events[0].processed_at).toBeTruthy();

    // The same when the database is what fails.
    db.failNext("subscriptions", "upsert");
    expect((await deliver(subEvent("evt_2"))).status).toBe(500);
    expect((await deliver(subEvent("evt_2"))).status).toBe(200);
    expect(upserts()).toHaveLength(2);
  });

  it("stores ids, status and dates in the event extract, never the payload", async () => {
    const { db, deliver, seed } = setup();
    seed();
    await deliver(subEvent("evt_1", "customer.subscription.updated", { customer_email: "anna@example.test", id: "sub_1", secret_note: "x" }));
    const [event] = db.tables.billing_events;
    expect(event).toMatchObject({ event_id: "evt_1", source: "stripe", type: "customer.subscription.updated" });
    expect(event.extract).toEqual({
      current_period_end: "2027-01-02T12:00:00.000Z",
      livemode: false,
      status: "active",
      stripe_status: "active",
      subscription_id: "sub_1",
    });
    expect(JSON.stringify(db.tables)).not.toContain("example.test");
    expect(JSON.stringify(db.tables)).not.toContain("secret_note");
  });

  it.each([
    ["trialing", "active", true],
    ["active", "active", true],
    ["past_due", "billing_retry", false],
    ["unpaid", "billing_retry", false],
    ["canceled", "expired", false],
    ["incomplete_expired", "expired", false],
    ["paused", "expired", false],
  ])("maps Stripe status %s to %s", async (stripeStatus, status, renews) => {
    const { db, deliver, seed } = setup();
    seed({ status: stripeStatus });
    expect((await deliver(subEvent("evt_1"))).status).toBe(200);
    expect(db.tables.subscriptions).toMatchObject([{ status, will_renew: renews }]);
    expect(mapStatus(stripeStatus)).toBe(status);
  });

  it("does not store an incomplete subscription (or an unknown status), and still acknowledges", async () => {
    for (const status of ["incomplete", "something_new"]) {
      const { db, deliver, seed } = setup();
      seed({ status });
      expect((await deliver(subEvent("evt_1"))).status).toBe(200);
      expect(db.tables.subscriptions).toHaveLength(0);
      expect(db.tables.billing_events[0]).toMatchObject({ extract: { skipped: "incomplete", stripe_status: status } });
      expect(db.tables.billing_events[0].processed_at).toBeTruthy();
      expect(mapStatus(status)).toBeNull();
    }
  });

  it("will_renew is false once cancel_at_period_end is set", () => {
    expect(willRenew({ cancel_at_period_end: false, status: "active" })).toBe(true);
    expect(willRenew({ cancel_at_period_end: false, status: "trialing" })).toBe(true);
    expect(willRenew({ cancel_at_period_end: true, status: "active" })).toBe(false);
    expect(willRenew({ cancel_at_period_end: false, status: "past_due" })).toBe(false);
  });

  it("reads the period end from the subscription (older API) and from the item (newer API)", async () => {
    for (const periodOn of ["subscription", "item"] as const) {
      const { db, deliver, seed } = setup();
      seed({ periodOn });
      await deliver(subEvent("evt_1"));
      expect(db.tables.subscriptions[0].current_period_end).toBe("2027-01-02T12:00:00.000Z");
    }
  });

  it("environment follows livemode; the product id follows the price", async () => {
    const { db, deliver, seed } = setup();
    seed({ livemode: true, price: "price_monthly" });
    await deliver(subEvent("evt_1"));
    expect(db.tables.subscriptions[0]).toMatchObject({ environment: "production", product_id: "se.altu.draw.plus.monthly" });
    expect(productIdOf("price_yearly")).toBe("se.altu.draw.plus.yearly");
    expect(productIdOf("price_other")).toBe("price_other");
  });

  it("a completed checkout links its consent rows to the subscription (they are kept under it after the account is deleted)", async () => {
    const { db, deliver, seed } = setup();
    seed();
    db.seed("billing_consents", { kind: "immediate_start", reference: "cs_1", user_id: USER_A });
    db.seed("billing_consents", { kind: "withdrawal_info", reference: "cs_1", user_id: USER_A, version: "2026-12-02" });
    db.seed("billing_consents", { kind: "immediate_start", reference: "cs_abandoned", user_id: USER_A });
    expect((await deliver(subEvent("evt_1", "checkout.session.completed", { client_reference_id: USER_A, id: "cs_1", subscription: "sub_1" }))).status).toBe(200);
    expect(db.tables.billing_consents.map((row) => [row.reference, row.stripe_subscription_id ?? null])).toEqual([
      ["cs_1", "sub_1"],
      ["cs_1", "sub_1"],
      ["cs_abandoned", null],
    ]);
  });

  it("finds the account by metadata, then client_reference_id, then the customer", async () => {
    const byReference = setup();
    byReference.seed({ metadata: {} });
    await byReference.deliver(subEvent("evt_1", "checkout.session.completed", { client_reference_id: USER_B, id: "cs_1", mode: "subscription", subscription: "sub_1" }));
    expect(byReference.db.tables.subscriptions).toMatchObject([{ user_id: USER_B }]);

    const byCustomer = setup();
    byCustomer.seed({ customer: "cus_9", metadata: {} });
    byCustomer.db.seed("billing_customers", { stripe_customer_id: "cus_9", user_id: USER_A });
    await byCustomer.deliver(subEvent("evt_1", "invoice.paid", { id: "in_1", subscription: "sub_1" }));
    expect(byCustomer.db.tables.subscriptions).toMatchObject([{ user_id: USER_A }]);

    const metadataWins = setup();
    metadataWins.seed();
    await metadataWins.deliver(subEvent("evt_1", "checkout.session.completed", { client_reference_id: USER_B, id: "cs_1", subscription: "sub_1" }));
    expect(metadataWins.db.tables.subscriptions).toMatchObject([{ user_id: USER_A }]);

    const nobody = setup();
    nobody.seed({ metadata: { user_id: "not-a-uuid" } });
    expect((await nobody.deliver(subEvent("evt_1"))).status).toBe(200);
    expect(nobody.db.tables.subscriptions).toHaveLength(0);
    expect(nobody.db.tables.billing_events[0].extract).toMatchObject({ skipped: "no_user" });
  });

  it("finds the subscription of every handled event type", () => {
    expect(subscriptionOfEvent("customer.subscription.deleted", { id: "sub_1" })).toEqual({ id: "sub_1" });
    expect(subscriptionOfEvent("checkout.session.completed", { client_reference_id: "u", subscription: { id: "sub_1" } })).toEqual({ hint: "u", id: "sub_1" });
    expect(subscriptionOfEvent("invoice.paid", { subscription: "sub_1" })).toEqual({ id: "sub_1" });
    expect(subscriptionOfEvent("invoice.payment_failed", { parent: { subscription_details: { subscription: "sub_1" } } })).toEqual({ id: "sub_1" });
    expect(subscriptionOfEvent("invoice.paid", { id: "in_1" })).toEqual({ id: undefined });
  });

  it("handles every subscribed event type by syncing the subscription", async () => {
    const { db, deliver, seed, upserts } = setup();
    seed();
    let n = 0;
    for (const type of WEBHOOK_EVENTS) {
      const object = type.startsWith("customer.subscription.") ? { id: "sub_1" } : { id: "x", subscription: "sub_1" };
      expect((await deliver(subEvent(`evt_${(n += 1)}`, type, object))).status, type).toBe(200);
    }
    expect(upserts()).toHaveLength(WEBHOOK_EVENTS.length);
    expect(db.tables.subscriptions).toHaveLength(1);
  });

  it("acknowledges unknown event types, and events without a subscription, without recording them", async () => {
    const { db, deliver, stripe } = setup();
    for (const event of [subEvent("evt_1", "payment_intent.succeeded", { id: "pi_1" }), subEvent("evt_2", "invoice.paid", { id: "in_1" })]) {
      const response = await deliver(event);
      expect(response.status).toBe(200);
      expect(await response.json()).toEqual({ ignored: true, received: true });
    }
    expect(db.tables.billing_events).toHaveLength(0);
    expect(stripe.requests).toHaveLength(0);
  });

  it("refuses a signed body that is not an event", async () => {
    const { deliver } = setup();
    expect((await deliver({ hello: "world" })).status).toBe(400);
  });

  it("acknowledges an event for a subscription Stripe no longer has, or whose account was deleted", async () => {
    const gone = setup();
    expect((await gone.deliver(subEvent("evt_1", "customer.subscription.deleted", { id: "sub_gone" }))).status).toBe(200);
    expect(gone.db.tables.billing_events[0].extract).toMatchObject({ skipped: "missing" });

    const deleted = setup();
    deleted.seed({ metadata: { user_id: "33333333-3333-4333-8333-333333333333" }, status: "canceled" });
    expect((await deleted.deliver(subEvent("evt_1", "customer.subscription.deleted"))).status).toBe(200);
    expect(deleted.db.tables.subscriptions).toHaveLength(0);
    expect(deleted.db.tables.billing_events[0].extract).toMatchObject({ skipped: "user_gone" });
  });

  it("keeps a withdrawn subscription revoked when Stripe reports it cancelled", async () => {
    const { db, deliver, seed } = setup();
    seed({ status: "canceled" });
    db.seed("subscriptions", { current_period_end: null, external_id: "sub_1", product_id: "se.altu.draw.plus.yearly", source: "stripe", status: "revoked", user_id: USER_A, will_renew: false });
    await deliver(subEvent("evt_1", "customer.subscription.deleted"));
    expect(db.tables.subscriptions).toMatchObject([{ status: "revoked", will_renew: false }]);
  });
});
