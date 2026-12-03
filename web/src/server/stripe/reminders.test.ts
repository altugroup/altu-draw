// SPDX-License-Identifier: AGPL-3.0-or-later

import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import { call, TEST_ENV, unix, USER_A, USER_B, world } from "./fakes";
import { handleRenewalReminders } from "./reminders";
import { DAY_MS } from "./time";

beforeEach(() => {
  for (const [name, value] of Object.entries(TEST_ENV)) vi.stubEnv(name, value);
  vi.spyOn(console, "error").mockImplementation(() => {});
});
afterEach(() => {
  vi.unstubAllEnvs();
  vi.restoreAllMocks();
});

const YEARLY = "se.altu.draw.plus.yearly";
const CRON = { authorization: `Bearer ${TEST_ENV.CRON_SECRET}` };

/** The clock reads 2026-12-02 12:00 UTC: the window is 1 January 12:00 to 8 January 12:00. */
function setup() {
  const w = world();
  w.db.addUser(USER_A, "anna@example.test");
  w.db.addUser(USER_B, "bo@example.test", { lang: "en" });
  const add = (id: string, end: string, extra: { product?: string; rowRenews?: boolean; stripe?: Record<string, unknown>; user?: string } = {}) => {
    const product = extra.product ?? YEARLY;
    w.stripe.addSubscription({
      current_period_end: unix(end),
      id,
      metadata: { user_id: extra.user ?? USER_A },
      price: product === YEARLY ? "price_yearly" : "price_monthly",
      status: "active",
      unitAmount: product === YEARLY ? 34_900 : 4900,
      ...extra.stripe,
    });
    w.db.seed("subscriptions", { current_period_end: new Date(end).toISOString(), external_id: id, product_id: product, source: "stripe", status: "active", user_id: extra.user ?? USER_A, will_renew: extra.rowRenews ?? true });
  };
  const run = (method = "GET", headers: Record<string, string> = CRON) => handleRenewalReminders(call("/api/billing/renewal-reminders", { headers, method }), w.deps);
  return { ...w, add, run };
}

