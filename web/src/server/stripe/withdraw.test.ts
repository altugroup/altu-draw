// SPDX-License-Identifier: AGPL-3.0-or-later

import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import { call, TEST_ENV, unix, USER_A, world, type FakeSubscriptionInput } from "./fakes";
import { isoDay } from "./holidays";
import { handleWithdraw, paymentOf, withdrawalDeadline, withdrawalPeriod } from "./withdraw";

beforeEach(() => {
  for (const [name, value] of Object.entries(TEST_ENV)) vi.stubEnv(name, value);
  vi.spyOn(console, "error").mockImplementation(() => {});
});
afterEach(() => {
  vi.unstubAllEnvs();
  vi.restoreAllMocks();
});

const EMAIL = "anna@example.test";
const STARTED = "2026-11-28T10:00:00Z";

/** The clock reads 2026-12-02 12:00 UTC (13:00 in Sweden). */
function setup(sub: Partial<FakeSubscriptionInput> | null = {}, started = STARTED) {
  const w = world();
  const token = w.db.addUser(USER_A, EMAIL);
  if (sub) {
    const start = unix(started);
    w.stripe.addSubscription({
      amountPaid: 4900,
      current_period_end: start + 30 * 86_400,
      current_period_start: start,
      id: "sub_1",
      metadata: { user_id: USER_A },
      price: "price_monthly",
      start_date: start,
      status: "active",
      ...sub,
    });
    w.db.seed("subscriptions", { current_period_end: "2026-12-28T10:00:00.000Z", external_id: "sub_1", product_id: "se.altu.draw.plus.monthly", source: "stripe", status: "active", user_id: USER_A, will_renew: true });
  }
  const withdraw = (body: unknown, as: string | undefined = token) => handleWithdraw(call("/api/billing/stripe/withdraw", { body, token: as }), w.deps);
  return { ...w, token, withdraw };
}
const confirm = { confirm: true, email: EMAIL };

