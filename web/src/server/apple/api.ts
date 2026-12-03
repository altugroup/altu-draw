// SPDX-License-Identifier: AGPL-3.0-or-later

import "server-only";

import { AppStoreServerAPIClient, Environment } from "@apple/app-store-server-library";

import { env } from "../core";

/**
 * The App Store Server API, used for one thing: asking Apple for the current
 * status of a subscription when the iPad syncs a purchase. Optional: without
 * `APPLE_ISSUER_ID`, `APPLE_KEY_ID` and `APPLE_PRIVATE_KEY` the status is
 * derived from the signed transaction instead.
 */

export type ServerStatus = {
  signedRenewalInfo?: string;
  signedTransactionInfo?: string;
  /** 1 active, 2 expired, 3 billing retry, 4 billing grace period, 5 revoked. */
  status: number;
};

/** Looks up the latest status of the subscription a transaction belongs to; null when Apple lists none. */
export type StatusLookup = (
  transactionId: string,
  originalTransactionId: string,
  environment: string | undefined
) => Promise<ServerStatus | null>;

const SIGNED: Record<string, Environment> = { Production: Environment.PRODUCTION, Sandbox: Environment.SANDBOX };

export function statusLookupFromEnv(): StatusLookup | null {
  const issuer = env("APPLE_ISSUER_ID");
  const keyId = env("APPLE_KEY_ID");
  const bundleId = env("APPLE_BUNDLE_ID");
  // The .p8 file's text; a single-line value with literal \n is accepted.
  const key = env("APPLE_PRIVATE_KEY")?.replace(/\\n/g, "\n");
  if (!issuer || !keyId || !key || !bundleId) return null;
  const clients = new Map<Environment, AppStoreServerAPIClient>();
  return async (transactionId, originalTransactionId, environmentName) => {
    const environment = SIGNED[environmentName ?? "Production"];
    if (!environment) return null;
    let client = clients.get(environment);
    if (!client) {
      client = new AppStoreServerAPIClient(key, keyId, issuer, bundleId, environment);
      clients.set(environment, client);
    }
    const response = await client.getAllSubscriptionStatuses(transactionId);
    for (const group of response.data ?? []) {
      for (const item of group.lastTransactions ?? []) {
        if (item.originalTransactionId === originalTransactionId && typeof item.status === "number") {
          return {
            signedRenewalInfo: item.signedRenewalInfo,
            signedTransactionInfo: item.signedTransactionInfo,
            status: item.status,
          };
        }
      }
    }
    return null;
  };
}
