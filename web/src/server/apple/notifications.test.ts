// SPDX-License-Identifier: AGPL-3.0-or-later

import { Environment } from "@apple/app-store-server-library";
import { afterEach, describe, expect, it, vi } from "vitest";

import { notificationsRoute, processNotification, type NotificationDeps } from "./notifications";
import { appleDocuments, createTestChain, TEST_APP_ID, TEST_BUNDLE_ID } from "./test-chain";
import { memoryStore, type MemoryStore } from "./test-store";
import { createAppleVerifier } from "./verify";

const NOW = Date.UTC(2027, 0, 15);
const DAY = 24 * 60 * 60 * 1000;
const USER_A = "11111111-1111-4111-8111-111111111111";
const USER_B = "22222222-2222-4222-8222-222222222222";
const OTID = "2000000000000001";

const chain = createTestChain();
const documents = appleDocuments(chain);
const verifier = createAppleVerifier({
  appAppleId: TEST_APP_ID,
  bundleId: TEST_BUNDLE_ID,
  environments: [Environment.PRODUCTION],
  onlineChecks: false,
  roots: [chain.root],
});

const setup = (users: string[] = [USER_A, USER_B]): { deps: NotificationDeps; store: MemoryStore } => {
  const store = memoryStore(users);
  return { deps: { now: () => NOW, store, verifier }, store };
};

const subscribed = (fields: { signedDate?: number; token?: string; uuid?: string } = {}) =>
  documents.notification(
    { notificationType: "SUBSCRIBED", notificationUUID: fields.uuid, signedDate: fields.signedDate ?? NOW, subtype: "INITIAL_BUY" },
    { transaction: { expiresDate: NOW + 30 * DAY, ...(fields.token ? { appAccountToken: fields.token } : {}) } }
  );

