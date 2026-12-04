// SPDX-License-Identifier: AGPL-3.0-or-later

import { sha256Sync } from "./bytes";

/**
 * Sign in with Apple and with Google, beside the emailed code: the pieces
 * with no browser in them, so they can be tested (oauth.test.ts) and ported
 * (ios/CanvasEngine/Sources/CanvasStore/OAuth.swift).
 *
 * The flow is Supabase Auth's redirect flow with PKCE (RFC 7636). The page
 * makes a random verifier, keeps it in this tab, and sends the browser to
 * the Auth server's `/authorize` with the verifier's SHA-256. The Auth
 * server sends the browser on to the provider and, when the provider is
 * done, back to this page with `?code=…`. The page exchanges the code
 * together with the verifier for a session. No script of Apple's or
 * Google's is loaded, and nothing is asked of either before the person
 * presses a provider's button.
 *
 * Which buttons exist is configuration (NEXT_PUBLIC_AUTH_PROVIDERS, a comma
 * list). The default is none: a copy with nothing configured has the
 * emailed code only.
 */

export type Provider = "apple" | "google";

/** The order on screen. Apple first: App Store guideline 4.8 wants it at least as prominent. */
export const PROVIDER_ORDER: readonly Provider[] = ["apple", "google"];

/** "apple,google" → the providers named, in the order on screen. Unknown names are ignored. */
export function parseProviders(text: string | null | undefined): Provider[] {
  const named = new Set((text ?? "").split(",").map((name) => name.trim().toLowerCase()));
  return PROVIDER_ORDER.filter((provider) => named.has(provider));
}

// ── PKCE ───────────────────────────────────────────────────────────────

const BASE64URL = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";

export function base64url(bytes: Uint8Array): string {
  let out = "";
  for (let i = 0; i < bytes.length; i += 3) {
    const a = bytes[i];
    const b = bytes[i + 1];
    const c = bytes[i + 2];
    out += BASE64URL[a >> 2] + BASE64URL[((a & 3) << 4) | ((b ?? 0) >> 4)];
    if (b !== undefined) out += BASE64URL[((b & 15) << 2) | ((c ?? 0) >> 6)];
    if (c !== undefined) out += BASE64URL[c & 63];
  }
  return out;
}

/** A new code verifier: 64 random bytes as 86 URL-safe characters (RFC 7636 allows 43–128). */
export function createVerifier(random: (bytes: Uint8Array) => void = (bytes) => void crypto.getRandomValues(bytes)): string {
  const bytes = new Uint8Array(64);
  random(bytes);
  return base64url(bytes);
}

/** The S256 code challenge of a verifier: base64url(SHA-256(verifier)). */
export function challengeOf(verifier: string): string {
  return base64url(sha256Sync(new TextEncoder().encode(verifier)));
}

/** Where the browser is sent to start: the Auth server's `/authorize`. */
export function authorizeUrl(input: { base: string; challenge: string; provider: Provider; redirectTo: string }): string {
  const query = new URLSearchParams({
    provider: input.provider,
    redirect_to: input.redirectTo,
    code_challenge: input.challenge,
    code_challenge_method: "s256",
  });
  // No `scopes`: the Auth server always asks Google for "email profile" and
  // Apple for "email name" and cannot be told to ask for less. What comes
  // back beyond the id and the address is not kept (migration
  // 20261203000000_minimal_identity_data.sql).
  return `${input.base.replace(/\/+$/, "")}/auth/v1/authorize?${query.toString()}`;
}

// ── Coming back ────────────────────────────────────────────────────────

export type Callback =
  | { kind: "none" }
  | { code: string; kind: "code" }
  | { cancelled: boolean; code: string; description: string; kind: "error" };

const CALLBACK_KEYS = ["code", "error", "error_code", "error_description"];

