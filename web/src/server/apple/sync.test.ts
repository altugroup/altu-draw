// SPDX-License-Identifier: AGPL-3.0-or-later

import { Environment } from "@apple/app-store-server-library";
import { afterEach, describe, expect, it, vi } from "vitest";

import type { Caller } from "../core";
import { processNotification } from "./notifications";
import { processSync, syncRoute, type SyncDeps } from "./sync";
import { appleDocuments, createTestChain, TEST_APP_ID, TEST_BUNDLE_ID } from "./test-chain";
import { memoryStore, type MemoryStore } from "./test-store";
import { createAppleVerifier } from "./verify";

const NOW = Date.UTC(2027, 0, 15);
const DAY = 24 * 60 * 60 * 1000;
const USER_A = "11111111-1111-4111-8111-111111111111";
const USER_B = "22222222-2222-4222-8222-222222222222";
const OTID = "2000000000000001";
const at = (ms: number) => new Date(ms).toISOString();

const chain = createTestChain();
const documents = appleDocuments(chain);
const verifier = createAppleVerifier({
  appAppleId: TEST_APP_ID,
  bundleId: TEST_BUNDLE_ID,
  environments: [Environment.PRODUCTION],
  onlineChecks: false,
  roots: [chain.root],
});

const setup = (extra: Partial<SyncDeps> = {}): { deps: SyncDeps; store: MemoryStore } => {
  const store = memoryStore([USER_A, USER_B]);
  return { deps: { now: () => NOW, store, verifier, ...extra }, store };
};

const purchase = (fields: Record<string, unknown> = {}) =>
  documents.transaction({ expiresDate: NOW + 30 * DAY, signedDate: NOW, ...fields });

