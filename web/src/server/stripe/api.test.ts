// SPDX-License-Identifier: AGPL-3.0-or-later

import { describe, expect, it } from "vitest";

import { encodeForm, flattenForm, STRIPE_API_VERSION, stripeClient, StripeError } from "./api";
import { fakeStripe } from "./fakes";

describe("Stripe REST client", () => {
  it("encodes nested parameters with bracket notation and leaves out empty ones", () => {
    expect(
      flattenForm({ a: "x", line_items: [{ price: "p", quantity: 1 }], managed_payments: { enabled: true }, skip: undefined, sub: { metadata: { user_id: "u" }, trial: undefined } })
    ).toEqual([
      ["a", "x"],
      ["line_items[0][price]", "p"],
      ["line_items[0][quantity]", "1"],
      ["managed_payments[enabled]", "true"],
      ["sub[metadata][user_id]", "u"],
    ]);
    expect(encodeForm({ url: "https://a.test/app?x=1" })).toBe("url=https%3A%2F%2Fa.test%2Fapp%3Fx%3D1");
  });

  it("sends the key, the pinned version, a form body and the idempotency key", async () => {
    const stripe = fakeStripe();
    const client = stripeClient({ fetch: stripe.fetch, secretKey: "sk_test_fake" });
    const customer = await client.post<{ id: string }>("/v1/customers", { metadata: { user_id: "u1" } }, "customer:u1");
    const [sent] = stripe.requests;
    expect(sent.headers.authorization).toBe("Bearer sk_test_fake");
    expect(sent.headers["stripe-version"]).toBe(STRIPE_API_VERSION);
    expect(sent.headers["content-type"]).toBe("application/x-www-form-urlencoded");
    expect(sent.idempotencyKey).toBe("customer:u1");
    expect(sent.params).toEqual({ "metadata[user_id]": "u1" });
    // The same key again: Stripe replays, nothing new is made.
    const again = await client.post<{ id: string }>("/v1/customers", { metadata: { user_id: "u1" } }, "customer:u1");
    expect(again.id).toBe(customer.id);
    expect(stripe.customers.size).toBe(1);
  });

  it("turns a refusal into a StripeError without Stripe's free text", async () => {
    const stripe = fakeStripe();
    const client = stripeClient({ fetch: stripe.fetch, secretKey: "sk_test_fake" });
    const error = (await client.get("/v1/subscriptions/sub_missing").catch((caught: unknown) => caught)) as StripeError;
    expect(error).toBeInstanceOf(StripeError);
    expect(error.status).toBe(404);
    expect(error.code).toBe("resource_missing");
    expect(error.message).toBe("stripe 404 invalid_request_error/resource_missing");
    const wrongKey = stripeClient({ fetch: stripe.fetch, secretKey: "sk_test_wrong" });
    await expect(wrongKey.get("/v1/subscriptions/sub_missing")).rejects.toMatchObject({ status: 401 });
  });

  it("retries a network failure once for a keyed create, and gives up after two", async () => {
    const stripe = fakeStripe();
    const client = stripeClient({ fetch: stripe.fetch, secretKey: "sk_test_fake" });
    stripe.failNext("network");
    await expect(client.post("/v1/customers", {}, "k1")).resolves.toMatchObject({ object: "customer" });
    expect(stripe.requests).toHaveLength(2);
    stripe.failNext("network", "network");
    await expect(client.post("/v1/customers", {}, "k2")).rejects.toThrow("fetch failed");
  });
});
