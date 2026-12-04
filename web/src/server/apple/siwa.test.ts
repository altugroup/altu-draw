// SPDX-License-Identifier: AGPL-3.0-or-later

import { generateKeyPairSync, verify } from "node:crypto";
import { afterEach, describe, expect, it, vi } from "vitest";

import { clientSecret, parseAppleToken, revokeAppleSignIn, siwaConfigFromEnv, type SiwaConfig } from "./siwa";

const NOW = 1_800_000_000; // seconds
const { privateKey, publicKey } = generateKeyPairSync("ec", { namedCurve: "P-256" });
const PEM = privateKey.export({ format: "pem", type: "pkcs8" }) as string;
const config: SiwaConfig = { bundleId: "se.altu.draw", keyId: "KEY1234567", privateKey: PEM, servicesId: "se.altu.draw.web", teamId: "TEAM123456" };

const decode = (part: string) => JSON.parse(Buffer.from(part, "base64url").toString("utf8")) as Record<string, unknown>;

/** A stand-in for Apple: records every call and answers from a list. */
function apple(answers: { body?: unknown; status: number }[]) {
  const calls: { form: Record<string, string>; headers: Record<string, string>; method: string; url: string }[] = [];
  const fetcher = (async (url: string, init: RequestInit) => {
    calls.push({
      form: Object.fromEntries(new URLSearchParams(String(init.body))),
      headers: init.headers as Record<string, string>,
      method: String(init.method),
      url,
    });
    const answer = answers.shift() ?? { status: 500 };
    return new Response(answer.body === undefined ? "" : JSON.stringify(answer.body), { status: answer.status });
  }) as unknown as typeof fetch;
  return { calls, fetcher };
}

describe("the Sign in with Apple client secret", () => {
  it("is an ES256 JWT of the team, for the client, for Apple, good for five minutes", () => {
    const secret = clientSecret(config, "se.altu.draw.web", NOW);
    const [header, payload, signature] = secret.split(".");
    expect(decode(header)).toEqual({ alg: "ES256", kid: "KEY1234567", typ: "JWT" });
    expect(decode(payload)).toEqual({ aud: "https://appleid.apple.com", exp: NOW + 300, iat: NOW, iss: "TEAM123456", sub: "se.altu.draw.web" });
    // The signature is the raw 64-byte r‖s form and verifies with the key's public half.
    const raw = Buffer.from(signature, "base64url");
    expect(raw).toHaveLength(64);
    expect(verify("sha256", Buffer.from(`${header}.${payload}`), { dsaEncoding: "ieee-p1363", key: publicKey }, raw)).toBe(true);
    expect(secret).not.toMatch(/[+/=]/);
  });

  it("names the client it is for", () => {
    expect(decode(clientSecret(config, "se.altu.draw", NOW).split(".")[1]).sub).toBe("se.altu.draw");
  });
});

describe("the configuration", () => {
  afterEach(() => vi.unstubAllEnvs());

  it("is absent until the team, the key id and the key are set", () => {
    vi.stubEnv("APPLE_SIWA_TEAM_ID", "");
    vi.stubEnv("APPLE_SIWA_KEY_ID", "");
    vi.stubEnv("APPLE_SIWA_PRIVATE_KEY", "");
    expect(siwaConfigFromEnv()).toBeNull();
    vi.stubEnv("APPLE_SIWA_TEAM_ID", "TEAM123456");
    vi.stubEnv("APPLE_SIWA_KEY_ID", "KEY1234567");
    expect(siwaConfigFromEnv()).toBeNull();
  });

  it("reads a key written on one line with \\n, and the two client ids", () => {
    vi.stubEnv("APPLE_SIWA_TEAM_ID", "TEAM123456");
    vi.stubEnv("APPLE_SIWA_KEY_ID", "KEY1234567");
    vi.stubEnv("APPLE_SIWA_PRIVATE_KEY", PEM.trim().replace(/\n/g, "\\n"));
    vi.stubEnv("APPLE_SIWA_CLIENT_ID", "se.altu.draw.web");
    vi.stubEnv("APPLE_BUNDLE_ID", "se.altu.draw");
    const read = siwaConfigFromEnv();
    expect(read).toMatchObject({ bundleId: "se.altu.draw", keyId: "KEY1234567", servicesId: "se.altu.draw.web", teamId: "TEAM123456" });
    expect(() => clientSecret(read!, "se.altu.draw", NOW)).not.toThrow();
  });

  it("takes the app's bundle id from APPLE_SIWA_BUNDLE_ID before APPLE_BUNDLE_ID", () => {
    vi.stubEnv("APPLE_SIWA_TEAM_ID", "TEAM123456");
    vi.stubEnv("APPLE_SIWA_KEY_ID", "KEY1234567");
    vi.stubEnv("APPLE_SIWA_PRIVATE_KEY", PEM);
    vi.stubEnv("APPLE_BUNDLE_ID", "se.altu.draw");
    vi.stubEnv("APPLE_SIWA_BUNDLE_ID", "org.example.draw");
    expect(siwaConfigFromEnv()?.bundleId).toBe("org.example.draw");
  });
});

