// SPDX-License-Identifier: AGPL-3.0-or-later

import "server-only";

import type { Admin, SubscriptionRow } from "../core";
import type { Lang } from "./time";

/**
 * Every database read and write of the Stripe routes, in one place. All of
 * it is identifiers, statuses and dates (docs/billing-contract.md); the one
 * address read (`contactOf`) is fetched at send time and never written.
 */

export type StoredSubscription = SubscriptionRow & { created_at?: string };

const check = (what: string, error: { message: string } | null) => {
  if (error) throw new Error(`${what} failed: ${error.message}`);
};

export async function billingEnabled(db: Admin): Promise<boolean> {
  const { data, error } = await db.from("app_config").select("billing_enabled").maybeSingle();
  check("app_config read", error);
  return data?.billing_enabled === true;
}

/** `is_entitled`: true for any granting source (Apple, Stripe, manual), and always when billing is off. */
export async function isEntitled(db: Admin, userId: string): Promise<boolean> {
  const { data, error } = await db.rpc("is_entitled", { p_uid: userId });
  check("is_entitled", error);
  return data === true;
}

/** Every subscription row of an account, newest first. */
export async function subscriptionsOf(db: Admin, userId: string): Promise<StoredSubscription[]> {
  const { data, error } = await db
    .from("subscriptions")
    .select("source,external_id,user_id,product_id,status,current_period_end,will_renew,environment,created_at")
    .eq("user_id", userId)
    .order("created_at", { ascending: false });
  check("subscriptions read", error);
  return (data ?? []) as StoredSubscription[];
}

export async function stripeSubscription(db: Admin, subscriptionId: string): Promise<StoredSubscription | null> {
  const { data, error } = await db
    .from("subscriptions")
    .select("source,external_id,user_id,product_id,status,current_period_end,will_renew,environment,created_at")
    .eq("source", "stripe")
    .eq("external_id", subscriptionId)
    .maybeSingle();
  check("subscriptions read", error);
  return (data ?? null) as StoredSubscription | null;
}

export async function markRevoked(db: Admin, subscriptionId: string, at: Date): Promise<void> {
  const { error } = await db
    .from("subscriptions")
    .update({ status: "revoked", updated_at: at.toISOString(), will_renew: false })
    .eq("source", "stripe")
    .eq("external_id", subscriptionId);
  check("subscriptions update", error);
}

export async function customerOf(db: Admin, userId: string): Promise<string | null> {
  const { data, error } = await db.from("billing_customers").select("stripe_customer_id").eq("user_id", userId).maybeSingle();
  check("billing_customers read", error);
  return (data?.stripe_customer_id as string | undefined) ?? null;
}

export async function userOfCustomer(db: Admin, customerId: string): Promise<string | null> {
  const { data, error } = await db
    .from("billing_customers")
    .select("user_id")
    .eq("stripe_customer_id", customerId)
    .maybeSingle();
  check("billing_customers read", error);
  return (data?.user_id as string | undefined) ?? null;
}

/** Remember an account's Stripe customer. If another request got there first, its customer wins and is returned. */
export async function saveCustomer(db: Admin, userId: string, customerId: string): Promise<string> {
  const { error } = await db.from("billing_customers").insert({ stripe_customer_id: customerId, user_id: userId });
  if (!error) return customerId;
  const existing = await customerOf(db, userId);
  if (existing) return existing;
  throw new Error(`billing_customers insert failed: ${error.message}`);
}

export type ConsentKind = "immediate_start" | "withdrawal" | "withdrawal_info";

/** A stored row as the routes read it (the `version` and `details` of a `withdrawal_info` row are evidence, read by people). */
export type Consent = { created_at: string; kind: ConsentKind; reference: string | null };

export type ConsentEntry = {
  /** What the row attests beyond its kind and time. Identifiers and codes only, never text typed by a person. */
  details?: Record<string, unknown>;
  kind: ConsentKind;
  /** Checkout session id / subscription id. */
  reference: string;
  /**
   * The Stripe subscription the row belongs to, when it is known as the row
   * is written (a withdrawal). A checkout's rows get it from the webhook
   * (`linkConsents`). It is what the row is kept under after the account is
   * deleted (migration 20261202000700_consent_retention.sql).
   */
  subscription?: string;
  /** The version of what was shown; required for `withdrawal_info` (`WITHDRAWAL_INFO_VERSION`). */
  version?: string;
};

/** Stores one or more consent rows of an account with one time, in one statement: all or none. */
export async function recordConsents(db: Admin, userId: string, at: Date, entries: ConsentEntry[]): Promise<void> {
  const { error } = await db.from("billing_consents").insert(
    entries.map((entry) => ({
      created_at: at.toISOString(),
      kind: entry.kind,
      reference: entry.reference,
      user_id: userId,
      // Only where there is something to say: the columns have defaults (`{}` and null).
      ...(entry.details ? { details: entry.details } : {}),
      ...(entry.version ? { version: entry.version } : {}),
      ...(entry.subscription ? { stripe_subscription_id: entry.subscription } : {}),
    }))
  );
  check("billing_consents insert", error);
}

export const recordConsent = (db: Admin, userId: string, kind: ConsentKind, reference: string, at: Date, subscription?: string): Promise<void> =>
  recordConsents(db, userId, at, [{ kind, reference, subscription }]);

/** A checkout completed: its consent rows (stored with the session id) now name the subscription it led to. */
export async function linkConsents(db: Admin, sessionId: string, subscriptionId: string): Promise<void> {
  const { error } = await db.from("billing_consents").update({ stripe_subscription_id: subscriptionId }).eq("reference", sessionId);
  check("billing_consents update", error);
}

export async function consentsOf(db: Admin, userId: string, kind: ConsentKind): Promise<Consent[]> {
  const { data, error } = await db
    .from("billing_consents")
    .select("kind,reference,created_at")
    .eq("user_id", userId)
    .eq("kind", kind)
    .order("created_at", { ascending: true });
  check("billing_consents read", error);
  return (data ?? []) as Consent[];
}

/** Active, renewing Stripe subscriptions of one product whose period ends inside a window. */
export async function renewingBetween(db: Admin, productId: string, from: Date, to: Date): Promise<StoredSubscription[]> {
  const { data, error } = await db
    .from("subscriptions")
    .select("source,external_id,user_id,product_id,status,current_period_end,will_renew,environment")
    .eq("source", "stripe")
    .eq("status", "active")
    .eq("will_renew", true)
    .eq("product_id", productId)
    .gte("current_period_end", from.toISOString())
    .lte("current_period_end", to.toISOString())
    .order("current_period_end", { ascending: true })
    .limit(1000);
  check("subscriptions read", error);
  return ((data ?? []) as StoredSubscription[]).filter((row) => row.user_id);
}

/**
 * Where to write to an account, read from Supabase Auth at send time. The
 * language is Swedish unless the account's `user_metadata` (`lang`, `locale`
 * or `language`) starts with "en".
 */
export async function contactOf(db: Admin, userId: string): Promise<{ email: string; lang: Lang } | null> {
  const { data, error } = await db.auth.admin.getUserById(userId);
  if (error || !data?.user?.email) return null;
  const meta = (data.user.user_metadata ?? {}) as Record<string, unknown>;
  const stated = [meta.lang, meta.locale, meta.language].find((value) => typeof value === "string") as string | undefined;
  return { email: data.user.email, lang: stated?.toLowerCase().startsWith("en") ? "en" : "sv" };
}
