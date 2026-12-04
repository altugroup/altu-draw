// SPDX-License-Identifier: AGPL-3.0-or-later

import { afterEach, describe, expect, it, vi } from "vitest";

import type { Caller } from "../core";
import { deleteAccountRoute, processDeletion, stripeDeletion, type DeletionPorts } from "./delete";

const USER = "11111111-1111-4111-8111-111111111111";
const EMAIL = "someone@example.com";
const NOW = 1_800_000_000; // seconds
const fresh = { authenticatedAt: NOW - 60, id: USER };

type World = {
  appleActive: boolean;
  /** What Apple answers to a revocation: an outcome, "down" (throws), or null for a server without a Sign in with Apple key. */
  apple: "revoked" | "refused" | "not_configured" | "down" | null;
  warnings: string[];
  calls: string[];
  /** Consent rows of the account: the checkout they were stored with, and the subscription once linked. */
  consents: { reference: string; subscription: string | null }[];
  /** Stripe's checkout sessions: the subscription each led to (null: never completed). */
  checkouts: Record<string, string | null>;
  customer: string | null;
  /** Throw once at this call name. */
  failAt: string | null;
  files: string[];
  log: string[];
  stripeCustomers: Set<string>;
  userExists: boolean;
};

function world(overrides: Partial<World> = {}): World {
  return {
    appleActive: false,
    apple: "revoked",
    warnings: [],
    calls: [],
    checkouts: {},
    consents: [],
    customer: "cus_123",
    failAt: null,
    files: [],
    log: [],
    stripeCustomers: new Set(["cus_123"]),
    userExists: true,
    ...overrides,
  };
}

function ports(state: World, options: { stripe?: boolean } = {}): DeletionPorts {
  const record = (name: string, detail = "") => {
    state.calls.push(detail ? `${name} ${detail}` : name);
    if (state.failAt === name) {
      state.failAt = null;
      throw new Error(`${name} failed`);
    }
  };
  return {
    async appleSubscriptionActive(userId) {
      record("check", userId);
      return state.appleActive;
    },
    async deleteUser(userId) {
      record("auth", userId);
      state.userExists = false;
      state.customer = null; // the billing_customers row cascades
      // The database keeps the rows that name a subscription (without the account) and drops the others.
      state.consents = state.consents.filter((row) => row.subscription !== null);
    },
    async linkConsents(userId, sessionId, subscriptionId) {
      record("link", `${sessionId} ${subscriptionId}`);
      for (const row of state.consents) if (row.reference === sessionId) row.subscription = subscriptionId;
    },
    async unlinkedCheckouts(userId) {
      record("consents", userId);
      return [...new Set(state.consents.filter((row) => row.subscription === null && row.reference.startsWith("cs_")).map((row) => row.reference))];
    },
    async listFiles(userId, limit) {
      record("list", String(limit));
      return state.files.filter((path) => path.startsWith(`${userId}/`)).slice(0, limit);
    },
    async logDeletion(userId) {
      record("log", userId);
      if (!state.log.includes(userId)) state.log.push(userId);
    },
    async removeFiles(paths) {
      record("remove", String(paths.length));
      const before = state.files.length;
      state.files = state.files.filter((path) => !paths.includes(path));
      return before - state.files.length;
    },
    stripe:
      options.stripe === false
        ? null
        : {
            async deleteCustomer(customerId) {
              record("stripe", customerId);
              state.stripeCustomers.delete(customerId);
            },
            async subscriptionOfCheckout(sessionId) {
              record("checkout", sessionId);
              return state.checkouts[sessionId] ?? null;
            },
          },
    async stripeCustomer(userId) {
      record("customer", userId);
      return state.customer;
    },
    revokeApple:
      state.apple === null
        ? null
        : async (token) => {
            record("revoke", token.client);
            if (state.apple === "down") throw new Error("Apple answered 503");
            return state.apple as "revoked" | "refused" | "not_configured";
          },
    warn(message) {
      state.warnings.push(message);
    },
  };
}

const filesOf = (owner: string, count: number) => Array.from({ length: count }, (_, index) => `${owner}/${String(index).padStart(64, "0")}.png`);