function callbackParams(url: URL): URLSearchParams {
  // PKCE answers in the query; some errors arrive in the fragment as well.
  const params = new URLSearchParams(url.search);
  for (const [key, value] of new URLSearchParams(url.hash.replace(/^#/, ""))) {
    if (!params.has(key)) params.set(key, value);
  }
  return params;
}

/** What the address the browser came back to says: a code, an error, or nothing of ours. */
export function parseCallback(href: string): Callback {
  let url: URL;
  try {
    url = new URL(href);
  } catch {
    return { kind: "none" };
  }
  const params = callbackParams(url);
  const error = params.get("error");
  if (error) {
    const code = params.get("error_code") ?? "";
    const description = params.get("error_description") ?? "";
    // The person pressed Cancel at the provider. Apple says so itself;
    // Google's "access_denied" comes through without a code of the Auth
    // server's own (which it adds when it is the one refusing).
    const cancelled = error === "user_cancelled_authorize" || (error === "access_denied" && (code === "" || /cancel|denied/i.test(description)));
    return { cancelled, code: code || error, description, kind: "error" };
  }
  const code = params.get("code");
  return code ? { code, kind: "code" } : { kind: "none" };
}

/** The same address without what the Auth server added to it. */
export function withoutCallback(href: string): string {
  const url = new URL(href);
  for (const key of CALLBACK_KEYS) url.searchParams.delete(key);
  const hash = new URLSearchParams(url.hash.replace(/^#/, ""));
  if (CALLBACK_KEYS.some((key) => hash.has(key))) {
    for (const key of [...CALLBACK_KEYS, "sb"]) hash.delete(key);
    url.hash = hash.toString();
  }
  return url.toString();
}

/** What a tab remembers between leaving for the provider and coming back. */
export type Pending = {
  /** "delete": confirming account deletion; the session must be the same account's. */
  intent: "sign-in" | "delete";
  provider: Provider;
  /** When the tab left, in milliseconds. */
  startedAt: number;
  /** For "delete": who was signed in. */
  userId: string | null;
  verifier: string;
};

/** An attempt older than this is forgotten: the Auth server's code would have expired long before. */
export const PENDING_MAX_AGE_MS = 15 * 60 * 1000;

export function readPending(raw: string | null, now: number): Pending | null {
  if (!raw) return null;
  try {
    const value = JSON.parse(raw) as Partial<Pending>;
    if (
      (value.intent !== "sign-in" && value.intent !== "delete") ||
      !PROVIDER_ORDER.includes(value.provider as Provider) ||
      typeof value.verifier !== "string" ||
      value.verifier.length < 43 ||
      typeof value.startedAt !== "number" ||
      now - value.startedAt > PENDING_MAX_AGE_MS ||
      now < value.startedAt - 60_000
    ) {
      return null;
    }
    return {
      intent: value.intent,
      provider: value.provider as Provider,
      startedAt: value.startedAt,
      userId: typeof value.userId === "string" ? value.userId : null,
      verifier: value.verifier,
    };
  } catch {
    return null;
  }
}

/** The `sub` of an access token (a JWT), unverified: only to compare with who was signed in. */
export function subjectOf(accessToken: string): string | null {
  try {
    const part = accessToken.split(".")[1] ?? "";
    const text = atob(part.replace(/-/g, "+").replace(/_/g, "/").padEnd(Math.ceil(part.length / 4) * 4, "="));
    const sub = (JSON.parse(text) as { sub?: unknown }).sub;
    return typeof sub === "string" && sub !== "" ? sub : null;
  } catch {
    return null;
  }
}

// ── Which ways an account signs in ─────────────────────────────────────

/** One way of signing in that an account has, as the Auth server lists it. */
export type Identity = { email: string; provider: string };

export type SignInMethod = { address: string; kind: "email" | Provider };

/** Apple's "Hide My Email" gives the app a relay address instead of the person's own. */
export const isAppleRelay = (email: string) => /@privaterelay\.appleid\.com$/i.test(email.trim());

/**
 * The account's sign-in methods, in the order shown: the emailed code, then
 * Apple, then Google.
 *
 * A code emailed to the account's address signs in to any account, so the
 * emailed code is listed unless the address is an Apple relay address that
 * nobody would type (and the account has no emailed-code identity).
 */
export function signInMethods(identities: readonly Identity[], email: string): SignInMethod[] {
  const methods: SignInMethod[] = [];
  const has = (provider: string) => identities.find((identity) => identity.provider === provider);
  if (email && (has("email") || !isAppleRelay(email))) methods.push({ address: email, kind: "email" });
  for (const provider of PROVIDER_ORDER) {
    const identity = has(provider);
    if (identity) methods.push({ address: identity.email, kind: provider });
  }
  return methods;
}
