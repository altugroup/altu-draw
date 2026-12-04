// SPDX-License-Identifier: AGPL-3.0-or-later

import { createHash } from "node:crypto";
import { describe, expect, it } from "vitest";
import {
  authorizeUrl,
  base64url,
  challengeOf,
  createVerifier,
  isAppleRelay,
  parseCallback,
  parseProviders,
  PENDING_MAX_AGE_MS,
  readPending,
  signInMethods,
  subjectOf,
  withoutCallback,
} from "./oauth";

/**
 * Sign in with Apple / Google: configuration, PKCE, the authorize address,
 * what the address says on the way back, and the list of sign-in methods.
 * The iPad app's twin is CanvasStoreTests/OAuthTests.swift: the same cases.
 */

describe("which providers are configured", () => {
  it("none by default", () => {
    expect(parseProviders(undefined)).toEqual([]);
    expect(parseProviders(null)).toEqual([]);
    expect(parseProviders("")).toEqual([]);
    expect(parseProviders(" , ")).toEqual([]);
  });

  it("reads a comma list, whatever its order, spacing and case; Apple is always first", () => {
    expect(parseProviders("apple")).toEqual(["apple"]);
    expect(parseProviders("google")).toEqual(["google"]);
    expect(parseProviders("apple,google")).toEqual(["apple", "google"]);
    expect(parseProviders("google, apple")).toEqual(["apple", "google"]);
    expect(parseProviders(" Google ,APPLE,google")).toEqual(["apple", "google"]);
  });

  it("ignores names it does not know", () => {
    expect(parseProviders("github,google,facebook")).toEqual(["google"]);
    expect(parseProviders("applegoogle")).toEqual([]);
    // The self-host image's placeholder, should it ever be left in place.
    expect(parseProviders("altu-runtime-auth-providers")).toEqual([]);
  });
});

describe("PKCE", () => {
  it("base64url has no padding and the URL-safe alphabet", () => {
    expect(base64url(new Uint8Array([]))).toBe("");
    expect(base64url(new Uint8Array([0xfb]))).toBe("-w");
    expect(base64url(new Uint8Array([0xfb, 0xff]))).toBe("-_8");
    expect(base64url(new Uint8Array([0xfb, 0xff, 0xbe]))).toBe("-_--");
    const bytes = new Uint8Array(200).map((_, index) => (index * 37 + 11) % 256);
    expect(base64url(bytes)).toBe(Buffer.from(bytes).toString("base64url"));
  });

  it("the challenge is base64url(SHA-256(verifier)): the vector of RFC 7636, appendix B", () => {
    expect(challengeOf("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")).toBe("E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM");
  });

  it("a verifier is 86 characters of the unreserved set, different every time", () => {
    const one = createVerifier();
    const two = createVerifier();
    expect(one).toMatch(/^[A-Za-z0-9\-_]{86}$/);
    expect(two).not.toBe(one);
    expect(challengeOf(one)).toBe(createHash("sha256").update(one).digest("base64url"));
  });

  it("a verifier is made of the random bytes it is given", () => {
    expect(createVerifier((bytes) => bytes.fill(0))).toBe("A".repeat(86));
    expect(createVerifier((bytes) => bytes.fill(255))).toBe("_".repeat(85) + "w");
  });
});

describe("the authorize address", () => {
  it("names the provider, where to come back to, and the S256 challenge; no scopes", () => {
    const url = new URL(
      authorizeUrl({ base: "https://example.supabase.co/", challenge: "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM", provider: "google", redirectTo: "https://draw.example.com/app?folder=a b" })
    );
    expect(url.origin + url.pathname).toBe("https://example.supabase.co/auth/v1/authorize");
    expect(Object.fromEntries(url.searchParams)).toEqual({
      code_challenge: "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM",
      code_challenge_method: "s256",
      provider: "google",
      redirect_to: "https://draw.example.com/app?folder=a b",
    });
  });

  it("works with a base that has a path, and for Apple", () => {
    expect(authorizeUrl({ base: "http://127.0.0.1:44321", challenge: "c", provider: "apple", redirectTo: "http://localhost:3000/app" })).toBe(
      "http://127.0.0.1:44321/auth/v1/authorize?provider=apple&redirect_to=http%3A%2F%2Flocalhost%3A3000%2Fapp&code_challenge=c&code_challenge_method=s256"
    );
  });
});