describe("account deletion", () => {
  it("runs the steps in order: Stripe, Storage, deletion log, auth user", async () => {
    const state = world({ files: filesOf(USER, 3) });
    const result = await processDeletion(ports(state), fresh, { confirm: true }, NOW);
    expect(result).toEqual({ body: { apple_subscription_active: false, deleted: true }, status: 200 });
    expect(state.calls).toEqual([
      `check ${USER}`,
      `consents ${USER}`,
      `customer ${USER}`,
      "stripe cus_123",
      "list 1000",
      "remove 3",
      "list 1000",
      `log ${USER}`,
      `auth ${USER}`,
    ]);
    expect(state).toMatchObject({ files: [], log: [USER], userExists: false });
    expect(state.stripeCustomers.size).toBe(0);
  });

  it("links consent rows to their Stripe subscription before the account goes, so they are kept without it", async () => {
    const state = world({
      checkouts: { cs_done: "sub_1", cs_left: null },
      consents: [
        { reference: "cs_done", subscription: null }, // immediate_start: the webhook has not linked it yet
        { reference: "cs_done", subscription: null }, // withdrawal_info of the same checkout
        { reference: "cs_left", subscription: null }, // a checkout that was never completed
        { reference: "sub_0", subscription: "sub_0" }, // a withdrawal: linked when it was written
      ],
    });
    expect((await processDeletion(ports(state), fresh, { confirm: true }, NOW)).status).toBe(200);
    expect(state.calls.slice(0, 6)).toEqual([
      `check ${USER}`,
      `consents ${USER}`,
      "checkout cs_done",
      "link cs_done sub_1",
      "checkout cs_left",
      `customer ${USER}`,
    ]);
    // What the database keeps: the completed purchase's two rows and the withdrawal.
    expect(state.consents).toEqual([
      { reference: "cs_done", subscription: "sub_1" },
      { reference: "cs_done", subscription: "sub_1" },
      { reference: "sub_0", subscription: "sub_0" },
    ]);
  });

  it("a failure while linking consents stops before anything is deleted, and names the step", async () => {
    const state = world({ consents: [{ reference: "cs_done", subscription: null }], failAt: "checkout" });
    expect(await processDeletion(ports(state), fresh, { confirm: true }, NOW)).toEqual({ body: { error: "deletion_failed", step: "consents" }, status: 500 });
    expect(state).toMatchObject({ log: [], userExists: true });
    expect(state.stripeCustomers.size).toBe(1);
  });

  it("without Stripe configured, consents are not looked up", async () => {
    const state = world({ consents: [{ reference: "cs_done", subscription: null }], customer: null });
    expect((await processDeletion(ports(state, { stripe: false }), fresh, { confirm: true }, NOW)).status).toBe(200);
    expect(state.calls).not.toContain(`consents ${USER}`);
  });

  it("requires a recent re-authentication", async () => {
    for (const authenticatedAt of [0, NOW - 601, NOW - 86_400]) {
      const state = world();
      const result = await processDeletion(ports(state), { authenticatedAt, id: USER }, { confirm: true }, NOW);
      expect(result).toEqual({ body: { error: "reauth_required" }, status: 403 });
      expect(state.calls).toEqual([]);
      expect(state.userExists).toBe(true);
    }
    const state = world();
    expect((await processDeletion(ports(state), { authenticatedAt: NOW - 600, id: USER }, { confirm: true }, NOW)).status).toBe(200);
  });

  it("requires confirm: true", async () => {
    for (const body of [null, {}, { confirm: "true" }, { confirm: false }, "yes"]) {
      const state = world();
      expect(await processDeletion(ports(state), fresh, body, NOW)).toEqual({ body: { error: "confirm_required" }, status: 400 });
      expect(state.calls).toEqual([]);
    }
  });

  it("stops for the Apple warning, then goes on once it is acknowledged", async () => {
    const state = world({ appleActive: true, files: filesOf(USER, 1) });
    const warned = await processDeletion(ports(state), fresh, { confirm: true }, NOW);
    expect(warned).toEqual({ body: { error: "apple_subscription_active" }, status: 409 });
    expect(state.calls).toEqual([`check ${USER}`]);
    expect(state).toMatchObject({ log: [], userExists: true });
    expect(state.files).toHaveLength(1);

    const done = await processDeletion(ports(state), fresh, { acknowledge_apple: true, confirm: true }, NOW);
    expect(done).toEqual({ body: { apple_subscription_active: true, deleted: true }, status: 200 });
    expect(state.userExists).toBe(false);
  });

  it("skips Stripe without a key, and without a customer", async () => {
    const noKey = world();
    await processDeletion(ports(noKey, { stripe: false }), fresh, { confirm: true }, NOW);
    expect(noKey.calls.some((call) => call.startsWith("stripe") || call.startsWith("customer"))).toBe(false);
    expect(noKey.userExists).toBe(false);

    const noCustomer = world({ customer: null });
    await processDeletion(ports(noCustomer), fresh, { confirm: true }, NOW);
    expect(noCustomer.calls).toContain(`customer ${USER}`);
    expect(noCustomer.calls.some((call) => call.startsWith("stripe"))).toBe(false);
    expect(noCustomer.userExists).toBe(false);
  });

  it("empties the Storage folder page by page, and only the caller's folder", async () => {
    const other = "22222222-2222-4222-8222-222222222222";
    const state = world({ files: [...filesOf(USER, 2350), ...filesOf(other, 5)] });
    await processDeletion(ports(state), fresh, { confirm: true }, NOW);
    const lists = state.calls.filter((call) => call.startsWith("list"));
    expect(lists).toHaveLength(4); // 1000 + 1000 + 350, then the empty page
    expect(state.calls.filter((call) => call.startsWith("remove")).every((call) => Number(call.split(" ")[1]) <= 100)).toBe(true);
    expect(state.files).toEqual(filesOf(other, 5));
    // Nothing else happens before the folder is empty.
    expect(state.calls.indexOf(`log ${USER}`)).toBeGreaterThan(state.calls.lastIndexOf("list 1000"));
  });

  it("writes the deletion log before the auth user is removed", async () => {
    const state = world();
    await processDeletion(ports(state), fresh, { confirm: true }, NOW);
    expect(state.calls.indexOf(`log ${USER}`)).toBeGreaterThan(-1);
    expect(state.calls.indexOf(`log ${USER}`)).toBeLessThan(state.calls.indexOf(`auth ${USER}`));
  });

  it.each([
    ["stripe", "stripe"],
    ["remove", "storage"],
    ["list", "storage"],
    ["log", "log"],
    ["auth", "auth"],
    ["check", "check"],
  ])("says which step failed (%s), and a second call finishes the job", async (failAt, step) => {
    const state = world({ failAt, files: filesOf(USER, 150) });
    const first = await processDeletion(ports(state), fresh, { confirm: true }, NOW);
    expect(first).toEqual({ body: { error: "deletion_failed", step }, status: 500 });
    expect(state.userExists).toBe(true); // still able to sign in and call again
    if (step === "auth") expect(state.log).toEqual([USER]); // a restore would re-apply it

    const second = await processDeletion(ports(state), fresh, { confirm: true }, NOW);
    expect(second.status).toBe(200);
    expect(state).toMatchObject({ files: [], log: [USER], userExists: false });
    expect(state.stripeCustomers.size).toBe(0);
  });

  it("fails rather than loop when Storage lists files it does not remove", async () => {
    const state = world({ files: filesOf(USER, 2) });
    const stuck = { ...ports(state), removeFiles: async () => 0 };
    expect(await processDeletion(stuck, fresh, { confirm: true }, NOW)).toEqual({ body: { error: "deletion_failed", step: "storage" }, status: 500 });
    expect(state.userExists).toBe(true);
  });
});