describe("syncing a purchase from the iPad", () => {
  it("links a purchase without appAccountToken to the caller", async () => {
    const { deps, store } = setup();
    const result = await processSync(deps, USER_A, { signedTransaction: purchase() });
    expect(result).toEqual({
      body: { entitled: true, period_end: at(NOW + 30 * DAY), product_id: "se.altu.draw.plus.monthly", status: "active", will_renew: true },
      status: 200,
    });
    expect(store.rows.get(OTID)).toMatchObject({ environment: "production", source: "apple", status: "active", user_id: USER_A });
  });

  it("links a row a notification created without an account, keeping the newer state", async () => {
    const { deps, store } = setup();
    const failed = documents.notification(
      { notificationType: "DID_FAIL_TO_RENEW", signedDate: NOW, subtype: "GRACE_PERIOD" },
      { renewal: { gracePeriodExpiresDate: NOW + 16 * DAY }, transaction: { expiresDate: NOW - 1000 } }
    );
    await processNotification({ now: () => NOW, store, verifier }, failed);
    expect(store.rows.get(OTID)).toMatchObject({ status: "grace", user_id: null });
    // The device still holds the transaction it got before the renewal failed.
    const result = await processSync(deps, USER_A, { signedTransaction: purchase({ expiresDate: NOW - 1000, signedDate: NOW - 30 * DAY }) });
    expect(result.body).toMatchObject({ entitled: true, period_end: at(NOW + 16 * DAY), status: "grace" });
    expect(store.rows.get(OTID)).toMatchObject({ status: "grace", user_id: USER_A });
  });

  it("keeps a grace period even when the device's transaction is freshly signed", async () => {
    const { deps, store } = setup();
    store.rows.set(OTID, {
      current_period_end: at(NOW + 16 * DAY),
      environment: "production",
      external_id: OTID,
      product_id: "se.altu.draw.plus.monthly",
      source: "apple",
      status: "grace",
      user_id: USER_A,
      will_renew: true,
    });
    const result = await processSync(deps, USER_A, { signedTransaction: purchase({ expiresDate: NOW - 1000, signedDate: NOW }) });
    expect(result.body).toMatchObject({ entitled: true, status: "grace" });
  });

  it("refuses a purchase whose row belongs to another account, and changes nothing", async () => {
    const { deps, store } = setup();
    await processSync(deps, USER_A, { signedTransaction: purchase() });
    const before = JSON.stringify([...store.rows]);
    const events = store.events.size;
    const result = await processSync(deps, USER_B, { signedTransaction: purchase({ signedDate: NOW + 1000 }) });
    expect(result).toEqual({ body: { error: "belongs_to_another_account" }, status: 409 });
    expect(JSON.stringify([...store.rows])).toBe(before);
    expect(store.events.size).toBe(events);
  });

  it("refuses a purchase made for another existing account (appAccountToken)", async () => {
    const { deps, store } = setup();
    const result = await processSync(deps, USER_B, { signedTransaction: purchase({ appAccountToken: USER_A }) });
    expect(result).toEqual({ body: { error: "belongs_to_another_account" }, status: 409 });
    expect(store.rows.size).toBe(0);
  });

  it("accepts the caller's own token in any letter case, and a token of an account that no longer exists", async () => {
    const first = setup();
    expect((await processSync(first.deps, USER_A, { signedTransaction: purchase({ appAccountToken: USER_A.toUpperCase() }) })).status).toBe(200);
    const second = setup();
    const gone = "33333333-3333-4333-8333-333333333333";
    expect((await processSync(second.deps, USER_A, { signedTransaction: purchase({ appAccountToken: gone }) })).status).toBe(200);
    expect(second.store.rows.get(OTID)?.user_id).toBe(USER_A);
  });

  it("links an expired purchase but does not entitle", async () => {
    const { deps, store } = setup();
    const result = await processSync(deps, USER_A, { signedTransaction: purchase({ expiresDate: NOW - 40 * DAY }) });
    expect(result.body).toEqual({
      entitled: false,
      period_end: at(NOW - 40 * DAY),
      product_id: "se.altu.draw.plus.monthly",
      status: "expired",
      will_renew: false,
    });
    expect(store.rows.get(OTID)?.user_id).toBe(USER_A);
  });

  it("links a refunded purchase but does not entitle", async () => {
    const { deps, store } = setup();
    const result = await processSync(deps, USER_A, { signedTransaction: purchase({ revocationDate: NOW - DAY, revocationReason: 0 }) });
    expect(result.body).toMatchObject({ entitled: false, status: "revoked" });
    expect(store.rows.get(OTID)?.user_id).toBe(USER_A);
  });

  it("reads will_renew from signedRenewalInfo when the app sends it", async () => {
    const { deps } = setup();
    const result = await processSync(deps, USER_A, {
      signedRenewalInfo: documents.renewal({ autoRenewStatus: 0, signedDate: NOW }),
      signedTransaction: purchase(),
    });
    expect(result.body).toMatchObject({ entitled: true, status: "active", will_renew: false });
    const mismatched = await processSync(deps, USER_A, {
      signedRenewalInfo: documents.renewal({ originalTransactionId: "other" }),
      signedTransaction: purchase(),
    });
    expect(mismatched).toEqual({ body: { error: "invalid_transaction" }, status: 400 });
  });

  it("is safe to repeat", async () => {
    const { deps, store } = setup();
    const signedTransaction = purchase();
    const first = await processSync(deps, USER_A, { signedTransaction });
    const second = await processSync(deps, USER_A, { signedTransaction });
    expect(second).toEqual(first);
    expect(store.rows.size).toBe(1);
  });

  it("records the sync so a notification signed earlier cannot undo it", async () => {
    const { deps, store } = setup();
    await processSync(deps, USER_A, { signedTransaction: purchase({ signedDate: NOW }) });
    const old = documents.notification({ notificationType: "EXPIRED", signedDate: NOW - DAY }, { transaction: { expiresDate: NOW - 2 * DAY } });
    expect((await processNotification({ now: () => NOW, store, verifier }, old)).body).toEqual({ stale: true });
    expect(store.rows.get(OTID)?.status).toBe("active");
    const event = [...store.events.entries()].find(([id]) => id.startsWith("sync:"));
    expect(event?.[1]).toMatchObject({ processed: true, type: "SYNC" });
    expect(JSON.stringify(event?.[1].extract)).not.toContain(USER_A);
  });

  it("uses Apple's own status when the Server API is configured", async () => {
    const lookup = vi.fn(async () => ({
      signedRenewalInfo: documents.renewal({ gracePeriodExpiresDate: NOW + 10 * DAY, signedDate: NOW }),
      signedTransactionInfo: purchase({ expiresDate: NOW - DAY }),
      status: 4,
    }));
    const { deps } = setup({ lookup });
    const result = await processSync(deps, USER_A, { signedTransaction: purchase({ expiresDate: NOW - DAY, transactionId: "2000000000000009" }) });
    expect(lookup).toHaveBeenCalledWith("2000000000000009", OTID, "Production");
    expect(result.body).toMatchObject({ entitled: true, period_end: at(NOW + 10 * DAY), status: "grace" });
  });

  it("falls back to the transaction when Apple does not answer", async () => {
    const { deps } = setup({
      lookup: async () => {
        throw new Error("timeout");
      },
    });
    expect((await processSync(deps, USER_A, { signedTransaction: purchase() })).body).toMatchObject({ entitled: true, status: "active" });
  });

  it("refuses what Apple did not sign, another app's or environment's transaction, and non-subscriptions", async () => {
    const { deps, store } = setup();
    const forged = appleDocuments(createTestChain("Forger")).transaction({ expiresDate: NOW + 30 * DAY });
    expect(await processSync(deps, USER_A, { signedTransaction: forged })).toEqual({ body: { error: "invalid_transaction" }, status: 400 });
    expect((await processSync(deps, USER_A, { signedTransaction: purchase({ bundleId: "com.example.other" }) })).status).toBe(400);
    expect((await processSync(deps, USER_A, { signedTransaction: appleDocuments(chain, "Sandbox").transaction() })).status).toBe(400);
    expect(await processSync(deps, USER_A, { signedTransaction: purchase({ type: "Consumable" }) })).toEqual({ body: { error: "not_a_subscription" }, status: 400 });
    expect(await processSync(deps, USER_A, {})).toEqual({ body: { error: "invalid_request" }, status: 400 });
    expect(store.rows.size).toBe(0);
  });
});

