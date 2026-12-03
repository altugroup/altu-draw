// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Admin } from "../core";
import type { Mail } from "../email";
import type { Deps } from "./deps";

/**
 * In-memory stand-ins for the unit tests: Stripe's REST endpoints behind a
 * `fetch`, and the Supabase tables and Auth calls the billing routes touch.
 * Nothing here opens a connection. Not imported by any route.
 *
 * The Stripe fake is strict the way Stripe is: it wants the bearer key, a
 * `Stripe-Version`, form-encoded bodies, known parameters only, and it
 * replays a response for a repeated `Idempotency-Key`. It records every
 * request so a test can assert the exact parameters that were sent.
 */

type Json = Record<string, unknown>;

export type RecordedRequest = {
  headers: Record<string, string>;
  idempotencyKey?: string;
  method: string;
  /** The form fields exactly as sent, bracket notation and all (the query for a GET). */
  params: Record<string, string>;
  path: string;
};

export type FakeSubscriptionInput = {
  amountPaid?: number;
  cancel_at_period_end?: boolean;
  currency?: string;
  current_period_end: number;
  current_period_start?: number;
  customer?: string;
  id: string;
  /** false: no invoice at all. Default: one paid invoice of `amountPaid` (0 when omitted). */
  invoice?: boolean;
  invoiceStatus?: string;
  livemode?: boolean;
  metadata?: Record<string, string>;
  /** Where the period is reported: on the item (API 2025-03-31 and later) or on the subscription (before). */
  periodOn?: "item" | "subscription";
  price: string;
  start_date?: number;
  status: string;
  unitAmount?: number;
};

const SESSION_PARAMS = [
  "cancel_url",
  "client_reference_id",
  "customer",
  "customer_email",
  "line_items",
  "locale",
  "managed_payments",
  "metadata",
  "mode",
  "subscription_data",
  "success_url",
];

const stripeError = (status: number, type: string, code: string | undefined, message: string) =>
  new Response(JSON.stringify({ error: { code, message, type } }), { headers: { "content-type": "application/json" }, status });