describe("account deletion with Sign in with Apple", () => {
  const web = { apple: { client: "web", refresh_token: "r.apple" }, confirm: true };
  const native = { apple: { client: "native", code: "c.apple" }, confirm: true };

  it("revokes the grant at Apple before anything is deleted", async () => {
    const state = world();
    const result = await processDeletion(ports(state), fresh, native, NOW);
    expect(result).toEqual({ body: { apple_revoked: true, apple_subscription_active: false, deleted: true }, status: 200 });
    const names = state.calls.map((call) => call.split(" ")[0]);
    expect(names.indexOf("revoke")).toBeGreaterThan(names.indexOf("check"));
    expect(names.indexOf("revoke")).toBeLessThan(names.indexOf("stripe"));
    expect(state.calls).toContain("revoke native");
    expect(state.warnings).toEqual([]);
  });

  it("Apple out of reach: stops at step apple with nothing deleted, so the client can confirm again", async () => {
    const state = world({ apple: "down", files: filesOf(USER, 1) });
    expect(await processDeletion(ports(state), fresh, web, NOW)).toEqual({ body: { error: "deletion_failed", step: "apple" }, status: 500 });
    expect(state.userExists).toBe(true);
    expect(state.files).toHaveLength(1);
    expect(state.stripeCustomers.has("cus_123")).toBe(true);
  });

  it("Apple refusing the token does not hold the deletion back; a warning is logged", async () => {
    const state = world({ apple: "refused" });
    const result = await processDeletion(ports(state), fresh, web, NOW);
    expect(result.body).toMatchObject({ apple_revoked: false, deleted: true });
    expect(state.userExists).toBe(false);
    expect(state.warnings).toHaveLength(1);
    expect(state.warnings[0]).not.toContain("r.apple");
  });

  it("no Sign in with Apple key on this server (self-hosted): skipped with a warning, the account is deleted", async () => {
    for (const apple of [null, "not_configured"] as const) {
      const state = world({ apple });
      const result = await processDeletion(ports(state), fresh, native, NOW);
      expect(result.body).toMatchObject({ apple_revoked: false, deleted: true });
      expect(state.warnings).toHaveLength(1);
      expect(state.warnings[0]).not.toContain("c.apple");
    }
  });

  it("without an Apple token nothing is asked of Apple, and the answer is as before", async () => {
    const state = world();
    expect(await processDeletion(ports(state), fresh, { confirm: true }, NOW)).toEqual({ body: { apple_subscription_active: false, deleted: true }, status: 200 });
    expect(state.calls.some((call) => call.startsWith("revoke"))).toBe(false);
  });

  it("Apple still unreachable and the person asks to delete anyway: deleted without asking Apple, and the skip is logged", async () => {
    for (const body of [{ ...web, skip_apple_revoke: true }, { confirm: true, skip_apple_revoke: true }]) {
      const state = world({ apple: "down" });
      const result = await processDeletion(ports(state), fresh, body, NOW);
      expect(result).toEqual({ body: { apple_revoked: false, apple_subscription_active: false, deleted: true }, status: 200 });
      expect(state.userExists).toBe(false);
      expect(state.calls.some((call) => call.startsWith("revoke"))).toBe(false);
      expect(state.warnings).toHaveLength(1);
      expect(state.warnings[0]).toMatch(/chose to delete without revoking/);
    }
  });

  it("skipping the revoke still needs a recent re-authentication and the confirmation", async () => {
    const state = world();
    expect((await processDeletion(ports(state), { authenticatedAt: NOW - 3600, id: USER }, { confirm: true, skip_apple_revoke: true }, NOW)).status).toBe(403);
    expect((await processDeletion(ports(state), fresh, { skip_apple_revoke: true }, NOW)).status).toBe(400);
    expect(state.userExists).toBe(true);
  });

  it("a malformed Apple token is refused before anything happens", async () => {
    const state = world();
    expect(await processDeletion(ports(state), fresh, { apple: { client: "web" }, confirm: true }, NOW)).toEqual({ body: { error: "bad_apple_token" }, status: 400 });
    expect(state.calls).toEqual([]);
  });

  it("still requires a recent re-authentication", async () => {
    const state = world();
    expect((await processDeletion(ports(state), { authenticatedAt: NOW - 3600, id: USER }, native, NOW)).status).toBe(403);
    expect(state.calls).toEqual([]);
  });
});

