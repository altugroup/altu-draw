// SPDX-License-Identifier: AGPL-3.0-or-later

import "server-only";

import { beginEvent, configured, env, fail, finishEvent, json, notConfigured, upsertSubscription, type Admin, type SubscriptionRow } from "../core";
import { idOf, periodEnd, StripeError, type StripeClient, type StripeSubscription } from "./api";
import { stripeFor, type Deps } from "./deps";
import { verifyStripeSignature } from "./signature";
import { linkConsents, stripeSubscription, userOfCustomer } from "./store";

export const WEBHOOK_KEYS = ["SUPABASE_SERVICE_ROLE_KEY", "STRIPE_SECRET_KEY", "STRIPE_WEBHOOK_SECRET"];

/** The events the endpoint is subscribed to (docs/BILLING.md lists the same). Anything else is acknowledged and ignored. */
export const WEBHOOK_EVENTS = [
  "checkout.session.completed",
  "customer.subscription.created",
  "customer.subscription.updated",
  "customer.subscription.deleted",
  "customer.subscription.paused",
  "customer.subscription.resumed",
  "customer.subscription.trial_will_end",
  "invoice.paid",
  "invoice.payment_failed",
] as const;

/**
 * Stripe's subscription status as ours. `incomplete` (the first payment has
 * not gone through yet) and anything unknown is not stored: null.
 */
export function mapStatus(status: string): SubscriptionRow["status"] | null {
  switch (status) {
    case "trialing":
    case "active":
      return "active";
    case "past_due":
    case "unpaid":
      return "billing_retry";
    case "canceled":
    case "incomplete_expired":
    case "paused":
      return "expired";
    default:
      return null;
  }
}

/** The plan ids the clients know, shared with the App Store products. */
export const PRODUCT_MONTHLY = "se.altu.draw.plus.monthly";
export const PRODUCT_YEARLY = "se.altu.draw.plus.yearly";

/** `subscriptions.product_id` for a Stripe price: the plan's product id; an unknown price is stored as itself. */
export function productIdOf(priceId: string | undefined): string {
  if (priceId && priceId === env("STRIPE_PRICE_MONTHLY")) return PRODUCT_MONTHLY;
  if (priceId && priceId === env("STRIPE_PRICE_YEARLY")) return PRODUCT_YEARLY;
  return priceId ?? "unknown";
}

export const willRenew = (sub: Pick<StripeSubscription, "cancel_at_period_end" | "status">) =>
  !sub.cancel_at_period_end && (sub.status === "trialing" || sub.status === "active");

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

type StripeEvent = {
  data?: { object?: Record<string, unknown> };
  id?: unknown;
  livemode?: unknown;
  type?: unknown;
};

/** The subscription an event is about, and (for a completed checkout) the account that started it. */
export function subscriptionOfEvent(type: string, object: Record<string, unknown>): { hint?: string; id?: string } {
  const ref = (value: unknown) => idOf(value as string | { id: string } | null | undefined);
  if (type.startsWith("customer.subscription.")) return { id: ref(object.id) };
  if (type === "checkout.session.completed") {
    const hint = typeof object.client_reference_id === "string" ? object.client_reference_id : undefined;
    return { hint, id: ref(object.subscription) };
  }
  // Invoices: `subscription` before API version 2025-03-31, `parent.subscription_details.subscription` from it.
  const parent = object.parent as { subscription_details?: { subscription?: unknown } } | null | undefined;
  return { id: ref(object.subscription) ?? ref(parent?.subscription_details?.subscription) };
}

export type SyncResult = {
  current_period_end?: string | null;
  skipped?: "incomplete" | "missing" | "no_user" | "user_gone";
  status?: SubscriptionRow["status"];
  stripe_status?: string;
  subscription_id: string;
};

/**
 * Bring one subscription's row in line with Stripe. The subscription is read
 * from Stripe here and now: nothing an event carried is used, except
 * `hintUserId` (a checkout's `client_reference_id`) when the subscription
 * itself does not name its account.
 */