describe("coming back", () => {
  it("an address with nothing of ours", () => {
    expect(parseCallback("https://draw.example.com/app")).toEqual({ kind: "none" });
    expect(parseCallback("https://draw.example.com/app?folder=1&lang=sv")).toEqual({ kind: "none" });
    expect(parseCallback("https://draw.example.com/app?code=")).toEqual({ kind: "none" });
    expect(parseCallback("not an address")).toEqual({ kind: "none" });
  });

  it("a code", () => {
    expect(parseCallback("https://draw.example.com/app?folder=1&code=abc-123")).toEqual({ code: "abc-123", kind: "code" });
    expect(parseCallback("se.altu.draw://auth-callback?code=abc-123")).toEqual({ code: "abc-123", kind: "code" });
  });

  it("a cancelled sign-in: Apple's own word, or Google's refusal passed on without a code of the server's", () => {
    expect(parseCallback("https://draw.example.com/app?error=user_cancelled_authorize")).toEqual({ cancelled: true, code: "user_cancelled_authorize", description: "", kind: "error" });
    expect(parseCallback("https://draw.example.com/app?error=access_denied")).toMatchObject({ cancelled: true, kind: "error" });
    expect(parseCallback("https://draw.example.com/app?error=access_denied&error_code=unexpected_failure&error_description=User+denied+access")).toMatchObject({ cancelled: true });
  });

  it("an error that is not a cancellation, in the query or in the fragment", () => {
    expect(parseCallback("https://draw.example.com/app?error=access_denied&error_code=signup_disabled&error_description=Signups+not+allowed+for+this+instance")).toEqual({
      cancelled: false,
      code: "signup_disabled",
      description: "Signups not allowed for this instance",
      kind: "error",
    });
    expect(parseCallback("https://draw.example.com/app#error=server_error&error_code=unexpected_failure&error_description=Unable+to+exchange+external+code")).toEqual({
      cancelled: false,
      code: "unexpected_failure",
      description: "Unable to exchange external code",
      kind: "error",
    });
    // An error wins over a code.
    expect(parseCallback("https://draw.example.com/app?code=x&error=server_error")).toMatchObject({ cancelled: false, kind: "error" });
  });

  it("the address is cleaned of what the server added, and of nothing else", () => {
    expect(withoutCallback("https://draw.example.com/app?folder=1&code=abc&lang=sv")).toBe("https://draw.example.com/app?folder=1&lang=sv");
    expect(withoutCallback("https://draw.example.com/c/9?code=abc")).toBe("https://draw.example.com/c/9");
    expect(withoutCallback("https://draw.example.com/app?error=access_denied&error_code=x&error_description=y#error=access_denied&error_description=y")).toBe("https://draw.example.com/app");
    expect(withoutCallback("https://draw.example.com/app?trash=1#top")).toBe("https://draw.example.com/app?trash=1#top");
  });
});

