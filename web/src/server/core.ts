// SPDX-License-Identifier: AGPL-3.0-or-later

import "server-only";

import { createClient, type SupabaseClient } from "@supabase/supabase-js";

/**
 * What every server route shares: the environment, the service-role client,
 * who is calling, and small response helpers.
 *
 * Server routes exist only for billing, webhooks, account deletion and
 * maintenance, and handle identifiers only: no route reads or writes note
 * content, images or exports (docs/billing-contract.md; enforced by
 * src/server/no-content.test.ts).
 */

export const runtimeConfig = { dynamic: "force-dynamic", preferredRegion: "arn1", runtime: "nodejs" } as const;

/** An environment variable, or undefined when unset or empty. */
export function env(name: string): string | undefined {
  const value = process.env[name];
  return value && value.trim() !== "" ? value : undefined;
}

/** Whether every named variable is set. Routes answer 404 otherwise. */
export const configured = (...names: string[]) => names.every((name) => env(name) !== undefined);

/** The Supabase address as the server reaches it (a self-host may use an internal one). */
export const supabaseUrl = () =>
  (env("SUPABASE_URL") ?? env("NEXT_PUBLIC_SUPABASE_URL") ?? "http://127.0.0.1:44321").replace(/\/+$/, "");

export type Admin = SupabaseClient;

let adminClient: Admin | null = null;

/** The service-role client. Server only; the key never reaches a bundle. */
export function admin(): Admin {
  const key = env("SUPABASE_SERVICE_ROLE_KEY");
  if (!key) throw new Error("SUPABASE_SERVICE_ROLE_KEY is not set");
  adminClient ??= createClient(supabaseUrl(), key, {
    auth: { autoRefreshToken: false, detectSessionInUrl: false, persistSession: false },
  });
  return adminClient;
}

export type Caller = {
  /** When the caller last proved who they are (newest `amr` entry), in seconds; 0 when unknown. */
  authenticatedAt: number;
  email: string;
  id: string;
  token: string;
};

/** The newest authentication time in a Supabase access token's `amr` claim. */
export function newestAuthTime(token: string): number {
  try {
    const payload = JSON.parse(Buffer.from(token.split(".")[1] ?? "", "base64url").toString("utf8")) as {
      amr?: { timestamp?: number }[];
    };
    return Math.max(0, ...(payload.amr ?? []).map((entry) => Number(entry.timestamp) || 0));
  } catch {
    return 0;
  }
}

/**
 * The signed-in account behind a request, checked with the Auth server
 * (`Authorization: Bearer <access token>`), or null.
 */
export async function authenticate(request: Request, client: Admin = admin()): Promise<Caller | null> {
  const header = request.headers.get("authorization") ?? "";
  const token = /^Bearer\s+(.+)$/i.exec(header)?.[1]?.trim();
  if (!token) return null;
  const { data, error } = await client.auth.getUser(token);
  if (error || !data.user) return null;
  return { authenticatedAt: newestAuthTime(token), email: data.user.email ?? "", id: data.user.id, token };
}

/** Whether a cron-called route was called with `Authorization: Bearer $CRON_SECRET`. */
export function cronAuthorized(request: Request): boolean {
  const secret = env("CRON_SECRET");
  if (!secret) return false;
  const given = request.headers.get("authorization") ?? "";
  const expected = `Bearer ${secret}`;
  if (given.length !== expected.length) return false;
  let diff = 0;
  for (let i = 0; i < expected.length; i += 1) diff |= given.charCodeAt(i) ^ expected.charCodeAt(i);
  return diff === 0;
}

export const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { headers: { "cache-control": "no-store", "content-type": "application/json" }, status });

export const fail = (status: number, error: string, extra: Record<string, unknown> = {}) => json({ error, ...extra }, status);

/** What a route answers when it is not configured on this deployment. */
export const notConfigured = () => new Response("Not found", { status: 404 });

export type SubscriptionRow = {
  current_period_end: string | null;
  environment: string;
  external_id: string;
  product_id: string;
  source: "apple" | "stripe" | "manual";
  status: "active" | "grace" | "billing_retry" | "expired" | "revoked";
  user_id: string | null;
  will_renew: boolean;
};

export async function upsertSubscription(client: Admin, row: SubscriptionRow): Promise<void> {
  const { error } = await client
    .from("subscriptions")
    .upsert({ ...row, updated_at: new Date().toISOString() }, { onConflict: "source,external_id" });
  if (error) throw new Error(`subscriptions upsert failed: ${error.message}`);
}

/**
 * Note a billing event before handling it. Returns false when the same event
 * was already handled to the end (a redelivery): the caller then does
 * nothing. `extract` is minimised — ids, status, dates; never an email and
 * never the payload.
 */
export async function beginEvent(
  client: Admin,
  source: "apple" | "stripe" | "internal",
  eventId: string,
  type: string,
  extract: Record<string, unknown> = {}
): Promise<boolean> {
  const { data: existing, error: readError } = await client
    .from("billing_events")
    .select("processed_at")
    .eq("source", source)
    .eq("event_id", eventId)
    .maybeSingle();
  if (readError) throw new Error(`billing_events read failed: ${readError.message}`);
  if (existing?.processed_at) return false;
  const { error } = await client
    .from("billing_events")
    .upsert({ event_id: eventId, extract, source, type }, { onConflict: "source,event_id" });
  if (error) throw new Error(`billing_events write failed: ${error.message}`);
  return true;
}

/** Mark an event handled, so a redelivery is skipped. */
export async function finishEvent(
  client: Admin,
  source: "apple" | "stripe" | "internal",
  eventId: string,
  extract?: Record<string, unknown>
): Promise<void> {
  const { error } = await client
    .from("billing_events")
    .update({ processed_at: new Date().toISOString(), ...(extract ? { extract } : {}) })
    .eq("source", source)
    .eq("event_id", eventId);
  if (error) throw new Error(`billing_events update failed: ${error.message}`);
}