describe("POST /api/billing/apple/sync", () => {
  afterEach(() => vi.unstubAllEnvs());

  const post = (body: unknown, token?: string) =>
    new Request("https://draw.altu.se/api/billing/apple/sync", {
      body: JSON.stringify(body),
      headers: token ? { authorization: `Bearer ${token}` } : {},
      method: "POST",
    });

  const signedIn = async (request: Request): Promise<Caller | null> =>
    request.headers.get("authorization") === "Bearer good" ? { authenticatedAt: 0, email: "", id: USER_A, token: "good" } : null;

  it("answers 404 when Apple billing is not configured", async () => {
    for (const name of ["APPLE_BUNDLE_ID", "APPLE_ENVIRONMENT", "APPLE_APP_ID", "SUPABASE_SERVICE_ROLE_KEY"]) vi.stubEnv(name, "");
    expect((await syncRoute(post({}))).status).toBe(404);
  });

  it("answers 401 without a valid session and changes nothing", async () => {
    const { deps, store } = setup();
    const anonymous = await syncRoute(post({ signedTransaction: purchase() }), { ...deps, authenticate: signedIn });
    expect(anonymous.status).toBe(401);
    expect(await anonymous.json()).toEqual({ error: "unauthorized" });
    expect((await syncRoute(post({ signedTransaction: purchase() }, "bad"), { ...deps, authenticate: signedIn })).status).toBe(401);
    expect(store.rows.size).toBe(0);
  });

  it("links the purchase to the signed-in account", async () => {
    const { deps, store } = setup();
    const response = await syncRoute(post({ signedTransaction: purchase() }, "good"), { ...deps, authenticate: signedIn });
    expect(response.status).toBe(200);
    expect(await response.json()).toMatchObject({ entitled: true, status: "active" });
    expect(store.rows.get(OTID)?.user_id).toBe(USER_A);
  });
});
