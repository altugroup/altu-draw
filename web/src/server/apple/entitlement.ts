// SPDX-License-Identifier: AGPL-3.0-or-later

import type { JWSRenewalInfoDecodedPayload, JWSTransactionDecodedPayload } from "@apple/app-store-server-library";

import type { SubscriptionRow } from "../core";

/**
 * What an App Store event means for the `subscriptions` row of that
 * purchase (`source = 'apple'`, `external_id = originalTransactionId`).
 * Pure: verified, decoded data in, the row's new state out.
 */

export type SubscriptionState = Pick<
  SubscriptionRow,
  "current_period_end" | "environment" | "product_id" | "status" | "will_renew"
>;

export type Outcome =
  /** Acknowledge the event; the row is left as it is. */
  | { kind: "ignore"; reason: string }
  /** Write this state to the row. */
  | { kind: "apply"; state: SubscriptionState };

export type NotificationInput = {
  /** The row for this originalTransactionId, if there is one. */
  existing: SubscriptionRow | null;
  /** Milliseconds. */
  now: number;
  renewal?: JWSRenewalInfoDecodedPayload;
  subtype?: string;
  transaction?: JWSTransactionDecodedPayload;
  type: string;
};

const SUBSCRIPTION = "Auto-Renewable Subscription";

const iso = (ms: number | null | undefined): string | null =>
  typeof ms === "number" && Number.isFinite(ms) ? new Date(ms).toISOString() : null;

const millis = (value: string | null | undefined): number => {
  const parsed = value ? Date.parse(value) : Number.NaN;
  return Number.isFinite(parsed) ? parsed : 0;
};

/** `will_renew` is Apple's `autoRenewStatus === 1`; without renewal info, the fallback. */
const willRenew = (renewal: JWSRenewalInfoDecodedPayload | undefined, fallback: boolean): boolean =>
  renewal?.autoRenewStatus === undefined ? fallback : renewal.autoRenewStatus === 1;

/** `Production` → `production`, as the `environment` column stores it. */
export const environmentName = (value: string | undefined): string => (value ?? "production").toLowerCase();

/** Whether this is a transaction of an auto-renewable subscription (the only kind sold). */
export const isSubscription = (transaction: JWSTransactionDecodedPayload): boolean =>
  transaction.type === undefined || transaction.type === SUBSCRIPTION;

/**
 * The state a transaction shows on its own: revoked when Apple took it back,
 * active until `expiresDate`, expired after. It cannot tell a grace period or
 * a billing retry from an expiry; notifications (or the Server API) do that.
 */
export function fromTransaction(
  transaction: JWSTransactionDecodedPayload,
  renewal: JWSRenewalInfoDecodedPayload | undefined,
  now: number
): SubscriptionState {
  const expires = transaction.expiresDate ?? null;
  const status: SubscriptionRow["status"] =
    transaction.revocationDate !== undefined ? "revoked" : expires !== null && expires > now ? "active" : "expired";
  return {
    current_period_end: iso(expires),
    environment: environmentName(transaction.environment),
    product_id: transaction.productId ?? "",
    status,
    will_renew: status === "active" ? willRenew(renewal, true) : false,
  };
}

/**
 * The state for a status the App Store Server API reports
 * (1 active, 2 expired, 3 billing retry, 4 billing grace period, 5 revoked).
 */
export function fromServerStatus(
  status: number,
  transaction: JWSTransactionDecodedPayload,
  renewal: JWSRenewalInfoDecodedPayload | undefined,
  now: number
): SubscriptionState {
  const base = fromTransaction(transaction, renewal, now);
  const expires = iso(transaction.expiresDate);
  switch (status) {
    case 1:
      return { ...base, current_period_end: expires, status: "active", will_renew: willRenew(renewal, true) };
    case 2:
      return { ...base, current_period_end: expires, status: "expired", will_renew: false };
    case 3:
      return { ...base, current_period_end: expires, status: "billing_retry", will_renew: willRenew(renewal, true) };
    case 4:
      return renewal?.gracePeriodExpiresDate !== undefined
        ? { ...base, current_period_end: iso(renewal.gracePeriodExpiresDate), status: "grace", will_renew: willRenew(renewal, true) }
        : { ...base, current_period_end: expires, status: "billing_retry", will_renew: willRenew(renewal, true) };
    case 5:
      return { ...base, current_period_end: expires, status: "revoked", will_renew: false };
    default:
      return base;
  }
}

/** The same rule as SQL `is_entitled` applies to one row (one day of slack after the period end). */
export function grantsAccess(state: Pick<SubscriptionState, "current_period_end" | "status">, now: number): boolean {
  if (state.status !== "active" && state.status !== "grace") return false;
  return state.current_period_end === null || millis(state.current_period_end) > now - 24 * 60 * 60 * 1000;
}

