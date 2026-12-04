// SPDX-License-Identifier: AGPL-3.0-or-later

import { afterEach, describe, expect, it, vi } from "vitest";

import type { Admin } from "../core";
import { RateLimiter, reviewCodeRoute, reviewConfig, sameSecret, supabaseReviewSignIn, type ReviewDeps, type ReviewSession } from "./review";

const EMAIL = "review@altu.se";
const CODE = "424242";
const SESSION: ReviewSession = { access_token: "access", refresh_token: "refresh", user: { email: EMAIL, id: "u-review" } };

function deps(overrides: Partial<ReviewDeps> = {}) {
  const signIn = vi.fn(async (_email: string) => SESSION as ReviewSession | null);
  const value: ReviewDeps = { code: CODE, email: EMAIL, ip: () => "203.0.113.7", limiter: new RateLimiter(), signIn, ...overrides };
  return { deps: value, signIn };
}

const post = (body: unknown, headers: Record<string, string> = {}) =>
  new Request("http://localhost/api/auth/review-code", {
    body: typeof body === "string" ? body : JSON.stringify(body),
    headers: { "content-type": "application/json", ...headers },
    method: "POST",
  });

afterEach(() => {
  vi.unstubAllEnvs();
  vi.restoreAllMocks();
});

describe("POST /api/auth/review-code", () => {
  it("answers 404 unless REVIEW_EMAIL, a six-digit REVIEW_CODE and the service-role key are set", async () => {
    vi.stubEnv("REVIEW_EMAIL", "");
    vi.stubEnv("REVIEW_CODE", "");
    vi.stubEnv("SUPABASE_SERVICE_ROLE_KEY", "");
    expect((await reviewCodeRoute(post({ code: CODE, email: EMAIL }))).status).toBe(404);
    vi.stubEnv("REVIEW_EMAIL", EMAIL);
    vi.stubEnv("REVIEW_CODE", CODE);
    expect((await reviewCodeRoute(post({ code: CODE, email: EMAIL }))).status).toBe(404);
    vi.stubEnv("SUPABASE_SERVICE_ROLE_KEY", "service");
    vi.stubEnv("REVIEW_CODE", "12345");
    expect(reviewConfig()).toBeNull();
    vi.stubEnv("REVIEW_CODE", "abcdef");
    expect(reviewConfig()).toBeNull();
    vi.stubEnv("REVIEW_CODE", "123456");
    vi.stubEnv("REVIEW_EMAIL", "  Review@Altu.SE ");
    expect(reviewConfig()).toEqual({ code: "123456", email: "review@altu.se" });
  });

  it("gives the review account a session for its address (any case, trimmed) and code", async () => {
    const { deps: d, signIn } = deps();
    const response = await reviewCodeRoute(post({ code: CODE, email: "  REVIEW@altu.se " }), d);
    expect(response.status).toBe(200);
    expect(response.headers.get("cache-control")).toBe("no-store");
    expect(await response.json()).toEqual(SESSION);
    expect(signIn).toHaveBeenCalledWith(EMAIL);
  });

  it("answers anything else exactly like a wrong code, without signing anyone in", async () => {
    const { deps: d, signIn } = deps();
    const tries = [
      { code: "000000", email: EMAIL },
      { code: CODE, email: "someone@altu.se" },
      { code: ` ${CODE}0`, email: EMAIL },
      { code: Number(CODE), email: EMAIL },
      { email: EMAIL },
      {},
      "not json",
    ];
    const bodies = new Set<string>();
    for (const body of tries) {
      const response = await reviewCodeRoute(post(body), d);
      expect(response.status).toBe(401);
      bodies.add(await response.text());
    }
    expect([...bodies]).toEqual([JSON.stringify({ code: 401, error_code: "otp_expired", msg: "Token has expired or is invalid" })]);
    expect(signIn).not.toHaveBeenCalled();
  });

  it("allows ten tries per address per 15 minutes, then 429 even for the right code", async () => {
    let now = 0;
    const limiter = new RateLimiter(10, 15 * 60 * 1000, () => now);
    const { deps: d } = deps({ ip: (request) => request.headers.get("x-forwarded-for") ?? "?", limiter });
    for (let i = 0; i < 10; i += 1) expect((await reviewCodeRoute(post({ code: "000000", email: EMAIL }, { "x-forwarded-for": "1.1.1.1" }), d)).status).toBe(401);
    expect((await reviewCodeRoute(post({ code: CODE, email: EMAIL }, { "x-forwarded-for": "1.1.1.1" }), d)).status).toBe(429);
    // Another address has its own count.
    expect((await reviewCodeRoute(post({ code: CODE, email: EMAIL }, { "x-forwarded-for": "2.2.2.2" }), d)).status).toBe(200);
    now += 15 * 60 * 1000;
    expect((await reviewCodeRoute(post({ code: CODE, email: EMAIL }, { "x-forwarded-for": "1.1.1.1" }), d)).status).toBe(200);
  });

  it("logs nothing about a try, and only a fixed line when Auth fails", async () => {
    const log = vi.spyOn(console, "log").mockImplementation(() => {});
    const error = vi.spyOn(console, "error").mockImplementation(() => {});
    const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
    const { deps: d } = deps({ signIn: async () => null });
    await reviewCodeRoute(post({ code: "999999", email: "x@y.z" }), d);
    expect(log).not.toHaveBeenCalled();
    expect(warn).not.toHaveBeenCalled();
    expect(error).not.toHaveBeenCalled();
    const failed = await reviewCodeRoute(post({ code: CODE, email: EMAIL }), d);
    expect(failed.status).toBe(500);
    const written = JSON.stringify(error.mock.calls);
    expect(written).not.toContain(EMAIL);
    expect(written).not.toContain(CODE);
  });

  it("compares secrets of any length", () => {
    expect(sameSecret("123456", "123456")).toBe(true);
    expect(sameSecret("123456", "1234567")).toBe(false);
    expect(sameSecret("", "123456")).toBe(false);
  });
});