describe("what the tab remembers", () => {
  const verifier = "v".repeat(86);
  const now = 1_800_000_000_000;

  it("reads back what was stored", () => {
    const stored = JSON.stringify({ intent: "sign-in", provider: "google", startedAt: now - 5_000, userId: null, verifier });
    expect(readPending(stored, now)).toEqual({ intent: "sign-in", provider: "google", startedAt: now - 5_000, userId: null, verifier });
    const confirming = JSON.stringify({ intent: "delete", provider: "apple", startedAt: now, userId: "u-1", verifier });
    expect(readPending(confirming, now)).toMatchObject({ intent: "delete", provider: "apple", userId: "u-1" });
  });

  it("nothing, damaged, another provider, too old or from the future: no attempt", () => {
    expect(readPending(null, now)).toBeNull();
    expect(readPending("{", now)).toBeNull();
    expect(readPending(JSON.stringify({ intent: "sign-in", provider: "github", startedAt: now, verifier }), now)).toBeNull();
    expect(readPending(JSON.stringify({ intent: "link", provider: "google", startedAt: now, verifier }), now)).toBeNull();
    expect(readPending(JSON.stringify({ intent: "sign-in", provider: "google", startedAt: now, verifier: "short" }), now)).toBeNull();
    expect(readPending(JSON.stringify({ intent: "sign-in", provider: "google", startedAt: now - PENDING_MAX_AGE_MS - 1, verifier }), now)).toBeNull();
    expect(readPending(JSON.stringify({ intent: "sign-in", provider: "google", startedAt: now + 120_000, verifier }), now)).toBeNull();
  });

  it("reads the account an access token is for", () => {
    const token = (payload: object) => `h.${Buffer.from(JSON.stringify(payload)).toString("base64url")}.s`;
    expect(subjectOf(token({ sub: "6f1c1f0e-0000-4000-8000-000000000001" }))).toBe("6f1c1f0e-0000-4000-8000-000000000001");
    expect(subjectOf(token({ role: "anon" }))).toBeNull();
    expect(subjectOf("not a token")).toBeNull();
  });
});

describe("the account's sign-in methods", () => {
  const relay = "x7k2m9@privaterelay.appleid.com";

  it("knows an Apple relay address", () => {
    expect(isAppleRelay(relay)).toBe(true);
    expect(isAppleRelay(" X7K2M9@PrivateRelay.AppleID.com ")).toBe(true);
    expect(isAppleRelay("anna@icloud.com")).toBe(false);
    expect(isAppleRelay("privaterelay.appleid.com@example.com")).toBe(false);
  });

  it("an emailed-code account", () => {
    expect(signInMethods([{ email: "anna@example.com", provider: "email" }], "anna@example.com")).toEqual([{ address: "anna@example.com", kind: "email" }]);
  });

  it("a Google account: the emailed code works too, to the same address", () => {
    expect(signInMethods([{ email: "anna@gmail.com", provider: "google" }], "anna@gmail.com")).toEqual([
      { address: "anna@gmail.com", kind: "email" },
      { address: "anna@gmail.com", kind: "google" },
    ]);
  });

  it("an Apple account with a relay address: Apple only", () => {
    expect(signInMethods([{ email: relay, provider: "apple" }], relay)).toEqual([{ address: relay, kind: "apple" }]);
  });

  it("…which then got an address of its own: the emailed code, and Apple with the relay address", () => {
    expect(
      signInMethods(
        [
          { email: relay, provider: "apple" },
          { email: "anna@example.com", provider: "email" },
        ],
        "anna@example.com"
      )
    ).toEqual([
      { address: "anna@example.com", kind: "email" },
      { address: relay, kind: "apple" },
    ]);
  });

  it("all three, in the order shown, whatever order the server lists them in", () => {
    expect(
      signInMethods(
        [
          { email: "anna@example.com", provider: "google" },
          { email: "anna@example.com", provider: "email" },
          { email: "anna@example.com", provider: "apple" },
        ],
        "anna@example.com"
      ).map((method) => method.kind)
    ).toEqual(["email", "apple", "google"]);
  });

  it("identities not known yet (offline): the emailed code for an ordinary address, nothing for a relay address", () => {
    expect(signInMethods([], "anna@example.com")).toEqual([{ address: "anna@example.com", kind: "email" }]);
    expect(signInMethods([], relay)).toEqual([]);
    expect(signInMethods([], "")).toEqual([]);
  });
});
