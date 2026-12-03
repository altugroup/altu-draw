// SPDX-License-Identifier: AGPL-3.0-or-later

import { describe, expect, it } from "vitest";

import type { SubscriptionRow } from "../core";
import { fromNotification, fromServerStatus, fromTransaction, grantsAccess, type NotificationInput } from "./entitlement";

const NOW = Date.UTC(2027, 0, 15);
const DAY = 24 * 60 * 60 * 1000;
const at = (ms: number) => new Date(ms).toISOString();

const transaction = (fields: Record<string, unknown> = {}) => ({
  environment: "Production",
  expiresDate: NOW + 20 * DAY,
  originalTransactionId: "1000",
  productId: "se.altu.draw.plus.monthly",
  transactionId: "1001",
  type: "Auto-Renewable Subscription",
  ...fields,
});

const row = (fields: Partial<SubscriptionRow> = {}): SubscriptionRow => ({
  current_period_end: at(NOW + 20 * DAY),
  environment: "production",
  external_id: "1000",
  product_id: "se.altu.draw.plus.monthly",
  source: "apple",
  status: "active",
  user_id: null,
  will_renew: true,
  ...fields,
});

const run = (input: Partial<NotificationInput> & { type: string }) =>
  fromNotification({ existing: null, now: NOW, renewal: { autoRenewStatus: 1 }, transaction: transaction(), ...input });

const applied = (input: Partial<NotificationInput> & { type: string }) => {
  const outcome = run(input);
  if (outcome.kind !== "apply") throw new Error(`expected a state, got ignore: ${outcome.reason}`);
  return outcome.state;
};