describe("supabaseReviewSignIn", () => {
  it("makes an admin magic link and verifies its hashed token, never sending an email", async () => {
    const generateLink = vi.fn(async () => ({ data: { properties: { hashed_token: "hash", verification_type: "magiclink" } }, error: null }));
    const createUser = vi.fn(async () => ({ data: {}, error: null as { message: string } | null }));
    const client = { auth: { admin: { createUser, generateLink } } } as unknown as Admin;
    const verify = vi.fn(async () => ({
      data: { session: { access_token: "a", expires_at: 1, expires_in: 3600, refresh_token: "r", token_type: "bearer", user: { email: EMAIL, id: "u1" } } },
      error: null,
    }));
    const throwaway = () => ({ auth: { verifyOtp: verify } }) as never;
    const session = await supabaseReviewSignIn(EMAIL, client, throwaway);
    expect(generateLink).toHaveBeenCalledWith({ email: EMAIL, type: "magiclink" });
    expect(verify).toHaveBeenCalledWith({ token_hash: "hash", type: "magiclink" });
    expect(session).toEqual({ access_token: "a", expires_at: 1, expires_in: 3600, refresh_token: "r", token_type: "bearer", user: { email: EMAIL, id: "u1" } });

    expect(createUser).not.toHaveBeenCalled();

    // Auth refuses even after the account was made: no session.
    const missing = { data: { properties: undefined } as never, error: { message: "User not found" } as never };
    generateLink.mockResolvedValueOnce(missing).mockResolvedValueOnce(missing);
    expect(await supabaseReviewSignIn(EMAIL, client, throwaway)).toBeNull();
    expect(verify).toHaveBeenCalledTimes(1);
  });

  it("creates the review account (confirmed) when it does not exist yet, then signs it in", async () => {
    const generateLink = vi
      .fn()
      .mockResolvedValueOnce({ data: { properties: undefined }, error: { message: "User not found" } })
      .mockResolvedValueOnce({ data: { properties: { hashed_token: "hash2", verification_type: "magiclink" } }, error: null });
    const createUser = vi.fn(async () => ({ data: { user: { id: "u2" } }, error: null }));
    const client = { auth: { admin: { createUser, generateLink } } } as unknown as Admin;
    const verify = vi.fn(async () => ({ data: { session: { access_token: "a2", refresh_token: "r2", user: { email: EMAIL, id: "u2" } } }, error: null }));
    const session = await supabaseReviewSignIn(EMAIL, client, () => ({ auth: { verifyOtp: verify } }) as never);
    expect(createUser).toHaveBeenCalledWith({ email: EMAIL, email_confirm: true });
    expect(generateLink).toHaveBeenCalledTimes(2);
    expect(verify).toHaveBeenCalledWith({ token_hash: "hash2", type: "magiclink" });
    expect(session?.user.id).toBe("u2");
  });
});