describe("POST /api/billing/stripe/withdraw", () => {
  it("does not exist under Managed Payments, nor without its keys or without mail", async () => {
    for (const [name, value] of [["STRIPE_MANAGED_PAYMENTS", "1"], ["STRIPE_SECRET_KEY", ""], ["SUPABASE_SERVICE_ROLE_KEY", ""], ["SMTP_HOST", ""], ["MAIL_FROM", ""]]) {
      const { db, stripe, withdraw } = setup();
      vi.stubEnv(name, value);
      const response = await withdraw(confirm);
      expect(response.status, name).toBe(404);
      expect(await response.text()).toBe("Not found");
      expect(stripe.requests).toHaveLength(0);
      expect(db.tables.subscriptions[0].status).toBe("active");
      vi.unstubAllEnvs();
      for (const [key, original] of Object.entries(TEST_ENV)) vi.stubEnv(key, original);
    }
  });

  it("answers 401 signed out and 404 no_subscription without a Stripe subscription", async () => {
    const { db, withdraw } = setup(null);
    expect((await withdraw(confirm, "")).status).toBe(401);
    db.seed("subscriptions", { current_period_end: null, external_id: "apple-1", product_id: "p", source: "apple", status: "active", user_id: USER_A });
    const response = await withdraw(confirm);
    expect(response.status).toBe(404);
    expect(await response.json()).toEqual({ error: "no_subscription" });
  });

  it("the first call (no confirm) describes the confirmation step and changes nothing", async () => {
    const { db, outbox, stripe, withdraw } = setup();
    for (const body of [{}, { confirm: false }, { confirm: "true", email: EMAIL }]) {
      const response = await withdraw(body);
      expect(response.status).toBe(200);
      expect(await response.json()).toEqual({
        // The fourteenth day after 28 November is Saturday 12 December, so the period runs to the end of Monday the 14th, Swedish time.
        deadline: "2026-12-14T23:00:00.000Z",
        eligible: true,
        email: EMAIL,
        last_day: "2026-12-14",
        subscription_started_at: "2026-11-28T10:00:00.000Z",
      });
    }
    expect(stripe.sent("DELETE", /./)).toHaveLength(0);
    expect(stripe.refunds).toHaveLength(0);
    expect(db.tables.billing_consents).toHaveLength(0);
    expect(db.tables.subscriptions[0].status).toBe("active");
    expect(outbox).toHaveLength(0);
  });

  it("refuses 409 too_late after the fourteen days, and says so in the first call", async () => {
    const late = setup({}, "2026-11-10T10:00:00Z");
    const preview = (await (await late.withdraw({})).json()) as { deadline: string; eligible: boolean };
    expect(preview).toMatchObject({ deadline: "2026-11-24T23:00:00.000Z", eligible: false, last_day: "2026-11-24" });
    const response = await late.withdraw(confirm);
    expect(response.status).toBe(409);
    expect(await response.json()).toEqual({ error: "too_late" });
    expect(late.stripe.sent("DELETE", /./)).toHaveLength(0);
    expect(late.db.tables.subscriptions[0].status).toBe("active");
    expect(late.outbox).toHaveLength(0);

    // On the last day it still works: more than 14 × 24 hours after the start, but the fourteenth day has not ended.
    const lastDay = setup({}, "2026-11-18T10:00:00Z");
    expect((await lastDay.withdraw(confirm)).status).toBe(200);
    // One second past midnight it does not.
    const justLate = setup({}, "2026-11-18T10:00:00Z");
    justLate.setNow("2026-12-02T23:00:01Z");
    expect((await justLate.withdraw(confirm)).status).toBe(409);
  });

  it("the deadline is exclusive: the last millisecond of the last day is in time, midnight is too late", async () => {
    // Started Wednesday 18 November: the period ends at 24:00 on Wednesday 2 December, which is 23:00 UTC.
    const before = setup({}, "2026-11-18T10:00:00Z");
    before.setNow("2026-12-02T22:59:59.999Z");
    expect(await (await before.withdraw({})).json()).toMatchObject({ deadline: "2026-12-02T23:00:00.000Z", eligible: true, last_day: "2026-12-02" });
    const inTime = await before.withdraw(confirm);
    expect(inTime.status).toBe(200);
    expect(await inTime.json()).toMatchObject({ received_at: "2026-12-02T22:59:59.999Z", withdrawn: true });

    const at = setup({}, "2026-11-18T10:00:00Z");
    at.setNow("2026-12-02T23:00:00.000Z");
    expect(await (await at.withdraw({})).json()).toMatchObject({ deadline: "2026-12-02T23:00:00.000Z", eligible: false, last_day: "2026-12-02" });
    const late = await at.withdraw(confirm);
    expect(late.status).toBe(409);
    expect(await late.json()).toEqual({ error: "too_late" });
    expect(at.db.tables.subscriptions[0].status).toBe("active");
  });

  it("a weekend extension is honoured by the route: withdrawn on the Monday after a Saturday deadline", async () => {
    // Started Saturday 28 November: day 14 is Saturday 12 December, so Monday 14 December still counts.
    const monday = setup();
    monday.setNow("2026-12-14T22:59:59.999Z");
    expect((await monday.withdraw(confirm)).status).toBe(200);
    const tuesday = setup();
    tuesday.setNow("2026-12-14T23:00:00.000Z");
    expect((await tuesday.withdraw(confirm)).status).toBe(409);
  });

  it("requires the account's own email typed in", async () => {
    const { db, stripe, withdraw } = setup();
    for (const body of [{ confirm: true }, { confirm: true, email: "other@example.test" }, { confirm: true, email: 5 }]) {
      const response = await withdraw(body);
      expect(response.status).toBe(400);
      expect(await response.json()).toEqual({ error: "email_mismatch" });
    }
    expect(stripe.sent("DELETE", /./)).toHaveLength(0);
    expect(db.tables.billing_consents).toHaveLength(0);
    expect((await withdraw({ confirm: true, email: "  Anna@Example.test " })).status).toBe(200);
  });

  it("without an immediate-start consent: cancels at once, refunds in full, revokes, records, emails the receipt", async () => {
    const { db, outbox, stripe, withdraw } = setup();
    const response = await withdraw(confirm);
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({
      currency: "sek",
      receipt_sent: true,
      received_at: "2026-12-02T12:00:00.000Z",
      refund_pending: false,
      refunded_amount: 4900,
      withdrawn: true,
    });

    expect(stripe.sent("GET", "/v1/subscriptions/sub_1")[0].params).toEqual({ "expand[0]": "latest_invoice.payments" });
    const [cancel] = stripe.sent("DELETE", "/v1/subscriptions/sub_1");
    expect(cancel.params).toEqual({ invoice_now: "false", prorate: "false" });
    expect(stripe.subscriptions.get("sub_1")?.status).toBe("canceled");

    const [refund] = stripe.sent("POST", "/v1/refunds");
    expect(refund.params).toEqual({
      amount: "4900",
      "metadata[reason]": "withdrawal",
      "metadata[subscription_id]": "sub_1",
      "metadata[user_id]": USER_A,
      payment_intent: "pi_sub_1",
      reason: "requested_by_customer",
    });
    expect(refund.idempotencyKey).toBe("withdraw-refund:sub_1");
    expect(stripe.refunds).toMatchObject([{ amount: 4900 }]);

    expect(db.tables.subscriptions).toMatchObject([{ external_id: "sub_1", status: "revoked", will_renew: false }]);
    expect(db.tables.billing_consents).toMatchObject([
      { created_at: "2026-12-02T12:00:00.000Z", kind: "withdrawal", reference: "sub_1", stripe_subscription_id: "sub_1", user_id: USER_A },
    ]);

    expect(outbox).toHaveLength(1);
    expect(outbox[0].to).toBe(EMAIL);
    expect(outbox[0].subject).toBe("Vi har tagit emot att du ångrar avtalet");
    expect(outbox[0].text).toContain("Mottaget: 2 december 2026 kl. 13:00 (svensk tid)");
    expect(outbox[0].text).toContain("Avtal: Altu Draw Plus, månadsprenumeration, som började 28 november 2026");
    expect(outbox[0].text).toContain("Referens: sub_1");
    expect(outbox[0].text).toContain("Vi betalar tillbaka 49 kr till samma betalsätt som du betalade med, inom 14 dagar.");
    // Nothing but ids and times was stored.
    expect(JSON.stringify(db.tables)).not.toContain("example.test");
  });

  it("with an immediate-start consent: keeps the days used and refunds the rest (English receipt)", async () => {
    const start = unix(STARTED);
    const { db, outbox, stripe, withdraw } = setup({ amountPaid: 34_900, current_period_end: start + 365 * 86_400, price: "price_yearly" });
    db.seed("billing_consents", { created_at: "2026-11-28T09:58:00.000Z", kind: "immediate_start", reference: "cs_test_1", user_id: USER_A });
    const response = await withdraw({ ...confirm, lang: "en" });
    // Four completed days of 365: 34 900 × 4 / 365 = 382 öre kept.
    expect(await response.json()).toMatchObject({ currency: "sek", refunded_amount: 34_518, withdrawn: true });
    expect(stripe.sent("POST", "/v1/refunds")[0].params.amount).toBe("34518");
    expect(outbox[0].subject).toBe("We received your withdrawal");
    expect(outbox[0].text).toContain("Received: 2 December 2026 at 13:00 (Swedish time)");
    expect(outbox[0].text).toContain("Contract: Altu Draw Plus, yearly subscription, started 28 November 2026");
    expect(outbox[0].text).toContain("you pay for the days you have used: 4 days, 3.82 kr. We refund 345.18 kr");
  });

  it("an immediate-start consent given after the subscription began (an abandoned later checkout) does not count", async () => {
    const { db, withdraw } = setup();
    db.seed("billing_consents", { created_at: "2026-12-01T09:00:00.000Z", kind: "immediate_start", reference: "cs_test_9", user_id: USER_A });
    expect(await (await withdraw(confirm)).json()).toMatchObject({ refunded_amount: 4900 });
  });

  it("during a free trial there is nothing to refund", async () => {
    const { db, outbox, stripe, withdraw } = setup({ amountPaid: 0, price: "price_yearly", status: "trialing" });
    const response = await withdraw(confirm);
    expect(await response.json()).toMatchObject({ refund_pending: false, refunded_amount: 0, withdrawn: true });
    expect(stripe.sent("POST", "/v1/refunds")).toHaveLength(0);
    expect(stripe.subscriptions.get("sub_1")?.status).toBe("canceled");
    expect(db.tables.subscriptions[0].status).toBe("revoked");
    expect(outbox[0].text).toContain("Du har inte betalat något, så det finns inget att betala tillbaka.");
  });

  it("a refund Stripe refuses does not undo the withdrawal: it is flagged for a manual refund", async () => {
    const { db, outbox, stripe, withdraw } = setup();
    stripe.payments.get("pi_sub_1")!.refunded = 4900;
    const response = await withdraw(confirm);
    expect(response.status).toBe(200);
    expect(await response.json()).toMatchObject({ refund_pending: true, refunded_amount: 0, withdrawn: true });
    expect(db.tables.subscriptions[0].status).toBe("revoked");
    expect(outbox[0].text).toContain("Vi betalar tillbaka det du har rätt till inom 14 dagar");
    expect(console.error).toHaveBeenCalledWith(expect.stringContaining("refund it by hand"));
  });

  it("a receipt that cannot be sent is reported, not hidden", async () => {
    const { db, failMail, withdraw } = setup();
    failMail();
    const response = await withdraw(confirm);
    expect(response.status).toBe(200);
    expect(await response.json()).toMatchObject({ receipt_sent: false, withdrawn: true });
    expect(db.tables.subscriptions[0].status).toBe("revoked");
  });

  it("answers 409 already_withdrawn afterwards", async () => {
    const { outbox, stripe, withdraw } = setup();
    await withdraw(confirm);
    const again = await withdraw(confirm);
    expect(again.status).toBe(409);
    expect(await again.json()).toEqual({ error: "already_withdrawn" });
    expect(stripe.refunds).toHaveLength(1);
    expect(outbox).toHaveLength(1);
  });

  it("a withdrawal that failed half-way is finished by asking again, with the first time received and one refund", async () => {
    const { db, outbox, setNow, stripe, withdraw } = setup();
    db.failNext("subscriptions", "update");
    expect((await withdraw(confirm)).status).toBe(500);
    expect(db.tables.subscriptions[0].status).toBe("active");
    expect(stripe.subscriptions.get("sub_1")?.status).toBe("canceled");

    setNow(3 * 3_600_000);
    const response = await withdraw(confirm);
    expect(response.status).toBe(200);
    expect(await response.json()).toMatchObject({ received_at: "2026-12-02T12:00:00.000Z", refunded_amount: 4900 });
    expect(stripe.sent("DELETE", /./)).toHaveLength(1);
    expect(stripe.refunds).toHaveLength(1);
    expect(stripe.payments.get("pi_sub_1")?.refunded).toBe(4900);
    expect(db.tables.billing_consents.filter((row) => row.kind === "withdrawal")).toHaveLength(1);
    expect(db.tables.subscriptions[0].status).toBe("revoked");
    expect(outbox).toHaveLength(1);
  });

  it("names the payment to refund on newer and older API shapes", () => {
    const base = { amount_paid: 1, currency: "sek", id: "in_1", status: "paid" };
    expect(paymentOf({ ...base, payments: { data: [{ payment: { payment_intent: "pi_1" }, status: "paid" }] } })).toEqual({ payment_intent: "pi_1" });
    expect(paymentOf({ ...base, payments: { data: [{ payment: { charge: "ch_1" }, status: "paid" }] } })).toEqual({ charge: "ch_1" });
    expect(paymentOf({ ...base, payment_intent: { id: "pi_2" } })).toEqual({ payment_intent: "pi_2" });
    expect(paymentOf({ ...base, charge: "ch_2" })).toEqual({ charge: "ch_2" });
    expect(paymentOf(base)).toBeNull();
  });
});