describe("App Store notifications", () => {
  it("applies a verified SUBSCRIBED to the row of the account named in appAccountToken", async () => {
    const { deps, store } = setup();
    const result = await processNotification(deps, subscribed({ token: USER_A.toUpperCase() }));
    expect(result).toEqual({ body: { applied: true }, status: 200 });
    expect(store.rows.get(OTID)).toEqual({
      current_period_end: new Date(NOW + 30 * DAY).toISOString(),
      environment: "production",
      external_id: OTID,
      product_id: "se.altu.draw.plus.monthly",
      source: "apple",
      status: "active",
      user_id: USER_A,
      will_renew: true,
    });
  });

  it("stores identifiers, status and dates only in the event extract", async () => {
    const { deps, store } = setup();
    await processNotification(deps, subscribed({ token: USER_A, uuid: "n-1" }));
    const event = store.events.get("n-1");
    expect(event?.processed).toBe(true);
    expect(event?.type).toBe("SUBSCRIBED");
    expect(Object.keys(event?.extract ?? {}).sort()).toEqual(
      ["applied", "environment", "linked", "original_transaction_id", "period_end", "product_id", "result", "signed_date", "status", "subtype", "transaction_id"].sort()
    );
    const text = JSON.stringify(event?.extract);
    expect(text).not.toContain("eyJ"); // no JWS, so no raw payload
    expect(text).not.toContain("@");
    expect(text).not.toContain(USER_A);
  });

  it("is idempotent: the same notificationUUID is handled once", async () => {
    const { deps, store } = setup();
    const payload = subscribed({ uuid: "n-1" });
    expect((await processNotification(deps, payload)).body).toEqual({ applied: true });
    expect(await processNotification(deps, payload)).toEqual({ body: { duplicate: true }, status: 200 });
    expect(store.upserts).toBe(1);
  });

  it("answers 500 when handling fails, and handles the redelivery in full", async () => {
    const { deps, store } = setup();
    const payload = subscribed({ uuid: "n-1" });
    store.failNextUpsert = true;
    expect(await processNotification(deps, payload)).toEqual({ body: { error: "processing_failed" }, status: 500 });
    expect(store.rows.size).toBe(0);
    expect(store.events.get("n-1")?.processed).toBe(false);
    expect((await processNotification(deps, payload)).body).toEqual({ applied: true });
    expect(store.rows.get(OTID)?.status).toBe("active");
  });

  it("does not let an older notification overwrite a newer state", async () => {
    const { deps, store } = setup();
    // Signed later, delivered first: the subscription expired.
    const expired = documents.notification(
      { notificationType: "EXPIRED", signedDate: NOW, subtype: "VOLUNTARY" },
      { transaction: { expiresDate: NOW - 1000 } }
    );
    expect((await processNotification(deps, expired)).body).toEqual({ applied: true });
    // Signed a day earlier, delivered late (a retry): the renewal before it.
    const renewed = documents.notification(
      { notificationType: "DID_RENEW", notificationUUID: "late", signedDate: NOW - DAY },
      { transaction: { expiresDate: NOW + 30 * DAY } }
    );
    expect(await processNotification(deps, renewed)).toEqual({ body: { stale: true }, status: 200 });
    expect(store.rows.get(OTID)?.status).toBe("expired");
    expect(store.events.get("late")).toMatchObject({ extract: { applied: false, result: "stale" }, processed: true });
    // In order again: a resubscribe signed after both is applied.
    const again = documents.notification(
      { notificationType: "SUBSCRIBED", signedDate: NOW + 1000, subtype: "RESUBSCRIBE" },
      { transaction: { expiresDate: NOW + 30 * DAY } }
    );
    expect((await processNotification(deps, again)).body).toEqual({ applied: true });
    expect(store.rows.get(OTID)?.status).toBe("active");
  });

  it("links nobody when the token is missing, is not a UUID, or names no account", async () => {
    for (const token of [undefined, "not-a-uuid", "33333333-3333-4333-8333-333333333333"]) {
      const { deps, store } = setup();
      await processNotification(deps, subscribed({ token }));
      expect(store.rows.get(OTID)?.user_id).toBeNull();
    }
  });

  it("keeps the account already on the row when a later notification carries no token", async () => {
    const { deps, store } = setup();
    await processNotification(deps, subscribed({ token: USER_A }));
    const renewed = documents.notification({ notificationType: "DID_RENEW", signedDate: NOW + 1000 }, { transaction: { expiresDate: NOW + 60 * DAY } });
    await processNotification(deps, renewed);
    expect(store.rows.get(OTID)).toMatchObject({ current_period_end: new Date(NOW + 60 * DAY).toISOString(), user_id: USER_A });
  });

  it("never moves a row to another account", async () => {
    const { deps, store } = setup();
    await processNotification(deps, subscribed({ token: USER_A }));
    const other = documents.notification(
      { notificationType: "DID_RENEW", signedDate: NOW + 1000 },
      { transaction: { appAccountToken: USER_B, expiresDate: NOW + 60 * DAY } }
    );
    expect((await processNotification(deps, other)).body).toEqual({ applied: true });
    expect(store.rows.get(OTID)?.user_id).toBe(USER_A);
  });

  it("links an unlinked row once a notification names an account", async () => {
    const { deps, store } = setup();
    await processNotification(deps, subscribed());
    expect(store.rows.get(OTID)?.user_id).toBeNull();
    const renewed = documents.notification(
      { notificationType: "DID_RENEW", signedDate: NOW + 1000 },
      { transaction: { appAccountToken: USER_B, expiresDate: NOW + 60 * DAY } }
    );
    await processNotification(deps, renewed);
    expect(store.rows.get(OTID)?.user_id).toBe(USER_B);
  });

  it("honours the grace period Apple grants, then ends it", async () => {
    const { deps, store } = setup();
    await processNotification(deps, subscribed({ signedDate: NOW - 30 * DAY, token: USER_A }));
    const failed = documents.notification(
      { notificationType: "DID_FAIL_TO_RENEW", signedDate: NOW, subtype: "GRACE_PERIOD" },
      { renewal: { gracePeriodExpiresDate: NOW + 16 * DAY, isInBillingRetryPeriod: true }, transaction: { expiresDate: NOW } }
    );
    await processNotification(deps, failed);
    expect(store.rows.get(OTID)).toMatchObject({ current_period_end: new Date(NOW + 16 * DAY).toISOString(), status: "grace", user_id: USER_A });
    const over = documents.notification({ notificationType: "GRACE_PERIOD_EXPIRED", signedDate: NOW + 16 * DAY }, { transaction: { expiresDate: NOW } });
    await processNotification(deps, over);
    expect(store.rows.get(OTID)?.status).toBe("billing_retry");
  });

  it("acknowledges TEST without touching any row", async () => {
    const { deps, store } = setup();
    const test = documents.notification({ notificationType: "TEST", notificationUUID: "t-1" }, { renewal: null, transaction: null });
    expect(await processNotification(deps, test)).toEqual({ body: { acknowledged: true }, status: 200 });
    expect(store.rows.size).toBe(0);
    expect(store.events.get("t-1")?.processed).toBe(true);
  });

  it("acknowledges and ignores a notification for another app or environment", async () => {
    const { deps, store } = setup();
    const otherApp = documents.notification({ notificationType: "SUBSCRIBED" }, { bundleId: "com.example.other" });
    expect(await processNotification(deps, otherApp)).toEqual({ body: { ignored: "not_for_this_deployment" }, status: 200 });
    const sandbox = appleDocuments(chain, "Sandbox").notification({ notificationType: "SUBSCRIBED" });
    expect(await processNotification(deps, sandbox)).toEqual({ body: { ignored: "not_for_this_deployment" }, status: 200 });
    expect(store.rows.size).toBe(0);
    expect(store.events.size).toBe(0);
  });

  it("answers 400 to anything not signed by the trusted root, and stores nothing", async () => {
    const { deps, store } = setup();
    const forged = appleDocuments(createTestChain("Forger")).notification({ notificationType: "SUBSCRIBED" });
    expect(await processNotification(deps, forged)).toEqual({ body: { error: "invalid_signature" }, status: 400 });
    expect(await processNotification(deps, "garbage")).toEqual({ body: { error: "invalid_signature" }, status: 400 });
    expect(await processNotification(deps, undefined)).toEqual({ body: { error: "invalid_request" }, status: 400 });
    expect(store.rows.size).toBe(0);
    expect(store.events.size).toBe(0);
  });
});