export function fakeStripe(options: { now?: () => Date; secretKey?: string } = {}) {
  const secretKey = options.secretKey ?? "sk_test_fake";
  const now = () => Math.floor((options.now?.() ?? new Date()).getTime() / 1000);
  const requests: RecordedRequest[] = [];
  const customers = new Map<string, Json>();
  const sessions = new Map<string, Json>();
  const portalSessions: Json[] = [];
  const subscriptions = new Map<string, Json>();
  const invoices = new Map<string, Json>();
  const payments = new Map<string, { amount: number; currency: string; refunded: number }>();
  const refunds: Json[] = [];
  const prices = new Set<string>();
  const replays = new Map<string, { body: string; fingerprint: string; status: number }>();
  let counter = 0;
  let failures: (number | "network")[] = [];
  const next = (prefix: string) => `${prefix}_${String((counter += 1)).padStart(4, "0")}`;

  function addSubscription(input: FakeSubscriptionInput) {
    prices.add(input.price);
    const start = input.current_period_start ?? input.current_period_end - 30 * 86_400;
    const period = { current_period_end: input.current_period_end, current_period_start: start };
    const onItem = (input.periodOn ?? "item") === "item";
    let latest: string | null = null;
    if (input.invoice !== false) {
      latest = `in_${input.id}`;
      const intent = `pi_${input.id}`;
      const amount = input.amountPaid ?? 0;
      invoices.set(latest, {
        amount_paid: amount,
        currency: input.currency ?? "sek",
        id: latest,
        object: "invoice",
        payments: { data: amount > 0 ? [{ payment: { payment_intent: intent, type: "payment_intent" }, status: "paid" }] : [] },
        status: input.invoiceStatus ?? "paid",
      });
      if (amount > 0) payments.set(intent, { amount, currency: input.currency ?? "sek", refunded: 0 });
    }
    const sub: Json = {
      cancel_at_period_end: input.cancel_at_period_end ?? false,
      created: input.start_date ?? start,
      customer: input.customer ?? "cus_seeded",
      id: input.id,
      items: {
        data: [
          {
            ...(onItem ? period : {}),
            price: { currency: input.currency ?? "sek", id: input.price, unit_amount: input.unitAmount ?? 34_900 },
          },
        ],
      },
      latest_invoice: latest,
      livemode: input.livemode ?? false,
      metadata: input.metadata ?? {},
      object: "subscription",
      start_date: input.start_date ?? start,
      status: input.status,
      ...(onItem ? {} : period),
    };
    subscriptions.set(input.id, sub);
    return sub;
  }

  function route(method: string, path: string, params: Record<string, string>): Response | Json {
    const top = (allowed: string[]) => Object.keys(params).find((key) => !allowed.includes(key.split("[")[0]));
    const unknown = (key: string) => stripeError(400, "invalid_request_error", "parameter_unknown", `Received unknown parameter: ${key}`);
    const missing = (key: string) => stripeError(400, "invalid_request_error", "parameter_missing", `Missing required param: ${key}.`);
    const noSuch = (what: string, id: string) => stripeError(404, "invalid_request_error", "resource_missing", `No such ${what}: '${id}'`);

    if (method === "POST" && path === "/v1/customers") {
      const bad = top(["email", "metadata", "name"]);
      if (bad) return unknown(bad);
      const id = next("cus");
      const metadata = Object.fromEntries(
        Object.entries(params).flatMap(([key, value]) => (key.startsWith("metadata[") ? [[key.slice(9, -1), value]] : []))
      );
      const customer = { email: params.email ?? null, id, metadata, object: "customer" };
      customers.set(id, customer);
      return customer;
    }

    if (method === "POST" && path === "/v1/checkout/sessions") {
      const bad = top(SESSION_PARAMS);
      if (bad) return unknown(bad);
      for (const key of ["mode", "success_url", "line_items[0][price]"]) if (!params[key]) return missing(key);
      if (!prices.has(params["line_items[0][price]"])) return noSuch("price", params["line_items[0][price]"]);
      if (params.customer && !customers.has(params.customer)) return noSuch("customer", params.customer);
      if (params.customer && params.customer_email) {
        return stripeError(400, "invalid_request_error", "parameter_invalid", "You may only specify one of these parameters: customer, customer_email.");
      }
      const trial = params["subscription_data[trial_period_days]"];
      if (trial !== undefined && !/^[1-9]\d*$/.test(trial)) {
        return stripeError(400, "invalid_request_error", "parameter_invalid_integer", "Invalid integer: trial_period_days");
      }
      if (params.locale && !["auto", "en", "sv"].includes(params.locale)) {
        return stripeError(400, "invalid_request_error", "parameter_invalid", "Invalid locale");
      }
      const id = next("cs_test");
      const session = {
        client_reference_id: params.client_reference_id ?? null,
        customer: params.customer ?? null,
        id,
        mode: params.mode,
        object: "checkout.session",
        url: `https://checkout.stripe.com/c/pay/${id}`,
      };
      sessions.set(id, session);
      return session;
    }

    if (method === "POST" && path === "/v1/billing_portal/sessions") {
      const bad = top(["customer", "locale", "return_url"]);
      if (bad) return unknown(bad);
      if (!params.customer) return missing("customer");
      if (!customers.has(params.customer)) return noSuch("customer", params.customer);
      const id = next("bps");
      const session = {
        customer: params.customer,
        id,
        object: "billing_portal.session",
        return_url: params.return_url ?? null,
        url: `https://billing.stripe.com/p/session/${id}`,
      };
      portalSessions.push(session);
      return session;
    }

    const subMatch = /^\/v1\/subscriptions\/([^/]+)$/.exec(path);
    if (subMatch) {
      const id = decodeURIComponent(subMatch[1]);
      const sub = subscriptions.get(id);
      if (!sub) return noSuch("subscription", id);
      if (method === "GET") {
        const bad = top(["expand"]);
        if (bad) return unknown(bad);
        const expand = Object.entries(params).flatMap(([key, value]) => (key.startsWith("expand[") ? [value] : []));
        const copy = structuredClone(sub);
        if (typeof copy.latest_invoice === "string" && expand.some((entry) => entry.startsWith("latest_invoice"))) {
          const invoice = structuredClone(invoices.get(copy.latest_invoice)) as Json;
          if (!expand.includes("latest_invoice.payments")) delete invoice.payments;
          copy.latest_invoice = invoice;
        }
        return copy;
      }
      if (method === "DELETE") {
        const bad = top(["invoice_now", "prorate"]);
        if (bad) return unknown(bad);
        for (const key of ["invoice_now", "prorate"]) {
          if (params[key] !== undefined && params[key] !== "true" && params[key] !== "false") {
            return stripeError(400, "invalid_request_error", "parameter_invalid", `Invalid boolean: ${key}`);
          }
        }
        if (sub.status === "canceled") return noSuch("subscription", id);
        sub.status = "canceled";
        sub.canceled_at = now();
        sub.ended_at = now();
        return structuredClone(sub);
      }
    }

    const invoiceMatch = /^\/v1\/invoices\/([^/]+)$/.exec(path);
    if (method === "GET" && invoiceMatch) {
      const invoice = invoices.get(decodeURIComponent(invoiceMatch[1]));
      if (!invoice) return noSuch("invoice", invoiceMatch[1]);
      const copy = structuredClone(invoice);
      if (!Object.values(params).includes("payments")) delete copy.payments;
      return copy;
    }

    if (method === "POST" && path === "/v1/refunds") {
      const bad = top(["amount", "charge", "metadata", "payment_intent", "reason"]);
      if (bad) return unknown(bad);
      const reference = params.payment_intent ?? params.charge;
      if (!reference) return missing("payment_intent");
      const payment = payments.get(reference);
      if (!payment) return noSuch("payment_intent", reference);
      if (params.amount !== undefined && !/^[1-9]\d*$/.test(params.amount)) {
        return stripeError(400, "invalid_request_error", "parameter_invalid_integer", "Invalid positive integer");
      }
      const amount = params.amount ? Number(params.amount) : payment.amount - payment.refunded;
      if (amount > payment.amount - payment.refunded) {
        return stripeError(400, "invalid_request_error", "charge_already_refunded", "Refund amount is greater than the unrefunded amount.");
      }
      payment.refunded += amount;
      const refund = {
        amount,
        currency: payment.currency,
        id: next("re"),
        object: "refund",
        payment_intent: reference,
        reason: params.reason ?? null,
        status: "succeeded",
      };
      refunds.push(refund);
      return refund;
    }

    return stripeError(404, "invalid_request_error", "url_invalid", `Unrecognized request URL (${method}: ${path}).`);
  }

  const fetchImpl: typeof fetch = async (input, init) => {
    const url = new URL(typeof input === "string" ? input : input instanceof URL ? input.href : input.url);
    const method = (init?.method ?? "GET").toUpperCase();
    const headers: Record<string, string> = {};
    new Headers(init?.headers).forEach((value, key) => (headers[key] = value));
    const body = typeof init?.body === "string" ? init.body : "";
    const params = Object.fromEntries(method === "GET" ? url.searchParams : new URLSearchParams(body));
    const idempotencyKey = headers["idempotency-key"];
    requests.push({ headers, idempotencyKey, method, params, path: url.pathname });

    const failure = failures.shift();
    if (failure === "network") throw new TypeError("fetch failed");
    if (typeof failure === "number") return stripeError(failure, "api_error", undefined, "Something went wrong.");

    if (url.origin !== "https://api.stripe.com") throw new TypeError(`fake Stripe was asked for ${url.origin}`);
    if (headers.authorization !== `Bearer ${secretKey}`) {
      return stripeError(401, "invalid_request_error", undefined, "Invalid API Key provided.");
    }
    if (!headers["stripe-version"]) return stripeError(400, "invalid_request_error", undefined, "The fake wants a pinned Stripe-Version.");
    if (method !== "GET" && headers["content-type"] !== "application/x-www-form-urlencoded") {
      return stripeError(400, "invalid_request_error", undefined, "Invalid request: unsupported Content-Type.");
    }
    if (method === "GET" && body) return stripeError(400, "invalid_request_error", undefined, "A GET carries no body.");

    const fingerprint = `${method} ${url.pathname} ${body}`;
    if (idempotencyKey) {
      const seen = replays.get(idempotencyKey);
      if (seen) {
        if (seen.fingerprint !== fingerprint) {
          return stripeError(400, "idempotency_error", undefined, "Keys for idempotent requests can only be used with the same parameters.");
        }
        return new Response(seen.body, { headers: { "content-type": "application/json", "idempotent-replayed": "true" }, status: seen.status });
      }
    }
    const result = route(method, url.pathname, params);
    const response = result instanceof Response ? result : new Response(JSON.stringify(result), { headers: { "content-type": "application/json" }, status: 200 });
    if (idempotencyKey && response.status < 500) {
      replays.set(idempotencyKey, { body: await response.clone().text(), fingerprint, status: response.status });
    }
    return response;
  };

  return {
    addPrice: (id: string) => void prices.add(id),
    addSubscription,
    customers,
    /** Make the next requests fail: an HTTP status from Stripe, or a network error. */
    failNext: (...kinds: (number | "network")[]) => void (failures = failures.concat(kinds)),
    fetch: fetchImpl,
    invoices,
    payments,
    portalSessions,
    refunds,
    requests,
    /** The recorded requests to one endpoint. */
    sent: (method: string, path: string | RegExp) =>
      requests.filter((entry) => entry.method === method && (typeof path === "string" ? entry.path === path : path.test(entry.path))),
    sessions,
    subscriptions,
  };
}