describe("/api/billing/renewal-reminders", () => {
  it("does not exist under Managed Payments, nor without its keys or without mail", async () => {
    for (const [name, value] of [["STRIPE_MANAGED_PAYMENTS", "1"], ["CRON_SECRET", ""], ["STRIPE_PRICE_YEARLY", ""], ["STRIPE_SECRET_KEY", ""], ["SUPABASE_SERVICE_ROLE_KEY", ""], ["SMTP_HOST", ""]]) {
      const { add, outbox, run } = setup();
      add("sub_1", "2027-01-05T10:00:00Z");
      vi.stubEnv(name, value);
      expect((await run()).status, name).toBe(404);
      expect(outbox).toHaveLength(0);
      vi.stubEnv(name, TEST_ENV[name as keyof typeof TEST_ENV]);
    }
  });

  it("answers 401 without the cron secret", async () => {
    const { add, outbox, run } = setup();
    add("sub_1", "2027-01-05T10:00:00Z");
    const attempts: Record<string, string>[] = [{}, { authorization: "Bearer wrong-secret" }, { authorization: TEST_ENV.CRON_SECRET }];
    for (const headers of attempts) {
      const response = await run("GET", headers);
      expect(response.status).toBe(401);
      expect(await response.json()).toEqual({ error: "unauthorized" });
    }
    expect(outbox).toHaveLength(0);
  });

  it("reminds exactly the active, renewing yearly subscriptions 30 to 37 days from renewal", async () => {
    const { add, db, outbox, run, stripe } = setup();
    add("sub_in", "2027-01-05T10:00:00Z");
    add("sub_edge_low", "2027-01-01T12:00:00Z", { user: USER_B });
    add("sub_too_soon", "2027-01-01T11:59:00Z");
    add("sub_too_far", "2027-01-08T12:01:00Z");
    add("sub_monthly", "2027-01-05T10:00:00Z", { product: "se.altu.draw.plus.monthly" });
    add("sub_cancelled", "2027-01-05T10:00:00Z", { rowRenews: false });
    // The row is stale: Stripe knows it was set to cancel.
    add("sub_stale", "2027-01-05T10:00:00Z", { stripe: { cancel_at_period_end: true } });
    db.tables.subscriptions.find((row) => row.external_id === "sub_too_soon")!.status = "active";

    const response = await run();
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({ already_sent: 0, checked: 3, failed: 0, sent: 2, skipped: 1 });
    expect(outbox.map((mail) => mail.to).sort()).toEqual(["anna@example.test", "bo@example.test"]);
    // Only the candidates were looked up at Stripe.
    expect(stripe.sent("GET", /subscriptions/).map((entry) => entry.path).sort()).toEqual([
      "/v1/subscriptions/sub_edge_low",
      "/v1/subscriptions/sub_in",
      "/v1/subscriptions/sub_stale",
    ]);
  });

  it("writes the Swedish reminder by default and the English one when the account says so", async () => {
    const { add, outbox, run } = setup();
    add("sub_sv", "2027-01-05T10:00:00Z");
    add("sub_en", "2027-01-06T10:00:00Z", { user: USER_B });
    await run();
    const sv = outbox.find((mail) => mail.to === "anna@example.test")!;
    expect(sv.subject).toBe("Din årsprenumeration på Altu Draw förnyas den 5 januari 2027");
    expect(sv.text).toContain("Pris: 349 kr per år, inklusive moms");
    expect(sv.text).toContain("Förnyas: 5 januari 2027");
    expect(sv.text).toContain("Sista dag att säga upp: 4 januari 2027");
    expect(sv.text).toContain("Vill du fortsätta behöver du inte göra något.");
    expect(sv.text).toContain("öppna https://draw.example.test/app och gå till Inställningar → Prenumeration");

    const en = outbox.find((mail) => mail.to === "bo@example.test")!;
    expect(en.subject).toBe("Your Altu Draw yearly subscription renews on 6 January 2027");
    expect(en.text).toContain("Price: 349 kr per year, including VAT");
    expect(en.text).toContain("Renews: 6 January 2027");
    expect(en.text).toContain("Last day to cancel: 5 January 2027");
    expect(en.text).toContain("If you want to continue, you do not need to do anything.");
    expect(en.text).toContain("open https://draw.example.test/app and go to Settings → Subscription");
  });

  it("links to SITE_URL when it is set", async () => {
    const { add, outbox, run } = setup();
    vi.stubEnv("SITE_URL", "https://draw.altu.se/");
    add("sub_1", "2027-01-05T10:00:00Z");
    await run();
    expect(outbox[0].text).toContain("öppna https://draw.altu.se/app och");
  });

  it("sends once per subscription and period, on GET and POST alike, and never stores the address", async () => {
    const { add, db, outbox, run, setNow } = setup();
    add("sub_1", "2027-01-05T10:00:00Z");
    expect(await (await run("GET")).json()).toMatchObject({ sent: 1 });
    expect(await (await run("POST")).json()).toMatchObject({ already_sent: 1, sent: 0 });
    setNow(DAY_MS);
    expect(await (await run()).json()).toMatchObject({ already_sent: 1, sent: 0 });
    expect(outbox).toHaveLength(1);

    const end = unix("2027-01-05T10:00:00Z");
    expect(db.tables.billing_events).toMatchObject([
      {
        event_id: `renewal-reminder:sub_1:${end}`,
        extract: { period_end: "2027-01-05T10:00:00.000Z", subscription_id: "sub_1" },
        source: "internal",
        type: "renewal_reminder",
      },
    ]);
    expect(db.tables.billing_events[0].processed_at).toBeTruthy();
    expect(JSON.stringify(db.tables)).not.toContain("example.test");
  });

  it("reminds again before the next period's renewal", async () => {
    const { add, db, outbox, run, setNow, stripe } = setup();
    add("sub_1", "2027-01-05T10:00:00Z");
    await run();
    // A year on: the subscription renewed and its next renewal comes into the window.
    const next = "2028-01-05T10:00:00Z";
    (stripe.subscriptions.get("sub_1")!.items as { data: { current_period_end: number }[] }).data[0].current_period_end = unix(next);
    db.tables.subscriptions[0].current_period_end = new Date(next).toISOString();
    setNow("2027-12-03T12:00:00Z");
    expect(await (await run()).json()).toMatchObject({ sent: 1 });
    expect(outbox).toHaveLength(2);
    expect(outbox[1].subject).toBe("Din årsprenumeration på Altu Draw förnyas den 5 januari 2028");
  });

  it("a reminder that could not be sent fails the run and is sent on the next", async () => {
    const { add, db, failMail, outbox, run } = setup();
    add("sub_1", "2027-01-05T10:00:00Z");
    failMail();
    const failed = await run();
    expect(failed.status).toBe(500);
    expect(await failed.json()).toMatchObject({ failed: 1, sent: 0 });
    expect(db.tables.billing_events[0].processed_at).toBeNull();
    failMail(false);
    expect(await (await run()).json()).toMatchObject({ failed: 0, sent: 1 });
    expect(outbox).toHaveLength(1);
  });
});
