// SPDX-License-Identifier: AGPL-3.0-or-later

import { createHmac } from "node:crypto";
import { describe, expect, it } from "vitest";

import { signStripePayload, verifyStripeSignature } from "./signature";

const SECRET = "whsec_fake";
const NOW = Date.parse("2026-12-02T12:00:00Z");
const BODY = '{"id":"evt_1","type":"invoice.paid"}';
const mac = (secret: string, t: number, body: string) => createHmac("sha256", secret).update(`${t}.${body}`).digest("hex");
const T = NOW / 1000;

describe("Stripe webhook signature", () => {
  it("accepts a valid signature", () => {
    expect(verifyStripeSignature(BODY, `t=${T},v1=${mac(SECRET, T, BODY)}`, SECRET, NOW)).toBe(true);
    expect(verifyStripeSignature(BODY, signStripePayload(BODY, SECRET, NOW), SECRET, NOW)).toBe(true);
  });

  it("refuses a signature made with another secret", () => {
    expect(verifyStripeSignature(BODY, `t=${T},v1=${mac("whsec_other", T, BODY)}`, SECRET, NOW)).toBe(false);
  });

  it("refuses a tampered body", () => {
    expect(verifyStripeSignature(BODY.replace("evt_1", "evt_2"), `t=${T},v1=${mac(SECRET, T, BODY)}`, SECRET, NOW)).toBe(false);
  });

  it("refuses a tampered timestamp", () => {
    expect(verifyStripeSignature(BODY, `t=${T + 1},v1=${mac(SECRET, T, BODY)}`, SECRET, NOW)).toBe(false);
  });

  it("refuses a stale timestamp, and accepts one just inside the five minutes", () => {
    const old = T - 301;
    expect(verifyStripeSignature(BODY, `t=${old},v1=${mac(SECRET, old, BODY)}`, SECRET, NOW)).toBe(false);
    const recent = T - 299;
    expect(verifyStripeSignature(BODY, `t=${recent},v1=${mac(SECRET, recent, BODY)}`, SECRET, NOW)).toBe(true);
    const future = T + 301;
    expect(verifyStripeSignature(BODY, `t=${future},v1=${mac(SECRET, future, BODY)}`, SECRET, NOW)).toBe(false);
  });

  it("accepts when any of several v1 values matches (a secret being rolled), and ignores v0", () => {
    const good = mac(SECRET, T, BODY);
    const other = mac("whsec_old", T, BODY);
    expect(verifyStripeSignature(BODY, `t=${T},v1=${other},v1=${good},v0=abc`, SECRET, NOW)).toBe(true);
    expect(verifyStripeSignature(BODY, `t=${T},v1=${good},v1=${other}`, SECRET, NOW)).toBe(true);
    expect(verifyStripeSignature(BODY, `t=${T},v1=${other},v1=${other}`, SECRET, NOW)).toBe(false);
    expect(verifyStripeSignature(BODY, `t=${T},v0=${good}`, SECRET, NOW)).toBe(false);
  });

  it("refuses malformed headers", () => {
    const good = mac(SECRET, T, BODY);
    for (const header of [null, undefined, "", "garbage", `v1=${good}`, `t=${T}`, `t=abc,v1=${good}`, `t=,v1=${good}`, `t=${T},v1=`, `t=${T};v1=${good}`, `t=${T},v1=${good.slice(0, 10)}`, `t=${T},v1=${good}00`]) {
      expect(verifyStripeSignature(BODY, header, SECRET, NOW), String(header)).toBe(false);
    }
    expect(verifyStripeSignature(BODY, `t=${T},v1=${good}`, "", NOW)).toBe(false);
  });
});