describe("what a notification does to the subscription row", () => {
  it.each([
    ["SUBSCRIBED", "INITIAL_BUY"],
    ["SUBSCRIBED", "RESUBSCRIBE"],
    ["DID_RENEW", undefined],
    ["DID_RENEW", "BILLING_RECOVERY"],
  ])("%s %s → active until expiresDate", (type, subtype) => {
    expect(applied({ existing: row({ status: "billing_retry", current_period_end: at(NOW - DAY) }), subtype, type })).toEqual({
      current_period_end: at(NOW + 20 * DAY),
      environment: "production",
      product_id: "se.altu.draw.plus.monthly",
      status: "active",
      will_renew: true,
    });
  });

  it("SUBSCRIBED creates the row, lower-cases the environment and reads will_renew from autoRenewStatus", () => {
    const state = applied({
      renewal: { autoRenewStatus: 0 },
      transaction: transaction({ environment: "Sandbox", productId: "se.altu.draw.plus.yearly" }),
      type: "SUBSCRIBED",
    });
    expect(state).toMatchObject({ environment: "sandbox", product_id: "se.altu.draw.plus.yearly", status: "active", will_renew: false });
  });

  it("DID_CHANGE_RENEWAL_STATUS changes will_renew only", () => {
    const existing = row({ status: "grace", current_period_end: at(NOW + 3 * DAY) });
    expect(applied({ existing, renewal: { autoRenewStatus: 0 }, subtype: "AUTO_RENEW_DISABLED", type: "DID_CHANGE_RENEWAL_STATUS" })).toEqual({
      current_period_end: at(NOW + 3 * DAY),
      environment: "production",
      product_id: "se.altu.draw.plus.monthly",
      status: "grace",
      will_renew: false,
    });
    expect(applied({ existing: row({ will_renew: false }), renewal: { autoRenewStatus: 1 }, subtype: "AUTO_RENEW_ENABLED", type: "DID_CHANGE_RENEWAL_STATUS" })).toMatchObject({
      status: "active",
      will_renew: true,
    });
    // Without renewal info the subtype says it.
    expect(applied({ existing: row(), renewal: undefined, subtype: "AUTO_RENEW_DISABLED", type: "DID_CHANGE_RENEWAL_STATUS" }).will_renew).toBe(false);
  });

  it("DID_CHANGE_RENEWAL_STATUS for a purchase not seen before derives the row from the transaction", () => {
    expect(applied({ renewal: { autoRenewStatus: 0 }, type: "DID_CHANGE_RENEWAL_STATUS" })).toMatchObject({ status: "active", will_renew: false });
    expect(applied({ transaction: transaction({ expiresDate: NOW - DAY }), type: "DID_CHANGE_RENEWAL_STATUS" })).toMatchObject({ status: "expired", will_renew: false });
  });

  it("DID_FAIL_TO_RENEW with GRACE_PERIOD → grace until gracePeriodExpiresDate", () => {
    const state = applied({
      existing: row({ current_period_end: at(NOW - DAY) }),
      renewal: { autoRenewStatus: 1, gracePeriodExpiresDate: NOW + 15 * DAY, isInBillingRetryPeriod: true },
      subtype: "GRACE_PERIOD",
      transaction: transaction({ expiresDate: NOW - DAY }),
      type: "DID_FAIL_TO_RENEW",
    });
    expect(state).toMatchObject({ current_period_end: at(NOW + 15 * DAY), status: "grace", will_renew: true });
    expect(grantsAccess(state, NOW)).toBe(true);
    expect(grantsAccess(state, NOW + 17 * DAY)).toBe(false);
  });

  it("DID_FAIL_TO_RENEW without a subtype → billing_retry", () => {
    const state = applied({ existing: row(), transaction: transaction({ expiresDate: NOW - DAY }), type: "DID_FAIL_TO_RENEW" });
    expect(state).toMatchObject({ current_period_end: at(NOW - DAY), status: "billing_retry" });
    expect(grantsAccess(state, NOW)).toBe(false);
  });

  it("DID_FAIL_TO_RENEW GRACE_PERIOD without a grace date falls back to billing_retry", () => {
    expect(applied({ subtype: "GRACE_PERIOD", transaction: transaction({ expiresDate: NOW - DAY }), type: "DID_FAIL_TO_RENEW" }).status).toBe("billing_retry");
  });

  it("GRACE_PERIOD_EXPIRED → billing_retry", () => {
    const existing = row({ status: "grace", current_period_end: at(NOW - 1) });
    expect(applied({ existing, transaction: transaction({ expiresDate: NOW - 16 * DAY }), type: "GRACE_PERIOD_EXPIRED" })).toMatchObject({
      current_period_end: at(NOW - 16 * DAY),
      status: "billing_retry",
    });
  });

  it.each(["VOLUNTARY", "BILLING_RETRY", "PRICE_INCREASE", "PRODUCT_NOT_FOR_SALE", undefined])("EXPIRED %s → expired", (subtype) => {
    expect(applied({ existing: row(), subtype, transaction: transaction({ expiresDate: NOW - 1000 }), type: "EXPIRED" })).toMatchObject({
      status: "expired",
      will_renew: false,
    });
  });

  it.each(["REFUND", "REVOKE"])("%s → revoked", (type) => {
    const state = applied({ existing: row(), transaction: transaction({ revocationDate: NOW - 1000, revocationReason: 0 }), type });
    expect(state).toMatchObject({ status: "revoked", will_renew: false });
    expect(grantsAccess(state, NOW)).toBe(false);
  });

  it("REFUND of an earlier period leaves the running one alone", () => {
    const outcome = run({ existing: row(), transaction: transaction({ expiresDate: NOW - 10 * DAY, revocationDate: NOW }), type: "REFUND" });
    expect(outcome).toEqual({ kind: "ignore", reason: "refund_of_earlier_period" });
  });

  it("REFUND_REVERSED → active again when not past expiry, expired when past", () => {
    const revoked = row({ status: "revoked", will_renew: false });
    expect(applied({ existing: revoked, type: "REFUND_REVERSED" })).toMatchObject({ current_period_end: at(NOW + 20 * DAY), status: "active" });
    expect(applied({ existing: revoked, transaction: transaction({ expiresDate: NOW - DAY }), type: "REFUND_REVERSED" })).toMatchObject({
      status: "expired",
      will_renew: false,
    });
    // A row that is not revoked is not touched by it.
    expect(applied({ existing: row({ status: "expired", current_period_end: at(NOW - DAY) }), type: "REFUND_REVERSED" }).status).toBe("expired");
  });

  it.each([
    ["DID_CHANGE_RENEWAL_PREF", "DOWNGRADE"],
    ["OFFER_REDEEMED", undefined],
    ["PRICE_INCREASE", "PENDING"],
    ["PRICE_INCREASE", "ACCEPTED"],
    ["RENEWAL_EXTENDED", undefined],
    ["RENEWAL_EXTENSION", "SUMMARY"],
    ["CONSUMPTION_REQUEST", undefined],
    ["REFUND_DECLINED", undefined],
    ["SOME_FUTURE_TYPE", undefined],
  ])("%s %s is acknowledged and keeps the status", (type, subtype) => {
    for (const status of ["active", "grace", "billing_retry", "expired", "revoked"] as const) {
      const existing = row({ status });
      expect(applied({ existing, subtype, type })).toMatchObject({ current_period_end: existing.current_period_end, status });
    }
  });

  it("an upgrade (DID_CHANGE_RENEWAL_PREF UPGRADE) carries a newer transaction: product and period follow", () => {
    const state = applied({
      existing: row(),
      subtype: "UPGRADE",
      transaction: transaction({ expiresDate: NOW + 365 * DAY, productId: "se.altu.draw.plus.yearly", transactionId: "1002" }),
      type: "DID_CHANGE_RENEWAL_PREF",
    });
    expect(state).toMatchObject({ current_period_end: at(NOW + 365 * DAY), product_id: "se.altu.draw.plus.yearly", status: "active" });
  });

  it("RENEWAL_EXTENDED moves the period end forward", () => {
    expect(applied({ existing: row(), transaction: transaction({ expiresDate: NOW + 50 * DAY }), type: "RENEWAL_EXTENDED" })).toMatchObject({
      current_period_end: at(NOW + 50 * DAY),
      status: "active",
    });
  });

  it("an acknowledged type with an older transaction never shortens or revives a row", () => {
    const expired = row({ status: "expired", current_period_end: at(NOW - DAY) });
    expect(applied({ existing: expired, transaction: transaction({ expiresDate: NOW - DAY }), type: "PRICE_INCREASE" }).status).toBe("expired");
    expect(applied({ existing: row(), transaction: transaction({ expiresDate: NOW + 5 * DAY }), type: "PRICE_INCREASE" }).current_period_end).toBe(at(NOW + 20 * DAY));
  });

  it("TEST and other notifications without a transaction change nothing", () => {
    expect(run({ renewal: undefined, transaction: undefined, type: "TEST" })).toEqual({ kind: "ignore", reason: "no_transaction" });
  });

  it("ONE_TIME_CHARGE (not a subscription) changes nothing", () => {
    expect(run({ transaction: transaction({ type: "Non-Consumable" }), type: "ONE_TIME_CHARGE" })).toEqual({ kind: "ignore", reason: "not_a_subscription" });
  });
});

