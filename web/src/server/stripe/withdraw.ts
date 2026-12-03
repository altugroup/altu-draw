// SPDX-License-Identifier: AGPL-3.0-or-later

import "server-only";

import { authenticate, configured, env, fail, json, notConfigured } from "../core";
import { mailConfigured } from "../email";
import { idOf, periodEnd, periodStart, type FormParams, type StripeInvoice, type StripeSubscription } from "./api";
import { addDays, isoDay, nextWorkingDay, type Day } from "./holidays";
import { guarded, managedPayments, readBody, stripeFor, type Deps } from "./deps";
import { consentsOf, markRevoked, recordConsent, subscriptionsOf } from "./store";
import { withdrawalReceipt, type Refund } from "./texts";
import { DAY_MS, stockholm, stockholmMidnight, type Lang } from "./time";

export const WITHDRAW_KEYS = ["SUPABASE_SERVICE_ROLE_KEY", "STRIPE_SECRET_KEY"];

/** How far our clock and Stripe's may disagree when matching a consent to the subscription it preceded. */
const CLOCK_SLACK_MS = 5 * 60_000;

/** The length of the right of withdrawal, in calendar days. */
export const WITHDRAWAL_DAYS = 14;

export type WithdrawalPeriod = {
  /**
   * The end of the period: 24:00 Swedish time on `lastDay`, held as the
   * instant the following Swedish day begins. Exclusive: a withdrawal
   * received strictly before it is in time, one received at it is too late.
   */
  deadline: Date;
  /** Whether the fourteenth day was a non-working day, so the period runs on to the next working day. */
  extended: boolean;
  /** The last calendar day, in Swedish time, on which the contract can be withdrawn. This is the date to show. */
  lastDay: Day;
};

/**
 * The withdrawal period of a contract concluded at `concludedAt`, counted as
 * Regulation (EEC, Euratom) No 1182/71 prescribes, on the Swedish calendar:
 *
 * - the day the contract was concluded is not counted: day 1 is the day
 *   after it (Article 3(1));
 * - the period ends when the last hour of day 14 ends (Article 3(2)(b));
 * - if day 14 is a Saturday, a Sunday or a public holiday, it ends when the
 *   last hour of the next working day ends (Article 3(4)).
 *
 * Calendar days are counted, not 24-hour blocks, so a daylight-saving change
 * inside the period makes it an hour shorter or longer and never moves the
 * last day.
 */
export function withdrawalPeriod(concludedAt: Date): WithdrawalPeriod {
  const wall = stockholm(concludedAt);
  const fourteenth = addDays({ day: wall.day, month: wall.month, year: wall.year }, WITHDRAWAL_DAYS);
  const lastDay = nextWorkingDay(fourteenth);
  return {
    deadline: stockholmMidnight(lastDay.year, lastDay.month, lastDay.day + 1),
    extended: isoDay(lastDay) !== isoDay(fourteenth),
    lastDay,
  };
}

/** The first instant that is too late to withdraw (see `WithdrawalPeriod.deadline`). */
export const withdrawalDeadline = (concludedAt: Date): Date => withdrawalPeriod(concludedAt).deadline;

/** What paid an invoice, as `POST /v1/refunds` wants it named. */
export function paymentOf(invoice: StripeInvoice): FormParams | null {
  const paid = invoice.payments?.data?.find((entry) => entry.status === "paid")?.payment;
  const intent = idOf(paid?.payment_intent) ?? idOf(invoice.payment_intent);
  if (intent) return { payment_intent: intent };
  const charge = idOf(paid?.charge) ?? idOf(invoice.charge);
  return charge ? { charge } : null;
}

export type RefundPlan = {
  /** To return, in the currency's smallest unit. */
  amount: number;
  currency: string;
  /** Kept for the days used. */
  kept: number;
  paid: number;
  payment: FormParams | null;
  usedDays: number;
};

/**
 * What to return when a contract is withdrawn at `receivedAt`: everything
 * paid on the latest invoice, less — when the customer asked for an
 * immediate start — the share of the paid period that was used, counted in
 * completed days.
 */
export function refundPlan(sub: StripeSubscription, receivedAt: Date, proRata: boolean): RefundPlan {
  const invoice = sub.latest_invoice && typeof sub.latest_invoice === "object" ? sub.latest_invoice : null;
  const currency = invoice?.currency ?? sub.items?.data?.[0]?.price?.currency ?? "sek";
  if (!invoice || invoice.status !== "paid" || !(invoice.amount_paid > 0)) {
    return { amount: 0, currency, kept: 0, paid: 0, payment: null, usedDays: 0 };
  }
  const paid = invoice.amount_paid;
  const start = periodStart(sub);
  const end = periodEnd(sub);
  let kept = 0;
  let usedDays = 0;
  if (proRata && start && end && end > start) {
    const totalDays = Math.max(1, Math.round((end - start) / 86_400));
    usedDays = Math.min(totalDays, Math.max(0, Math.floor((receivedAt.getTime() - start * 1000) / DAY_MS)));
    kept = Math.round((paid * usedDays) / totalDays);
  }
  return { amount: paid - kept, currency, kept, paid, payment: paymentOf(invoice), usedDays };
}