export type FakeStripe = ReturnType<typeof fakeStripe>;

// ---------------------------------------------------------------------------
// Supabase
// ---------------------------------------------------------------------------

type Row = Record<string, unknown>;
type Outcome = { data: unknown; error: { code?: string; message: string } | null };
type Operation = "delete" | "insert" | "select" | "update" | "upsert";

const PRIMARY: Record<string, string[]> = {
  app_config: ["id"],
  billing_consents: ["id"],
  billing_customers: ["user_id"],
  billing_events: ["source", "event_id"],
  subscriptions: ["source", "external_id"],
};
const UNIQUE: Record<string, string[]> = { billing_customers: ["stripe_customer_id"] };
/** Tables whose `user_id` references `auth.users`. */
const OWNED = ["billing_consents", "billing_customers", "subscriptions"];

const compare = (a: unknown, b: unknown): number => {
  if (typeof a === "string" && typeof b === "string") {
    const [x, y] = [Date.parse(a), Date.parse(b)];
    if (!Number.isNaN(x) && !Number.isNaN(y) && a.includes("T") && b.includes("T")) return x - y;
    return a < b ? -1 : a > b ? 1 : 0;
  }
  return Number(a) - Number(b);
};

export function fakeDb(options: { now?: () => Date } = {}) {
  const now = () => options.now?.() ?? new Date();
  const tables: Record<string, Row[]> = {
    app_config: [{ billing_enabled: true, free_max_bytes: null, free_max_canvases: 3, id: true }],
    billing_consents: [],
    billing_customers: [],
    billing_events: [],
    subscriptions: [],
  };
  const users = new Map<string, { email: string; id: string; user_metadata: Record<string, unknown> }>();
  const tokens = new Map<string, string>();
  /** Every write that was applied, in order. */
  const writes: { op: Operation; row: Row; table: string }[] = [];
  let failures: { op?: Operation; table: string }[] = [];
  let serial = 0;

  class Query implements PromiseLike<Outcome> {
    private filters: ((row: Row) => boolean)[] = [];
    private op: Operation = "select";
    private payload: Row[] = [];
    private columns: string[] | null = null;
    private sort: { ascending: boolean; column: string } | null = null;
    private max: number | null = null;
    private one: "maybe" | "single" | null = null;

    constructor(private readonly table: string) {}

    select(columns = "*") {
      this.columns = columns.trim() === "*" ? null : columns.split(",").map((column) => column.trim());
      return this;
    }
    insert(rows: Row | Row[]) {
      this.op = "insert";
      this.payload = Array.isArray(rows) ? rows : [rows];
      return this;
    }
    upsert(rows: Row | Row[], _options?: { onConflict?: string }) {
      this.op = "upsert";
      this.payload = Array.isArray(rows) ? rows : [rows];
      return this;
    }
    update(patch: Row) {
      this.op = "update";
      this.payload = [patch];
      return this;
    }
    delete() {
      this.op = "delete";
      return this;
    }
    eq(column: string, value: unknown) {
      this.filters.push((row) => row[column] === value);
      return this;
    }
    in(column: string, values: unknown[]) {
      this.filters.push((row) => values.includes(row[column]));
      return this;
    }
    gte(column: string, value: unknown) {
      this.filters.push((row) => row[column] != null && compare(row[column], value) >= 0);
      return this;
    }
    lte(column: string, value: unknown) {
      this.filters.push((row) => row[column] != null && compare(row[column], value) <= 0);
      return this;
    }
    order(column: string, options: { ascending?: boolean } = {}) {
      this.sort = { ascending: options.ascending ?? true, column };
      return this;
    }
    limit(count: number) {
      this.max = count;
      return this;
    }
    maybeSingle() {
      this.one = "maybe";
      return this;
    }
    single() {
      this.one = "single";
      return this;
    }
    then<A = Outcome, B = never>(
      resolve?: ((value: Outcome) => A | PromiseLike<A>) | null,
      reject?: ((reason: unknown) => B | PromiseLike<B>) | null
    ): Promise<A | B> {
      return Promise.resolve()
        .then(() => this.run())
        .then(resolve, reject);
    }

    private key(row: Row) {
      return (PRIMARY[this.table] ?? []).map((column) => String(row[column])).join("\u0000");
    }

    private violation(row: Row, self?: Row): Outcome["error"] {
      const rows = tables[this.table];
      if (OWNED.includes(this.table) && row.user_id != null && !users.has(String(row.user_id))) {
        return {
          code: "23503",
          message: `insert or update on table "${this.table}" violates foreign key constraint "${this.table}_user_id_fkey"`,
        };
      }
      if (this.table === "billing_consents") {
        // The two checks of migration 20261202000600_withdrawal_info.sql.
        const known = ["immediate_start", "withdrawal", "withdrawal_info"].includes(String(row.kind));
        if (!known || (row.kind === "withdrawal_info" && row.version == null)) {
          return { code: "23514", message: 'new row for relation "billing_consents" violates check constraint' };
        }
      }
      for (const column of UNIQUE[this.table] ?? []) {
        if (rows.some((other) => other !== self && other[column] === row[column])) {
          return { code: "23505", message: `duplicate key value violates unique constraint "${this.table}_${column}_key"` };
        }
      }
      return null;
    }

    private defaults(row: Row): Row {
      const stamp = now().toISOString();
      const base: Row = { created_at: stamp };
      if (this.table === "billing_events") Object.assign(base, { extract: {}, processed_at: null, received_at: stamp });
      if (this.table === "billing_consents") Object.assign(base, { details: {}, id: `consent-${(serial += 1)}`, reference: null, stripe_subscription_id: null, version: null });
      if (this.table === "subscriptions") Object.assign(base, { environment: "production", updated_at: stamp, will_renew: false });
      if (this.table === "billing_events") delete base.created_at;
      return { ...base, ...row };
    }

    private run(): Outcome {
      const rows = tables[this.table];
      if (!rows) return { data: null, error: { code: "42P01", message: `relation "public.${this.table}" does not exist` } };
      const failing = failures.findIndex((entry) => entry.table === this.table && (!entry.op || entry.op === this.op));
      if (failing >= 0) {
        failures.splice(failing, 1);
        return { data: null, error: { code: "XX000", message: "the fake database was told to fail" } };
      }

      let affected: Row[] = [];
      if (this.op === "insert" || this.op === "upsert") {
        for (const given of this.payload) {
          const existing = rows.find((row) => this.key(row) === this.key(this.defaults(given)) && PRIMARY[this.table].every((c) => given[c] !== undefined));
          if (existing && this.op === "insert") {
            return { data: null, error: { code: "23505", message: `duplicate key value violates unique constraint "${this.table}_pkey"` } };
          }
          const candidate = existing ? { ...existing, ...given } : this.defaults(given);
          const error = this.violation(candidate, existing);
          if (error) return { data: null, error };
          if (existing) Object.assign(existing, given);
          else rows.push(candidate);
          const stored = existing ?? candidate;
          writes.push({ op: this.op, row: structuredClone(stored), table: this.table });
          affected.push(stored);
        }
      } else {
        affected = rows.filter((row) => this.filters.every((filter) => filter(row)));
        if (this.op === "update") {
          for (const row of affected) {
            const error = this.violation({ ...row, ...this.payload[0] }, row);
            if (error) return { data: null, error };
            Object.assign(row, this.payload[0]);
            writes.push({ op: "update", row: structuredClone(row), table: this.table });
          }
        } else if (this.op === "delete") {
          tables[this.table] = rows.filter((row) => !affected.includes(row));
          for (const row of affected) writes.push({ op: "delete", row: structuredClone(row), table: this.table });
        }
      }

      if (this.op !== "select" && this.columns === null && this.one === null) return { data: null, error: null };
      let result = affected.map((row) => structuredClone(row));
      if (this.sort) {
        const { ascending, column } = this.sort;
        result.sort((a, b) => compare(a[column], b[column]) * (ascending ? 1 : -1));
      }
      if (this.max !== null) result = result.slice(0, this.max);
      if (this.columns) result = result.map((row) => Object.fromEntries(this.columns!.map((column) => [column, row[column] ?? null])));
      if (this.one) {
        if (result.length > 1) return { data: null, error: { code: "PGRST116", message: "JSON object requested, multiple (or no) rows returned" } };
        if (result.length === 0 && this.one === "single") {
          return { data: null, error: { code: "PGRST116", message: "JSON object requested, multiple (or no) rows returned" } };
        }
        return { data: result[0] ?? null, error: null };
      }
      return { data: result, error: null };
    }
  }

  /** `is_entitled` as docs/billing-contract.md defines it. */
  const isEntitled = (userId: string) => {
    if (tables.app_config[0]?.billing_enabled !== true) return true;
    const slack = now().getTime() - 86_400_000;
    return tables.subscriptions.some(
      (row) =>
        row.user_id === userId &&
        (row.status === "active" || row.status === "grace") &&
        (row.current_period_end == null || Date.parse(String(row.current_period_end)) > slack)
    );
  };

  const client = {
    auth: {
      admin: {
        getUserById: async (id: string) => {
          const user = users.get(id);
          return user ? { data: { user }, error: null } : { data: { user: null }, error: { message: "User not found", status: 404 } };
        },
      },
      getUser: async (token: string) => {
        const user = users.get(tokens.get(token) ?? "");
        return user ? { data: { user }, error: null } : { data: { user: null }, error: { message: "invalid JWT", status: 401 } };
      },
    },
    from: (table: string) => new Query(table),
    rpc: async (name: string, args: Record<string, unknown>) => {
      if (name !== "is_entitled") return { data: null, error: { code: "PGRST202", message: `function ${name} not found` } };
      return { data: isEntitled(String(args.p_uid)), error: null };
    },
  };

  return {
    /** An account, and the access token that signs it in. */
    addUser(id: string, email: string, user_metadata: Record<string, unknown> = {}) {
      users.set(id, { email, id, user_metadata });
      tokens.set(`token-${id}`, id);
      return `token-${id}`;
    },
    client: client as unknown as Admin,
    /** Make the next query on a table (optionally of one kind) fail. */
    failNext: (table: string, op?: Operation) => void failures.push({ op, table }),
    /** Seed a row directly (no checks beyond defaults). */
    seed(table: string, row: Row) {
      const stamp = now().toISOString();
      const stored = { created_at: stamp, ...row };
      tables[table].push(stored);
      return stored;
    },
    setBilling: (enabled: boolean) => void (tables.app_config[0].billing_enabled = enabled),
    tables,
    users,
    writes,
  };
}

