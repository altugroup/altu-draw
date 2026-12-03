// SPDX-License-Identifier: AGPL-3.0-or-later

import "server-only";

import { randomUUID } from "node:crypto";

import { admin, env, fail, type Admin } from "../core";
import { mailer, type Mailer } from "../email";
import { STRIPE_API_VERSION, stripeClient, type StripeClient } from "./api";

/**
 * What the Stripe routes reach the outside world through. The route files
 * pass `liveDeps`; unit tests pass fakes (./fakes.ts).
 */
export type Deps = {
  /** The service-role client. Called only after the route's keys were found. */
  admin: () => Admin;
  fetch: typeof fetch;
  mail: Mailer;
  now: () => Date;
  /** A fresh random id (idempotency keys). */
  uuid: () => string;
};

export const liveDeps: Deps = {
  admin,
  fetch: (input, init) => fetch(input, init),
  mail: mailer(),
  now: () => new Date(),
  uuid: randomUUID,
};

/**
 * Whether Stripe Managed Payments is on (`STRIPE_MANAGED_PAYMENTS=1`): Link
 * (Stripe) is then the seller. Otherwise Altu sells through plain Stripe and
 * owes the consumer the withdrawal function, the stored request to start at
 * once and the yearly renewal reminder itself.
 */
export const managedPayments = () => env("STRIPE_MANAGED_PAYMENTS") === "1";

export const stripeFor = (deps: Deps): StripeClient =>
  stripeClient({ fetch: deps.fetch, secretKey: env("STRIPE_SECRET_KEY") ?? "", version: env("STRIPE_API_VERSION") ?? STRIPE_API_VERSION });

/** The request's JSON body as an object; `{}` when there is none or it is not an object. */
export async function readBody(request: Request): Promise<Record<string, unknown>> {
  try {
    const value: unknown = JSON.parse(await request.text());
    return value && typeof value === "object" && !Array.isArray(value) ? (value as Record<string, unknown>) : {};
  } catch {
    return {};
  }
}

/** Runs a handler; anything it throws becomes a 500 and one log line without personal data. */
export async function guarded(name: string, run: () => Promise<Response>): Promise<Response> {
  try {
    return await run();
  } catch (error) {
    console.error(`[billing] ${name} failed: ${error instanceof Error ? error.message : "unknown error"}`);
    return fail(500, "server_error");
  }
}