describe("what a client hands over", () => {
  it("the iPad app's code, the web's refresh or access token", () => {
    expect(parseAppleToken({ client: "native", code: "c.0.abc" })).toEqual({ client: "native", code: "c.0.abc" });
    expect(parseAppleToken({ client: "web", refresh_token: "r.1" })).toEqual({ accessToken: undefined, client: "web", refreshToken: "r.1" });
    expect(parseAppleToken({ access_token: "a.1", client: "web" })).toEqual({ accessToken: "a.1", client: "web", refreshToken: undefined });
  });

  it("nothing else", () => {
    for (const input of [null, undefined, "token", 7, {}, { client: "native" }, { client: "native", code: "" }, { client: "native", code: 5 }, { client: "web" }, { client: "android", code: "x" }, { client: "web", refresh_token: "x".repeat(4097) }]) {
      expect(parseAppleToken(input)).toBeNull();
    }
  });
});

describe("revoking at Apple", () => {
  it("the web's refresh token: one call to /auth/revoke as the Services ID", async () => {
    const { calls, fetcher } = apple([{ status: 200 }]);
    expect(await revokeAppleSignIn(config, { client: "web", refreshToken: "r.web" }, NOW, fetcher)).toBe("revoked");
    expect(calls).toHaveLength(1);
    expect(calls[0].url).toBe("https://appleid.apple.com/auth/revoke");
    expect(calls[0].method).toBe("POST");
    expect(calls[0].headers["content-type"]).toBe("application/x-www-form-urlencoded");
    expect(calls[0].form).toMatchObject({ client_id: "se.altu.draw.web", token: "r.web", token_type_hint: "refresh_token" });
    expect(decode(calls[0].form.client_secret.split(".")[1])).toMatchObject({ iss: "TEAM123456", sub: "se.altu.draw.web" });
  });

  it("the web's access token when there is no refresh token", async () => {
    const { calls, fetcher } = apple([{ status: 200 }]);
    expect(await revokeAppleSignIn(config, { accessToken: "a.web", client: "web" }, NOW, fetcher)).toBe("revoked");
    expect(calls[0].form).toMatchObject({ token: "a.web", token_type_hint: "access_token" });
  });

  it("the iPad app's code: exchanged as the bundle id, then the refresh token is revoked", async () => {
    const { calls, fetcher } = apple([{ body: { access_token: "a.native", refresh_token: "r.native" }, status: 200 }, { status: 200 }]);
    expect(await revokeAppleSignIn(config, { client: "native", code: "c.native" }, NOW, fetcher)).toBe("revoked");
    expect(calls.map((call) => call.url)).toEqual(["https://appleid.apple.com/auth/token", "https://appleid.apple.com/auth/revoke"]);
    expect(calls[0].form).toMatchObject({ client_id: "se.altu.draw", code: "c.native", grant_type: "authorization_code" });
    expect(calls[0].form.redirect_uri).toBeUndefined();
    expect(decode(calls[0].form.client_secret.split(".")[1]).sub).toBe("se.altu.draw");
    expect(calls[1].form).toMatchObject({ client_id: "se.altu.draw", token: "r.native", token_type_hint: "refresh_token" });
  });

  it("a code Apple will not take (used, expired): refused, and nothing is revoked", async () => {
    const { calls, fetcher } = apple([{ body: { error: "invalid_grant" }, status: 400 }]);
    expect(await revokeAppleSignIn(config, { client: "native", code: "used" }, NOW, fetcher)).toBe("refused");
    expect(calls).toHaveLength(1);
  });

  it("credentials Apple will not take: refused", async () => {
    const { fetcher } = apple([{ body: { error: "invalid_client" }, status: 400 }]);
    expect(await revokeAppleSignIn(config, { client: "web", refreshToken: "r.web" }, NOW, fetcher)).toBe("refused");
  });

  it("no client id for that kind of client: not configured, and Apple is not called", async () => {
    const { calls, fetcher } = apple([]);
    expect(await revokeAppleSignIn({ ...config, servicesId: undefined }, { client: "web", refreshToken: "r" }, NOW, fetcher)).toBe("not_configured");
    expect(await revokeAppleSignIn({ ...config, bundleId: undefined }, { client: "native", code: "c" }, NOW, fetcher)).toBe("not_configured");
    expect(calls).toHaveLength(0);
  });

  it("Apple failing or out of reach is an error, so the call can be made again", async () => {
    await expect(revokeAppleSignIn(config, { client: "web", refreshToken: "r" }, NOW, apple([{ status: 503 }]).fetcher)).rejects.toThrow("503");
    await expect(revokeAppleSignIn(config, { client: "native", code: "c" }, NOW, apple([{ status: 500 }]).fetcher)).rejects.toThrow("500");
    const down = (async () => {
      throw new TypeError("fetch failed");
    }) as unknown as typeof fetch;
    await expect(revokeAppleSignIn(config, { client: "web", refreshToken: "r" }, NOW, down)).rejects.toThrow("fetch failed");
  });
});