describe("Stripe customer deletion", () => {
  it("sends DELETE /v1/customers/{id} with the secret key; 404 counts as done", async () => {
    const requests: { init?: RequestInit; url: string }[] = [];
    let status = 200;
    const fetcher = (async (url: string | URL | Request, init?: RequestInit) => {
      requests.push({ init, url: String(url) });
      return new Response("{}", { status });
    }) as typeof fetch;
    const stripe = stripeDeletion("sk_test_x", fetcher);
    await stripe.deleteCustomer("cus_1/2");
    expect(requests[0].url).toBe("https://api.stripe.com/v1/customers/cus_1%2F2");
    expect(requests[0].init?.method).toBe("DELETE");
    expect((requests[0].init?.headers as Record<string, string>).authorization).toBe("Bearer sk_test_x");
    status = 404;
    await expect(stripe.deleteCustomer("cus_gone")).resolves.toBeUndefined();
    status = 500;
    await expect(stripe.deleteCustomer("cus_1")).rejects.toThrow("Stripe answered 500");
  });

  it("reads the subscription a checkout session led to", async () => {
    let answer: { body: string; status: number } = { body: JSON.stringify({ id: "cs_1", subscription: "sub_1" }), status: 200 };
    const urls: string[] = [];
    const fetcher = (async (url: string | URL | Request) => {
      urls.push(String(url));
      return new Response(answer.body, { status: answer.status });
    }) as typeof fetch;
    const stripe = stripeDeletion("sk_test_x", fetcher);
    expect(await stripe.subscriptionOfCheckout("cs_1")).toBe("sub_1");
    expect(urls[0]).toBe("https://api.stripe.com/v1/checkout/sessions/cs_1");
    answer = { body: JSON.stringify({ id: "cs_1", subscription: { id: "sub_2" } }), status: 200 };
    expect(await stripe.subscriptionOfCheckout("cs_1")).toBe("sub_2");
    answer = { body: JSON.stringify({ id: "cs_1", subscription: null }), status: 200 };
    expect(await stripe.subscriptionOfCheckout("cs_1")).toBeNull();
    answer = { body: "{}", status: 404 };
    expect(await stripe.subscriptionOfCheckout("cs_gone")).toBeNull();
    answer = { body: "{}", status: 500 };
    await expect(stripe.subscriptionOfCheckout("cs_1")).rejects.toThrow("Stripe answered 500");
  });
});

