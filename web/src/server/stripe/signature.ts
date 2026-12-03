// SPDX-License-Identifier: AGPL-3.0-or-later

import "server-only";

import { createHmac, timingSafeEqual } from "node:crypto";

/**
 * Stripe's webhook signature scheme: the `Stripe-Signature` header is
 * `t=<unix seconds>,v1=<hex>[,v1=<hex>…][,v0=…]`, and each `v1` is the
 * HMAC-SHA256 of `${t}.${raw body}` keyed with the endpoint secret. Several
 * `v1` values appear while a secret is being rolled; one match is enough.
 */

export const SIGNATURE_TOLERANCE_SECONDS = 300;

const hmac = (secret: string, timestamp: string | number, payload: string) =>
  createHmac("sha256", secret).update(`${timestamp}.${payload}`, "utf8").digest("hex");

/** Whether `header` is a valid, fresh signature of `payload` (the raw request body). */
export function verifyStripeSignature(
  payload: string,
  header: string | null | undefined,
  secret: string,
  nowMs: number,
  toleranceSeconds = SIGNATURE_TOLERANCE_SECONDS
): boolean {
  if (!header || !secret) return false;
  let timestamp: string | undefined;
  const candidates: string[] = [];
  for (const part of header.split(",")) {
    const at = part.indexOf("=");
    if (at < 1) continue;
    const key = part.slice(0, at).trim();
    const value = part.slice(at + 1).trim();
    if (key === "t") timestamp = value;
    else if (key === "v1") candidates.push(value);
  }
  if (!timestamp || !/^\d{1,12}$/.test(timestamp) || candidates.length === 0) return false;
  if (Math.abs(nowMs / 1000 - Number(timestamp)) > toleranceSeconds) return false;

  const expected = Buffer.from(hmac(secret, timestamp, payload), "utf8");
  let valid = false;
  for (const candidate of candidates) {
    const given = Buffer.from(candidate, "utf8");
    // Every candidate is compared (no early exit), each in constant time.
    if (given.length === expected.length && timingSafeEqual(given, expected)) valid = true;
  }
  return valid;
}

/** A `Stripe-Signature` header for `payload`: for tests and for replaying an event locally. */
export const signStripePayload = (payload: string, secret: string, nowMs: number) => {
  const t = Math.floor(nowMs / 1000);
  return `t=${t},v1=${hmac(secret, t, payload)}`;
};