/**
 * `POST /api/billing/stripe/withdraw` — the statutory "withdraw from contract
 * here" function, for when Altu is the seller (plain Stripe; 404 under
 * Managed Payments, where Link handles withdrawal).
 *
 * Without `confirm: true` it answers what the confirmation step shows:
 * `{ eligible, subscription_started_at, deadline, last_day, email }`
 * (`last_day` is the date to show: the last Swedish calendar day of the
 * period; `deadline` is the instant that day ends). With it (and the
 * account's own email typed in) the withdrawal is recorded with its time,
 * the subscription is cancelled at once, the payment is refunded, the row
 * becomes `revoked`, and the receipt is emailed.
 */
export function handleWithdraw(request: Request, deps: Deps): Promise<Response> {
  return guarded("stripe withdraw", async () => {
    if (managedPayments() || !configured(...WITHDRAW_KEYS) || !mailConfigured()) return notConfigured();
    const db = deps.admin();
    const caller = await authenticate(request, db);
    if (!caller) return fail(401, "unauthorized");
    const body = await readBody(request);
    const lang: Lang = body.lang === "en" ? "en" : "sv";

    const rows = (await subscriptionsOf(db, caller.id)).filter((row) => row.source === "stripe");
    const withdrawals = await consentsOf(db, caller.id, "withdrawal");
    const row =
      rows.find((candidate) => ["active", "grace", "billing_retry"].includes(candidate.status)) ??
      // A withdrawal that was received but not finished (Stripe failed half-way) is finished by asking again.
      rows.find((candidate) => candidate.status === "expired" && withdrawals.some((entry) => entry.reference === candidate.external_id));
    if (!row) return rows[0]?.status === "revoked" ? fail(409, "already_withdrawn") : fail(404, "no_subscription");

    const stripe = stripeFor(deps);
    const path = `/v1/subscriptions/${encodeURIComponent(row.external_id)}`;
    const sub = await stripe.get<StripeSubscription>(path, { expand: ["latest_invoice.payments"] });
    const startedAt = new Date((sub.start_date ?? sub.created) * 1000);
    const { deadline, lastDay } = withdrawalPeriod(startedAt);
    const earlier = withdrawals.find((entry) => entry.reference === sub.id);
    const receivedAt = earlier ? new Date(earlier.created_at) : deps.now();
    const eligible = receivedAt.getTime() < deadline.getTime();

    if (body.confirm !== true) {
      return json({
        deadline: deadline.toISOString(),
        eligible,
        email: caller.email,
        last_day: isoDay(lastDay),
        subscription_started_at: startedAt.toISOString(),
      });
    }
    if (!eligible) return fail(409, "too_late");
    const typed = typeof body.email === "string" ? body.email.trim().toLowerCase() : "";
    if (!caller.email || typed !== caller.email.trim().toLowerCase()) return fail(400, "email_mismatch");

    // 1. The declaration itself, with the moment it was received.
    if (!earlier) await recordConsent(db, caller.id, "withdrawal", sub.id, receivedAt, sub.id);

    // 2. End the subscription now, without a final invoice or Stripe's own proration.
    if (sub.status !== "canceled" && sub.status !== "incomplete_expired") {
      await stripe.del(path, { invoice_now: false, prorate: false });
    }

    // 3. Money back: all of it, or less the days used when an immediate start was asked for before this subscription began.
    const asked = await consentsOf(db, caller.id, "immediate_start");
    const proRata = asked.some((entry) => new Date(entry.created_at).getTime() <= startedAt.getTime() + CLOCK_SLACK_MS);
    const plan = refundPlan(sub, receivedAt, proRata);
    let refund: Refund = { kind: "none" };
    let refunded = 0;
    if (plan.amount > 0) {
      try {
        if (!plan.payment) throw new Error("no payment to refund on the invoice");
        await stripe.post(
          "/v1/refunds",
          {
            ...plan.payment,
            amount: plan.amount,
            metadata: { reason: "withdrawal", subscription_id: sub.id, user_id: caller.id },
            reason: "requested_by_customer",
          },
          `withdraw-refund:${sub.id}`
        );
        refunded = plan.amount;
        refund =
          plan.kept > 0
            ? { amount: plan.amount, currency: plan.currency, kept: plan.kept, kind: "prorata", usedDays: plan.usedDays }
            : { amount: plan.amount, currency: plan.currency, kind: "full" };
      } catch (error) {
        // The withdrawal stands; the refund is then made by hand (docs/BILLING.md) within the 14 days.
        refund = { kind: "pending" };
        console.error(
          `[billing] withdrawal of ${sub.id}: refund of ${plan.amount} ${plan.currency} NOT made, refund it by hand: ` +
            (error instanceof Error ? error.message : "unknown error")
        );
      }
    }

    // 4. Access ends: the row is `revoked` (the webhook keeps it so).
    await markRevoked(db, sub.id, deps.now());

    // 5. The receipt, at once.
    const receipt = withdrawalReceipt({
      lang,
      plan: sub.items?.data?.[0]?.price?.id === env("STRIPE_PRICE_YEARLY") ? "yearly" : "monthly",
      receivedAt,
      reference: sub.id,
      refund,
      startedAt,
    });
    let receiptSent = true;
    try {
      await deps.mail({ subject: receipt.subject, text: receipt.text, to: caller.email });
    } catch (error) {
      receiptSent = false;
      console.error(
        `[billing] withdrawal of ${sub.id}: receipt NOT sent, send it by hand: ${error instanceof Error ? error.message : "unknown error"}`
      );
    }

    return json({
      currency: plan.currency,
      receipt_sent: receiptSent,
      received_at: receivedAt.toISOString(),
      refund_pending: refund.kind === "pending",
      refunded_amount: refunded,
      withdrawn: true,
    });
  });
}