describe("POST /api/account/delete", () => {
  afterEach(() => vi.unstubAllEnvs());

  const post = (body: unknown, token?: string) =>
    new Request("https://draw.altu.se/api/account/delete", {
      body: JSON.stringify(body),
      headers: token ? { authorization: `Bearer ${token}` } : {},
      method: "POST",
    });

  const signedIn = (authenticatedAt: number) => async (request: Request): Promise<Caller | null> =>
    request.headers.get("authorization") === "Bearer good" ? { authenticatedAt, email: EMAIL, id: USER, token: "good" } : null;

  it("answers 404 without the service key", async () => {
    vi.stubEnv("SUPABASE_SERVICE_ROLE_KEY", "");
    expect((await deleteAccountRoute(post({ confirm: true }, "good"))).status).toBe(404);
  });

  it("answers 401 when signed out", async () => {
    const state = world();
    const response = await deleteAccountRoute(post({ confirm: true }), { authenticate: signedIn(NOW), now: () => NOW, ports: ports(state) });
    expect(response.status).toBe(401);
    expect(state.calls).toEqual([]);
  });

  it("answers 403 for a session that is not freshly re-authenticated", async () => {
    const state = world();
    const response = await deleteAccountRoute(post({ confirm: true }, "good"), {
      authenticate: signedIn(NOW - 3600),
      now: () => NOW,
      ports: ports(state),
    });
    expect(response.status).toBe(403);
    expect(await response.json()).toEqual({ error: "reauth_required" });
    expect(state.userExists).toBe(true);
  });

  it("deletes the account, and the email address reaches nothing that is written", async () => {
    const state = world({ files: filesOf(USER, 2) });
    const response = await deleteAccountRoute(post({ confirm: true }, "good"), { authenticate: signedIn(NOW - 5), now: () => NOW, ports: ports(state) });
    expect(response.status).toBe(200);
    const answer = await response.json();
    expect(answer).toEqual({ apple_subscription_active: false, deleted: true });
    const written = JSON.stringify([state.calls, state.log, answer]);
    expect(written).not.toContain(EMAIL);
    expect(written).not.toContain("@");
    expect(state.log).toEqual([USER]);
  });

  it("answers 400 for a missing or unreadable body", async () => {
    const state = world();
    const request = new Request("https://draw.altu.se/api/account/delete", { body: "not json", headers: { authorization: "Bearer good" }, method: "POST" });
    const response = await deleteAccountRoute(request, { authenticate: signedIn(NOW), now: () => NOW, ports: ports(state) });
    expect(response.status).toBe(400);
    expect(state.userExists).toBe(true);
  });
});