/**
 * What an App Store Server Notification (V2) does to the row.
 *
 *   SUBSCRIBED, DID_RENEW              active until expiresDate
 *   DID_CHANGE_RENEWAL_STATUS          will_renew only
 *   DID_FAIL_TO_RENEW + GRACE_PERIOD   grace until gracePeriodExpiresDate
 *   DID_FAIL_TO_RENEW                  billing_retry
 *   GRACE_PERIOD_EXPIRED               billing_retry
 *   EXPIRED                            expired
 *   REFUND, REVOKE                     revoked
 *   REFUND_REVERSED                    active again if not past expiry
 *   anything else                      acknowledged; product and period follow
 *                                      newer transaction info, status is kept
 */
export function fromNotification(input: NotificationInput): Outcome {
  const { existing, now, renewal, subtype, transaction, type } = input;
  if (!transaction?.originalTransactionId) return { kind: "ignore", reason: "no_transaction" };
  if (!isSubscription(transaction)) return { kind: "ignore", reason: "not_a_subscription" };
  const product = transaction.productId ?? existing?.product_id;
  if (!product) return { kind: "ignore", reason: "no_product" };

  const expires = transaction.expiresDate ?? null;
  const environment = environmentName(transaction.environment);
  const apply = (
    status: SubscriptionRow["status"],
    periodEnd: string | null,
    renews: boolean,
    productId: string = product
  ): Outcome => ({
    kind: "apply",
    state: { current_period_end: periodEnd, environment, product_id: productId, status, will_renew: renews },
  });

  switch (type) {
    case "SUBSCRIBED":
    case "DID_RENEW":
      return apply("active", iso(expires), willRenew(renewal, true));

    case "DID_CHANGE_RENEWAL_STATUS": {
      const renews = willRenew(renewal, subtype === "AUTO_RENEW_ENABLED");
      if (existing) return apply(existing.status, existing.current_period_end, renews, existing.product_id);
      const derived = fromTransaction(transaction, renewal, now);
      return apply(derived.status, derived.current_period_end, derived.status === "active" ? renews : false);
    }

    case "DID_FAIL_TO_RENEW":
      // With Billing Grace Period on, Apple says until when access must stay: honour it.
      if (subtype === "GRACE_PERIOD" && renewal?.gracePeriodExpiresDate !== undefined) {
        return apply("grace", iso(renewal.gracePeriodExpiresDate), willRenew(renewal, true));
      }
      return apply("billing_retry", iso(expires), willRenew(renewal, true));

    case "GRACE_PERIOD_EXPIRED":
      return apply("billing_retry", iso(expires), willRenew(renewal, true));

    case "EXPIRED":
      return apply("expired", iso(expires), false);

    case "REFUND":
      // A refund of an earlier period does not end the one that is running:
      // the row describes the current period, so it is left alone.
      if (existing?.status === "active" && expires !== null && expires < millis(existing.current_period_end)) {
        return { kind: "ignore", reason: "refund_of_earlier_period" };
      }
      return apply("revoked", iso(expires), false);

    case "REVOKE":
      return apply("revoked", iso(expires), false);

    case "REFUND_REVERSED": {
      if (existing && existing.status !== "revoked") {
        return apply(existing.status, existing.current_period_end, willRenew(renewal, existing.will_renew), existing.product_id);
      }
      const active = expires !== null && expires > now;
      return apply(active ? "active" : "expired", iso(expires), active ? willRenew(renewal, existing?.will_renew ?? false) : false);
    }

    default: {
      // DID_CHANGE_RENEWAL_PREF, OFFER_REDEEMED, PRICE_INCREASE, RENEWAL_EXTENDED,
      // RENEWAL_EXTENSION, CONSUMPTION_REQUEST, ONE_TIME_CHARGE, REFUND_DECLINED, …
      // The status is not theirs to change. A transaction that shows a paid
      // period later than the one on the row (an upgrade, an extended
      // renewal date) moves the product and the period forward.
      const paid = expires !== null && expires > now && transaction.revocationDate === undefined;
      if (!existing) {
        return paid ? apply("active", iso(expires), willRenew(renewal, true)) : { kind: "ignore", reason: "nothing_to_update" };
      }
      const known = millis(existing.current_period_end);
      const newer = paid && (existing.status === "active" ? expires >= known : expires > known);
      if (newer) return apply("active", iso(expires), willRenew(renewal, existing.will_renew));
      return apply(existing.status, existing.current_period_end, willRenew(renewal, existing.will_renew), existing.product_id);
    }
  }
}
