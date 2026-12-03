// SPDX-License-Identifier: AGPL-3.0-or-later

import "server-only";

/**
 * Stripe's REST API over `fetch`: form-encoded bodies with bracket notation,
 * a pinned `Stripe-Version`, and an `Idempotency-Key` on every create.
 * No SDK. The `fetch` is injected so unit tests run against a fake
 * (./fakes.ts) and nothing here ever reaches Stripe in a test.
 */

/** The API version every request is pinned to (override: `STRIPE_API_VERSION`). */
export const STRIPE_API_VERSION = "2025-09-30.clover";

export const STRIPE_API_BASE = "https://api.stripe.com";

export type FormValue = string | number | boolean | null | undefined | FormValue[] | { [key: string]: FormValue };
export type FormParams = { [key: string]: FormValue };

/** `{ a: { b: 1 }, c: ["x"] }` → `[["a[b]", "1"], ["c[0]", "x"]]`. Null and undefined are left out. */
export function flattenForm(params: FormParams): [string, string][] {
  const out: [string, string][] = [];
  const walk = (key: string, value: FormValue) => {
    if (value === null || value === undefined) return;
    if (Array.isArray(value)) value.forEach((item, index) => walk(`${key}[${index}]`, item));
    else if (typeof value === "object") for (const [k, v] of Object.entries(value)) walk(`${key}[${k}]`, v);
    else out.push([key, String(value)]);
  };
  for (const [key, value] of Object.entries(params)) walk(key, value);
  return out;
}

export const encodeForm = (params: FormParams) => new URLSearchParams(flattenForm(params)).toString();

/** A refusal from Stripe. The message carries the status, type and code only (never Stripe's free text). */
export class StripeError extends Error {
  constructor(
    readonly status: number,
    readonly type: string | undefined,
    readonly code: string | undefined
  ) {
    super(`stripe ${status} ${type ?? "error"}${code ? `/${code}` : ""}`);
    this.name = "StripeError";
  }
}

export type StripeClient = {
  /** DELETE; parameters go in the form body. */
  del<T>(path: string, params?: FormParams): Promise<T>;
  get<T>(path: string, query?: FormParams): Promise<T>;
  /** POST with an idempotency key (required: every POST here creates something). */
  post<T>(path: string, params: FormParams, idempotencyKey: string): Promise<T>;
};

export function stripeClient(options: { fetch: typeof fetch; secretKey: string; version?: string }): StripeClient {
  const base = {
    authorization: `Bearer ${options.secretKey}`,
    "stripe-version": options.version ?? STRIPE_API_VERSION,
  };

  async function call<T>(method: "DELETE" | "GET" | "POST", path: string, params: FormParams, key?: string): Promise<T> {
    const encoded = encodeForm(params);
    const isGet = method === "GET";
    const url = `${STRIPE_API_BASE}${path}${isGet && encoded ? `?${encoded}` : ""}`;
    const headers: Record<string, string> = { ...base };
    if (!isGet) headers["content-type"] = "application/x-www-form-urlencoded";
    if (key) headers["idempotency-key"] = key;
    const send = () =>
      options.fetch(url, { body: isGet ? undefined : encoded, headers, method, signal: AbortSignal.timeout(20_000) });

    let response: Response;
    try {
      response = await send();
    } catch (error) {
      // A network failure is retried once where that is safe: a read, or a create with an idempotency key.
      if (!isGet && !key) throw error;
      response = await send();
    }
    const body = (await response.json().catch(() => null)) as { error?: { code?: string; type?: string } } | null;
    if (!response.ok) throw new StripeError(response.status, body?.error?.type, body?.error?.code);
    return body as T;
  }

  return {
    del: (path, params = {}) => call("DELETE", path, params),
    get: (path, query = {}) => call("GET", path, query),
    post: (path, params, idempotencyKey) => call("POST", path, params, idempotencyKey),
  };
}

// The parts of Stripe's objects these routes read.

export type StripePrice = { currency: string; id: string; unit_amount: number | null };

export type StripeInvoicePayment = {
  payment?: { charge?: string | { id: string }; payment_intent?: string | { id: string }; type?: string };
  status?: string;
};

export type StripeInvoice = {
  amount_paid: number;
  /** Before API version 2025-03-31. */
  charge?: string | { id: string } | null;
  currency: string;
  id: string;
  /** Before API version 2025-03-31. */
  payment_intent?: string | { id: string } | null;
  /** From API version 2025-03-31, when expanded. */
  payments?: { data: StripeInvoicePayment[] };
  status: string | null;
};

export type StripeSubscriptionItem = {
  /** From API version 2025-03-31 the period lives on the item. */
  current_period_end?: number;
  current_period_start?: number;
  price: StripePrice;
};

export type StripeSubscription = {
  cancel_at_period_end: boolean;
  created: number;
  /** Before API version 2025-03-31 the period lived here. */
  current_period_end?: number;
  current_period_start?: number;
  customer: string | { id: string };
  id: string;
  items: { data: StripeSubscriptionItem[] };
  latest_invoice?: string | StripeInvoice | null;
  livemode: boolean;
  metadata: Record<string, string> | null;
  start_date?: number;
  status: string;
};

export const idOf = (value: string | { id: string } | null | undefined): string | undefined =>
  typeof value === "string" ? value : (value?.id ?? undefined);

/** The current period's end (seconds), from the subscription or, on newer API versions, its first item. */
export const periodEnd = (sub: StripeSubscription): number | undefined =>
  sub.current_period_end ?? sub.items?.data?.[0]?.current_period_end;

export const periodStart = (sub: StripeSubscription): number | undefined =>
  sub.current_period_start ?? sub.items?.data?.[0]?.current_period_start;