export type FakeDb = ReturnType<typeof fakeDb>;

// ---------------------------------------------------------------------------
// Shared test set-up
// ---------------------------------------------------------------------------

export const TEST_ENV = {
  CRON_SECRET: "cron-secret",
  MAIL_FROM: "Altu Draw <no-reply@example.test>",
  SMTP_HOST: "smtp.example.test",
  STRIPE_MANAGED_PAYMENTS: "",
  STRIPE_PRICE_MONTHLY: "price_monthly",
  STRIPE_PRICE_YEARLY: "price_yearly",
  STRIPE_SECRET_KEY: "sk_test_fake",
  STRIPE_WEBHOOK_SECRET: "whsec_fake",
  SUPABASE_SERVICE_ROLE_KEY: "service-role-fake",
} as const;

export const USER_A = "11111111-1111-4111-8111-111111111111";
export const USER_B = "22222222-2222-4222-8222-222222222222";

/** A fake world: database, Stripe, a clock that can be moved, and an outbox of the mail that was "sent". */
export function world(start = "2026-12-02T12:00:00Z") {
  let at = new Date(start);
  const now = () => new Date(at);
  const db = fakeDb({ now });
  const stripe = fakeStripe({ now });
  stripe.addPrice(TEST_ENV.STRIPE_PRICE_MONTHLY);
  stripe.addPrice(TEST_ENV.STRIPE_PRICE_YEARLY);
  const outbox: Mail[] = [];
  let mailFails = false;
  let uuid = 0;
  const deps: Deps = {
    admin: () => db.client,
    fetch: stripe.fetch,
    mail: async (mail) => {
      if (mailFails) throw new Error("mail not sent (ECONNREFUSED)");
      outbox.push(mail);
    },
    now,
    uuid: () => `uuid-${(uuid += 1)}`,
  };
  return {
    db,
    deps,
    failMail: (fails = true) => void (mailFails = fails),
    now,
    outbox,
    /** Move the clock: to an instant, or forward by milliseconds. */
    setNow: (value: string | number) => void (at = typeof value === "number" ? new Date(at.getTime() + value) : new Date(value)),
    stripe,
  };
}

/** A request to a route, as a signed-in account when `token` is given. */
export function call(path: string, init: { body?: unknown; headers?: Record<string, string>; method?: string; token?: string } = {}) {
  const headers: Record<string, string> = { "content-type": "application/json", ...init.headers };
  if (init.token) headers.authorization = `Bearer ${init.token}`;
  const method = init.method ?? "POST";
  return new Request(`https://draw.example.test${path}`, {
    body: method === "GET" ? undefined : typeof init.body === "string" ? init.body : JSON.stringify(init.body ?? {}),
    headers,
    method,
  });
}

export const unix = (iso: string) => Math.floor(Date.parse(iso) / 1000);