describe("the withdrawal period (Regulation 1182/71, Swedish calendar)", () => {
  const period = (concluded: string) => {
    const { deadline, extended, lastDay } = withdrawalPeriod(new Date(concluded));
    return { deadline: deadline.toISOString(), extended, lastDay: isoDay(lastDay) };
  };

  it("counts day 1 as the day after the contract, and ends when day 14 ends", () => {
    // Tuesday 10 November, mid-day: day 14 is Tuesday the 24th; 24:00 Swedish winter time is 23:00 UTC.
    expect(period("2026-11-10T10:00:00Z")).toEqual({ deadline: "2026-11-24T23:00:00.000Z", extended: false, lastDay: "2026-11-24" });
    // The first and the last second of the same Swedish day give the same deadline.
    expect(period("2026-11-09T23:00:00Z").lastDay).toBe("2026-11-24");
    expect(period("2026-11-10T22:59:59Z").lastDay).toBe("2026-11-24");
    expect(withdrawalDeadline(new Date("2026-11-10T10:00:00Z")).toISOString()).toBe("2026-11-24T23:00:00.000Z");
  });

  it("goes by the Swedish date of a late-evening purchase, not the UTC one", () => {
    // Winter, Monday 11 January 2027, 23:30 in Sweden (22:30 UTC): day 14 is Monday the 25th.
    expect(period("2027-01-11T22:30:00Z")).toEqual({ deadline: "2027-01-25T23:00:00.000Z", extended: false, lastDay: "2027-01-25" });
    // Half a minute past midnight (still the 11th in UTC): the contract is of the 12th, so one day more.
    expect(period("2027-01-11T23:00:30Z")).toEqual({ deadline: "2027-01-26T23:00:00.000Z", extended: false, lastDay: "2027-01-26" });
    // Summer, Monday 5 July 2027, 23:30 in Sweden (21:30 UTC): day 14 is Monday the 19th; 24:00 is 22:00 UTC.
    expect(period("2027-07-05T21:30:00Z")).toEqual({ deadline: "2027-07-19T22:00:00.000Z", extended: false, lastDay: "2027-07-19" });
    expect(period("2027-07-05T22:00:01Z")).toEqual({ deadline: "2027-07-20T22:00:00.000Z", extended: false, lastDay: "2027-07-20" });
    // 23:30 UTC is already the next day in Sweden: Sunday 29 November, so day 14 is Sunday 13 December and Monday counts.
    expect(period("2026-11-28T23:30:00Z")).toEqual({ deadline: "2026-12-14T23:00:00.000Z", extended: true, lastDay: "2026-12-14" });
  });

  it("counts calendar days across the change to summer time (29 March 2026)", () => {
    // Tuesday 17 March, 13:00 in Sweden (UTC+1). Day 14 is Tuesday 31 March, which ends at 22:00 UTC (UTC+2).
    const p = period("2026-03-17T12:00:00Z");
    expect(p).toEqual({ deadline: "2026-03-31T22:00:00.000Z", extended: false, lastDay: "2026-03-31" });
    // Day 1 began 2026-03-17T23:00Z: fourteen calendar days are one hour short of 14 × 24 hours.
    expect(Date.parse(p.deadline) - Date.parse("2026-03-17T23:00:00Z")).toBe(14 * 86_400_000 - 3_600_000);
  });

  it("counts calendar days across the change back to winter time (25 October 2026)", () => {
    // Tuesday 13 October, 14:00 in Sweden (UTC+2). Day 14 is Tuesday 27 October, which ends at 23:00 UTC (UTC+1).
    const p = period("2026-10-13T12:00:00Z");
    expect(p).toEqual({ deadline: "2026-10-27T23:00:00.000Z", extended: false, lastDay: "2026-10-27" });
    // Day 1 began 2026-10-13T22:00Z: one hour more than 14 × 24 hours.
    expect(Date.parse(p.deadline) - Date.parse("2026-10-13T22:00:00Z")).toBe(14 * 86_400_000 + 3_600_000);
  });

  it("a deadline on the very night the clocks change still ends at Swedish midnight", () => {
    // Saturday 14 March 2026 → day 14 is Saturday 28 March → Sunday 29 (clocks change) → Monday 30 March, ending 22:00 UTC.
    expect(period("2026-03-14T12:00:00Z")).toEqual({ deadline: "2026-03-30T22:00:00.000Z", extended: true, lastDay: "2026-03-30" });
    // Sunday 11 October 2026 → day 14 is Sunday 25 October (clocks change back) → Monday 26, ending 23:00 UTC.
    expect(period("2026-10-11T12:00:00Z")).toEqual({ deadline: "2026-10-26T23:00:00.000Z", extended: true, lastDay: "2026-10-26" });
  });

  it("runs to the end of Monday when day 14 is a Saturday or a Sunday", () => {
    // Saturday 28 November 2026 → Saturday 12 December → Monday 14 December.
    expect(period("2026-11-28T10:00:00Z")).toEqual({ deadline: "2026-12-14T23:00:00.000Z", extended: true, lastDay: "2026-12-14" });
    // Sunday 10 January 2027 → Sunday 24 January → Monday 25 January.
    expect(period("2027-01-10T10:00:00Z")).toEqual({ deadline: "2027-01-25T23:00:00.000Z", extended: true, lastDay: "2027-01-25" });
    // Friday 27 November 2026 → Friday 11 December: an ordinary working day, no extension.
    expect(period("2026-11-27T10:00:00Z")).toEqual({ deadline: "2026-12-11T23:00:00.000Z", extended: false, lastDay: "2026-12-11" });
  });

  it("runs past Easter when day 14 is Good Friday: to the Tuesday after Easter Monday", () => {
    // Friday 12 March 2027 → Good Friday 26 March → Saturday, Easter Sunday (28th, also the clock change), Easter Monday → Tuesday 30 March.
    expect(period("2027-03-12T10:00:00Z")).toEqual({ deadline: "2027-03-30T22:00:00.000Z", extended: true, lastDay: "2027-03-30" });
    // Easter Monday itself (29 March 2027) as day 14 → Tuesday.
    expect(period("2027-03-15T10:00:00Z").lastDay).toBe("2027-03-30");
    // 2028: Good Friday is 14 April → Tuesday 18 April.
    expect(period("2028-03-31T10:00:00Z")).toEqual({ deadline: "2028-04-18T22:00:00.000Z", extended: true, lastDay: "2028-04-18" });
  });

  it("runs past Midsummer, Ascension Day, National Day and All Saints' Day", () => {
    // Friday 11 June 2027 → Midsummer Eve 25 June → Midsummer Day, Sunday → Monday 28 June.
    expect(period("2027-06-11T10:00:00Z")).toEqual({ deadline: "2027-06-28T22:00:00.000Z", extended: true, lastDay: "2027-06-28" });
    // Thursday 22 April 2027 → Ascension Day 6 May → Friday 7 May.
    expect(period("2027-04-22T10:00:00Z")).toEqual({ deadline: "2027-05-07T22:00:00.000Z", extended: true, lastDay: "2027-05-07" });
    // Tuesday 23 May 2028 → National Day, Tuesday 6 June → Wednesday 7 June.
    expect(period("2028-05-23T10:00:00Z")).toEqual({ deadline: "2028-06-07T22:00:00.000Z", extended: true, lastDay: "2028-06-07" });
    // Saturday 23 October 2027 → All Saints' Day, Saturday 6 November → Monday 8 November.
    expect(period("2027-10-23T10:00:00Z")).toEqual({ deadline: "2027-11-08T23:00:00.000Z", extended: true, lastDay: "2027-11-08" });
  });

  it("runs past the Christmas and New Year clusters", () => {
    // Thursday 10 December 2026 → Christmas Eve (Thursday) → Christmas Day, Boxing Day (Saturday), Sunday → Monday 28 December.
    expect(period("2026-12-10T10:00:00Z")).toEqual({ deadline: "2026-12-28T23:00:00.000Z", extended: true, lastDay: "2026-12-28" });
    // Day 14 on Christmas Day or Boxing Day ends the same Monday.
    expect(period("2026-12-11T10:00:00Z").lastDay).toBe("2026-12-28");
    expect(period("2026-12-12T10:00:00Z").lastDay).toBe("2026-12-28");
    // Thursday 17 December 2026 → New Year's Eve → New Year's Day (Friday), weekend → Monday 4 January 2027.
    expect(period("2026-12-17T10:00:00Z")).toEqual({ deadline: "2027-01-04T23:00:00.000Z", extended: true, lastDay: "2027-01-04" });
    // Wednesday 23 December 2026 → Epiphany, Wednesday 6 January 2027 → Thursday 7 January.
    expect(period("2026-12-23T10:00:00Z")).toEqual({ deadline: "2027-01-07T23:00:00.000Z", extended: true, lastDay: "2027-01-07" });
    // Friday 10 December 2027 → Christmas Eve is a Friday → Saturday, Sunday (Boxing Day) → Monday 27 December.
    expect(period("2027-12-10T10:00:00Z").lastDay).toBe("2027-12-27");
  });

  it("always ends at a Swedish midnight after a working day, 14 to 19 days after the contract day", () => {
    for (let offset = 0; offset < 800; offset += 1) {
      const concluded = new Date(Date.parse("2026-01-01T11:00:00Z") + offset * 86_400_000);
      const { deadline, lastDay } = withdrawalPeriod(concluded);
      const lastMoment = new Intl.DateTimeFormat("sv-SE", { dateStyle: "short", timeStyle: "medium", timeZone: "Europe/Stockholm" }).format(new Date(deadline.getTime() - 1));
      expect(lastMoment, concluded.toISOString()).toBe(`${isoDay(lastDay)} 23:59:59`);
      const weekdayName = new Intl.DateTimeFormat("en-GB", { timeZone: "Europe/Stockholm", weekday: "short" }).format(new Date(deadline.getTime() - 1));
      expect(["Sat", "Sun"], concluded.toISOString()).not.toContain(weekdayName);
      const days = Math.round((Date.UTC(lastDay.year, lastDay.month - 1, lastDay.day) - Date.UTC(concluded.getUTCFullYear(), concluded.getUTCMonth(), concluded.getUTCDate())) / 86_400_000);
      expect(days, concluded.toISOString()).toBeGreaterThanOrEqual(14);
      expect(days, concluded.toISOString()).toBeLessThanOrEqual(19);
    }
  });
});
