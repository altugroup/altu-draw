// SPDX-License-Identifier: AGPL-3.0-or-later

import "server-only";

import { createHash, timingSafeEqual } from "node:crypto";

import { createClient } from "@supabase/supabase-js";

import { admin, configured, env, json, notConfigured, supabaseUrl, type Admin } from "../core";

/**
 * `POST /api/auth/review-code` `{ email, code }`: the App Review demo sign-in
 * (spec §17.1 "App Review sign-in"; docs/SUPABASE-CLOUD-SETUP.md §1.9).
 *
 * Apple's reviewers cannot read the emailed code, so one account has a fixed
 * code: REVIEW_EMAIL and REVIEW_CODE (six digits). The app shows nothing
 * different. It asks Supabase Auth as always; only when Auth refuses the code
 * as wrong or expired does it try this route with the same address and code.
 * Neither the address nor the code is in any client bundle.
 *
 * Exactly that pair answers with a session, made with the service-role
 * client: an admin magic link (no email is sent), whose hashed token is then
 * verified like a link click. Anything else answers 401, the same for a
 * wrong address and a wrong code. Ten tries per IP address per 15 minutes
 * (this server instance's memory). Nothing about a try is logged: not the
 * address, not the code, not the IP.
 *
 * Unset REVIEW_EMAIL, REVIEW_CODE or SUPABASE_SERVICE_ROLE_KEY: 404.
 */

export type ReviewSession = {
  access_token: string;
  expires_at?: number;
  expires_in?: number;
  refresh_token: string;
  token_type?: string;
  user: { email: string; id: string };
};

export type ReviewDeps = {
  /** The review account's address and code, already checked to be set and well formed. */
  code: string;
  email: string;
  /** The client address the limit counts against. */
  ip: (request: Request) => string;
  limiter: RateLimiter;
  /** Makes a session for the address, or null when Auth refuses. */
  signIn: (email: string) => Promise<ReviewSession | null>;
};

export const REVIEW_LIMIT = 10;
export const REVIEW_WINDOW_MS = 15 * 60 * 1000;

/** At most `limit` hits per key per window; fixed windows, kept in memory. */
export class RateLimiter {
  private readonly hits = new Map<string, { count: number; start: number }>();

  constructor(
    private readonly limit = REVIEW_LIMIT,
    private readonly windowMs = REVIEW_WINDOW_MS,
    private readonly now: () => number = Date.now
  ) {}

  /** Counts a try; false when the key has used up its window. */
  take(key: string): boolean {
    const at = this.now();
    // Forget finished windows so the map cannot grow without end.
    if (this.hits.size > 10_000) for (const [k, v] of this.hits) if (at - v.start >= this.windowMs) this.hits.delete(k);
    const entry = this.hits.get(key);
    if (!entry || at - entry.start >= this.windowMs) {
      this.hits.set(key, { count: 1, start: at });
      return true;
    }
    entry.count += 1;
    return entry.count <= this.limit;
  }
}

/** The same answer Supabase Auth gives for a wrong or expired code. */
export const wrongCode = () => json({ code: 401, error_code: "otp_expired", msg: "Token has expired or is invalid" }, 401);

const digest = (text: string) => createHash("sha256").update(text, "utf8").digest();
/** Equal strings, compared in constant time (through fixed-length digests). */
export const sameSecret = (a: string, b: string) => timingSafeEqual(digest(a), digest(b));

export const normaliseEmail = (email: string) => email.trim().toLowerCase();

/** The calling address as the hosting proxy reports it (Vercel sets x-forwarded-for). */
export function clientIp(request: Request): string {
  const forwarded = request.headers.get("x-forwarded-for")?.split(",")[0]?.trim();
  return forwarded || request.headers.get("x-real-ip")?.trim() || "unknown";
}

/** The review account's address and code from the environment, or null when review sign-in is off. */
export function reviewConfig(): { code: string; email: string } | null {
  if (!configured("REVIEW_EMAIL", "REVIEW_CODE", "SUPABASE_SERVICE_ROLE_KEY")) return null;
  const code = env("REVIEW_CODE")!.trim();
  const email = normaliseEmail(env("REVIEW_EMAIL")!);
  if (!/^\d{6}$/.test(code) || !email.includes("@")) return null;
  return { code, email };
}

/**
 * A session for `email` without sending anything: an admin magic link
 * (creates the account the first time), and its hashed token verified on a
 * throwaway client, so the shared service-role client never holds a user's
 * session.
 */
export async function supabaseReviewSignIn(
  email: string,
  client: Admin = admin(),
  throwaway: () => Pick<Admin, "auth"> = () =>
    createClient(supabaseUrl(), env("SUPABASE_SERVICE_ROLE_KEY")!, {
      auth: { autoRefreshToken: false, detectSessionInUrl: false, persistSession: false },
    })
): Promise<ReviewSession | null> {
  let { data, error } = await client.auth.admin.generateLink({ email, type: "magiclink" });
  if (error || !data?.properties?.hashed_token) {
    // The review account does not exist yet: make it (confirmed), then try once more.
    const created = await client.auth.admin.createUser({ email, email_confirm: true });
    if (created.error && !/already|exists|registered/i.test(created.error.message)) return null;
    ({ data, error } = await client.auth.admin.generateLink({ email, type: "magiclink" }));
  }
  const hash = data?.properties?.hashed_token;
  if (error || !hash) return null;
  const verifier = throwaway();
  const type = data.properties?.verification_type === "signup" ? "signup" : "magiclink";
  const verified = await verifier.auth.verifyOtp({ token_hash: hash, type });
  const session = verified.data.session;
  if (verified.error || !session) return null;
  return {
    access_token: session.access_token,
    expires_at: session.expires_at,
    expires_in: session.expires_in,
    refresh_token: session.refresh_token,
    token_type: session.token_type,
    user: { email: session.user.email ?? email, id: session.user.id },
  };
}

let sharedLimiter: RateLimiter | null = null;

export async function reviewCodeRoute(request: Request, deps?: ReviewDeps): Promise<Response> {
  let resolved = deps;
  if (!resolved) {
    const config = reviewConfig();
    if (!config) return notConfigured();
    sharedLimiter ??= new RateLimiter();
    resolved = { ...config, ip: clientIp, limiter: sharedLimiter, signIn: (email) => supabaseReviewSignIn(email) };
  }
  if (!resolved.limiter.take(resolved.ip(request))) {
    return json({ code: 429, error_code: "over_request_rate_limit", msg: "Too many requests" }, 429);
  }
  type Body = { code?: unknown; email?: unknown } | null;
  let body: Body = null;
  try {
    body = (await request.json()) as Body;
  } catch {
    body = null;
  }
  const email = typeof body?.email === "string" ? normaliseEmail(body.email) : "";
  const code = typeof body?.code === "string" ? body.code.trim() : "";
  // Both compared, always, so the time taken says nothing about which one was wrong.
  const emailOk = sameSecret(email, resolved.email);
  const codeOk = sameSecret(code, resolved.code);
  if (!emailOk || !codeOk) return wrongCode();
  const session = await resolved.signIn(resolved.email);
  if (!session) {
    console.error("[review-code] Auth did not make a session");
    return json({ code: 500, msg: "Sign-in failed" }, 500);
  }
  return json(session);
}
