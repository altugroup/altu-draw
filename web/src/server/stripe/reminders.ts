// SPDX-License-Identifier: AGPL-3.0-or-later

import "server-only";

import { beginEvent, configured, cronAuthorized, env, fail, finishEvent, json, notConfigured } from "../core";
import { mailConfigured } from "../email";
import { periodEnd, type StripeSubscription } from "./api";
import { guarded, managedPayments, stripeFor, type Deps } from "./deps";
import { contactOf, renewingBetween } from "./store";
import { renewalReminder } from "./texts";
import { PRODUCT_YEARLY } from "./webhook";
import { DAY_MS } from "./time";

export const REMINDER_KEYS = ["SUPABASE_SERVICE_ROLE_KEY", "STRIPE_SECRET_KEY", "STRIPE_PRICE_YEARLY", "CRON_SECRET"];

/** A reminder goes out when the renewal is this many days away (the cron runs daily, so normally at 36–37). */
export const REMINDER_WINDOW_DAYS = { from: 30, to: 37 } as const;

/**
 * `GET|POST /api/billing/renewal-reminders` — called daily by cron, for when
 * Altu is the seller (404 under Managed Payments). Every active, renewing
 * yearly Stripe subscription whose renewal is 30–37 days away gets the
 * reminder once per period; `billing_events` remembers which were sent.
 * The address is read from Supabase Auth when sending and is not stored.
 */
export function handleRenewalReminders(request: Request, deps: Deps): Promise<Response> {
  return guarded("renewal reminders", async () => {
    if (managedPayments() || !configured(...REMINDER_KEYS) || !mailConfigured()) return notConfigured();
    if (!cronAuthorized(request)) return fail(401, "unauthorized");

    const db = deps.admin();
    const stripe = stripeFor(deps);
    const yearly = env("STRIPE_PRICE_YEARLY") ?? "";
    const manageUrl = `${(env("SITE_URL") ?? new URL(request.url).origin).replace(/\/+$/, "")}/app`;
    const now = deps.now().getTime();
    const from = now + REMINDER_WINDOW_DAYS.from * DAY_MS;
    const to = now + REMINDER_WINDOW_DAYS.to * DAY_MS;

    const rows = await renewingBetween(db, PRODUCT_YEARLY, new Date(from), new Date(to));
    const counts = { already_sent: 0, checked: rows.length, failed: 0, sent: 0, skipped: 0 };

    for (const row of rows) {
      try {
        // The row says who might be due; Stripe says whether they are, and at what price.
        const sub = await stripe.get<StripeSubscription>(`/v1/subscriptions/${encodeURIComponent(row.external_id)}`);
        const end = periodEnd(sub);
        const price = sub.items?.data?.[0]?.price;
        const due =
          sub.status === "active" && !sub.cancel_at_period_end && price?.id === yearly && !!end && end * 1000 >= from && end * 1000 <= to;
        if (!due || !end || !row.user_id) {
          counts.skipped += 1;
          continue;
        }
        const renewsAt = new Date(end * 1000);
        const eventId = `renewal-reminder:${sub.id}:${end}`;
        const extract = { period_end: renewsAt.toISOString(), subscription_id: sub.id };
        if (!(await beginEvent(db, "internal", eventId, "renewal_reminder", extract))) {
          counts.already_sent += 1;
          continue;
        }
        const contact = await contactOf(db, row.user_id);
        if (!contact) {
          counts.skipped += 1;
          continue;
        }
        const mail = renewalReminder({
          amount: price?.unit_amount ?? null,
          currency: price?.currency ?? "sek",
          lang: contact.lang,
          manageUrl,
          renewsAt,
        });
        await deps.mail({ subject: mail.subject, text: mail.text, to: contact.email });
        await finishEvent(db, "internal", eventId, extract);
        counts.sent += 1;
      } catch (error) {
        counts.failed += 1;
        console.error(
          `[billing] renewal reminder for ${row.external_id} failed: ${error instanceof Error ? error.message : "unknown error"}`
        );
      }
    }
    // A failure shows as a failed cron run; the unsent ones are tried again on the next.
    return json(counts, counts.failed > 0 ? 500 : 200);
  });
}