describe("state from a transaction alone and from the Server API", () => {
  it("is active until expiresDate, expired after, revoked when Apple took it back", () => {
    expect(fromTransaction(transaction(), undefined, NOW)).toMatchObject({ status: "active", will_renew: true });
    expect(fromTransaction(transaction(), { autoRenewStatus: 0 }, NOW)).toMatchObject({ status: "active", will_renew: false });
    expect(fromTransaction(transaction({ expiresDate: NOW - 1 }), undefined, NOW)).toMatchObject({ status: "expired", will_renew: false });
    expect(fromTransaction(transaction({ revocationDate: NOW - 1 }), undefined, NOW)).toMatchObject({ status: "revoked", will_renew: false });
  });

  it("maps Apple's five statuses", () => {
    const renewal = { autoRenewStatus: 1, gracePeriodExpiresDate: NOW + 10 * DAY };
    const past = transaction({ expiresDate: NOW - DAY });
    expect(fromServerStatus(1, transaction(), renewal, NOW).status).toBe("active");
    expect(fromServerStatus(2, past, renewal, NOW).status).toBe("expired");
    expect(fromServerStatus(3, past, renewal, NOW).status).toBe("billing_retry");
    expect(fromServerStatus(4, past, renewal, NOW)).toMatchObject({ current_period_end: at(NOW + 10 * DAY), status: "grace" });
    expect(fromServerStatus(5, transaction(), renewal, NOW).status).toBe("revoked");
  });

  it("grants access like is_entitled: active or grace, one day of slack", () => {
    expect(grantsAccess({ current_period_end: at(NOW - DAY / 2), status: "active" }, NOW)).toBe(true);
    expect(grantsAccess({ current_period_end: at(NOW - 2 * DAY), status: "active" }, NOW)).toBe(false);
    expect(grantsAccess({ current_period_end: null, status: "active" }, NOW)).toBe(true);
    expect(grantsAccess({ current_period_end: at(NOW + DAY), status: "billing_retry" }, NOW)).toBe(false);
  });
});