export async function syncSubscription(db: Admin, stripe: StripeClient, subscriptionId: string, hintUserId?: string): Promise<SyncResult> {
  let sub: StripeSubscription;
  try {
    sub = await stripe.get<StripeSubscription>(`/v1/subscriptions/${encodeURIComponent(subscriptionId)}`);
  } catch (error) {
    if (error instanceof StripeError && error.status === 404) return { skipped: "missing", subscription_id: subscriptionId };
    throw error;
  }

  const mapped = mapStatus(sub.status);
  if (!mapped) return { skipped: "incomplete", stripe_status: sub.status, subscription_id: sub.id };

  const customer = idOf(sub.customer);
  const named = [sub.metadata?.user_id, hintUserId].find((value) => typeof value === "string" && UUID.test(value));
  const userId = named ?? (customer ? await userOfCustomer(db, customer) : null);
  if (!userId) return { skipped: "no_user", stripe_status: sub.status, subscription_id: sub.id };

  const end = periodEnd(sub);
  const current_period_end = end ? new Date(end * 1000).toISOString() : null;
  // A withdrawn contract stays `revoked`: Stripe only knows it as cancelled.
  const existing = mapped === "expired" ? await stripeSubscription(db, sub.id) : null;
  const status = existing?.status === "revoked" ? "revoked" : mapped;

  try {
    await upsertSubscription(db, {
      current_period_end,
      environment: sub.livemode ? "production" : "test",
      external_id: sub.id,
      product_id: productIdOf(sub.items?.data?.[0]?.price?.id),
      source: "stripe",
      status,
      user_id: userId,
      will_renew: willRenew(sub),
    });
  } catch (error) {
    // The account was deleted (its rows went with it); there is nothing left to keep in step.
    if (error instanceof Error && /foreign key/i.test(error.message)) {
      return { skipped: "user_gone", stripe_status: sub.status, subscription_id: sub.id };
    }
    throw error;
  }
  return { current_period_end, status, stripe_status: sub.status, subscription_id: sub.id };
}

/**
 * `POST /api/billing/stripe/webhook` — Stripe's events. The raw body is
 * verified against `Stripe-Signature`; a handled event id is never handled
 * twice; a failure answers 500 so Stripe delivers it again.
 */
export async function handleWebhook(request: Request, deps: Deps): Promise<Response> {
  if (!configured(...WEBHOOK_KEYS)) return notConfigured();
  const payload = await request.text();
  const secret = env("STRIPE_WEBHOOK_SECRET") ?? "";
  if (!verifyStripeSignature(payload, request.headers.get("stripe-signature"), secret, deps.now().getTime())) {
    return fail(400, "bad_signature");
  }

  let event: StripeEvent;
  try {
    event = JSON.parse(payload) as StripeEvent;
  } catch {
    return fail(400, "bad_request");
  }
  const { id, type } = event;
  const object = event.data?.object;
  if (typeof id !== "string" || typeof type !== "string" || !object || typeof object !== "object") return fail(400, "bad_request");
  if (!(WEBHOOK_EVENTS as readonly string[]).includes(type)) return json({ ignored: true, received: true });

  const target = subscriptionOfEvent(type, object);
  // A one-off payment's checkout or invoice: not ours to track.
  if (!target.id) return json({ ignored: true, received: true });

  try {
    const db = deps.admin();
    const extract = { livemode: event.livemode === true, subscription_id: target.id };
    if (!(await beginEvent(db, "stripe", id, type, extract))) return json({ duplicate: true, received: true });
    // The consent rows of this checkout were stored with the session id: they now name the subscription too.
    if (type === "checkout.session.completed" && typeof object.id === "string") await linkConsents(db, object.id, target.id);
    const result = await syncSubscription(db, stripeFor(deps), target.id, target.hint);
    await finishEvent(db, "stripe", id, { ...extract, ...result });
    return json({ received: true });
  } catch (error) {
    // Ids only: the payload is never logged or stored.
    console.error(`[billing] stripe webhook ${id} (${type}) failed: ${error instanceof Error ? error.message : "unknown error"}`);
    return fail(500, "processing_failed");
  }
}