describe("POST /api/billing/apple/notifications", () => {
  afterEach(() => vi.unstubAllEnvs());

  const post = (body: string) => new Request("https://draw.altu.se/api/billing/apple/notifications", { body, method: "POST" });

  it("answers 404 when Apple billing is not configured", async () => {
    for (const name of ["APPLE_BUNDLE_ID", "APPLE_ENVIRONMENT", "APPLE_APP_ID", "SUPABASE_SERVICE_ROLE_KEY"]) vi.stubEnv(name, "");
    expect((await notificationsRoute(post("{}"))).status).toBe(404);
    // The Apple keys alone are not enough: the service key is needed too.
    vi.stubEnv("APPLE_BUNDLE_ID", TEST_BUNDLE_ID);
    vi.stubEnv("APPLE_ENVIRONMENT", "Sandbox");
    expect((await notificationsRoute(post("{}"))).status).toBe(404);
  });

  it("reads { signedPayload } and answers with JSON", async () => {
    const { deps, store } = setup();
    const response = await notificationsRoute(post(JSON.stringify({ signedPayload: subscribed({ token: USER_A }) })), deps);
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({ applied: true });
    expect(store.rows.get(OTID)?.user_id).toBe(USER_A);
    expect((await notificationsRoute(post("not json"), deps)).status).toBe(400);
    expect((await notificationsRoute(post("{}"), deps)).status).toBe(400);
  });
});
