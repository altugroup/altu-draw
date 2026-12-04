// SPDX-License-Identifier: AGPL-3.0-or-later

import "server-only";

import { createPrivateKey, sign } from "node:crypto";

import { env } from "../core";

/**
 * Sign in with Apple at Apple's own REST API, used for one thing: ending the
 * sign-in when an account is deleted (Apple's rule for apps that offer Sign
 * in with Apple; technote TN3194).
 *
 * Nothing of Apple's is stored for this. At the moment of deletion the
 * client signs in with Apple once more and hands over what that gave it:
 *
 * - the web app: Apple's refresh token (or access token) of the sign-in
 *   that went through the Auth server, issued to the web's Services ID;
 * - the iPad app: the authorization code of the system's Sign in with Apple
 *   sheet, issued to the app's bundle id. It is exchanged for a refresh
 *   token here (`/auth/token`), and that is revoked.
 *
 * `/auth/revoke` must be called as the client the token was issued to, with
 * a client secret: a short-lived ES256 JWT signed with a Sign in with Apple
 * key of the developer team.
 *
 * Configured by APPLE_SIWA_TEAM_ID, APPLE_SIWA_KEY_ID, APPLE_SIWA_PRIVATE_KEY
 * and, per client, APPLE_SIWA_CLIENT_ID (the Services ID) and
 * APPLE_SIWA_BUNDLE_ID (the app; defaults to APPLE_BUNDLE_ID, the App Store
 * setting). Without the first three nothing is revoked
 * (a self-hosted copy): the account is deleted all the same.
 */

const APPLE = "https://appleid.apple.com";
/** How long a client secret made here lives. Apple allows up to six months; one call needs minutes. */
const SECRET_SECONDS = 5 * 60;
/** Longer than any token or code Apple issues; a longer value is not one. */
const MAX_TOKEN_LENGTH = 4096;

export type SiwaConfig = {
  /** The app's bundle id: the client the iPad app's codes are issued to. */
  bundleId?: string;
  keyId: string;
  /** The .p8 file's text (PKCS#8, P-256). */
  privateKey: string;
  /** The Services ID: the client the web sign-in's tokens are issued to. */
  servicesId?: string;
  teamId: string;
};

export function siwaConfigFromEnv(): SiwaConfig | null {
  const teamId = env("APPLE_SIWA_TEAM_ID");
  const keyId = env("APPLE_SIWA_KEY_ID");
  // A single-line value with literal \n is accepted, as for APPLE_PRIVATE_KEY.
  const privateKey = env("APPLE_SIWA_PRIVATE_KEY")?.replace(/\\n/g, "\n");
  if (!teamId || !keyId || !privateKey) return null;
  return { bundleId: env("APPLE_SIWA_BUNDLE_ID") ?? env("APPLE_BUNDLE_ID"), keyId, privateKey, servicesId: env("APPLE_SIWA_CLIENT_ID"), teamId };
}

const b64 = (value: string | Buffer) => Buffer.from(value).toString("base64url");

/** The client secret for one client id: `iss` the team, `sub` the client, `aud` Apple, signed ES256 with the team's key. */
export function clientSecret(config: SiwaConfig, clientId: string, nowSeconds: number): string {
  const header = b64(JSON.stringify({ alg: "ES256", kid: config.keyId, typ: "JWT" }));
  const payload = b64(JSON.stringify({ aud: APPLE, exp: nowSeconds + SECRET_SECONDS, iat: nowSeconds, iss: config.teamId, sub: clientId }));
  const input = `${header}.${payload}`;
  // JWS wants the raw r‖s signature, not DER.
  const signature = sign("sha256", Buffer.from(input), { dsaEncoding: "ieee-p1363", key: createPrivateKey(config.privateKey) });
  return `${input}.${b64(signature)}`;
}

/** What a client hands over for revocation. */
export type AppleToken =
  | { client: "native"; code: string }
  | { accessToken?: string; client: "web"; refreshToken?: string };

const tokenText = (value: unknown) => (typeof value === "string" && value !== "" && value.length <= MAX_TOKEN_LENGTH ? value : undefined);

/** Reads `{ client: "native", code }` or `{ client: "web", refresh_token | access_token }`; null for anything else. */
export function parseAppleToken(input: unknown): AppleToken | null {
  if (!input || typeof input !== "object") return null;
  const value = input as { access_token?: unknown; client?: unknown; code?: unknown; refresh_token?: unknown };
  if (value.client === "native") {
    const code = tokenText(value.code);
    return code ? { client: "native", code } : null;
  }
  if (value.client === "web") {
    const refreshToken = tokenText(value.refresh_token);
    const accessToken = tokenText(value.access_token);
    return refreshToken || accessToken ? { accessToken, client: "web", refreshToken } : null;
  }
  return null;
}

/**
 * `revoked`: Apple took the revocation. `refused`: Apple would not have the
 * token, the code or this server's credentials (a code already used, a key
 * that is wrong): trying again with the same input cannot help.
 * `not_configured`: this server has no client id for that kind of client.
 */
export type RevokeOutcome = "revoked" | "refused" | "not_configured";

async function post(fetcher: typeof fetch, path: string, form: Record<string, string>): Promise<Response> {
  const response = await fetcher(`${APPLE}${path}`, {
    body: new URLSearchParams(form).toString(),
    headers: { "content-type": "application/x-www-form-urlencoded" },
    method: "POST",
  });
  // Apple's side is failing: the caller may try again later.
  if (response.status >= 500 || response.status === 429) throw new Error(`Apple answered ${response.status}`);
  return response;
}

/**
 * Ends the Sign in with Apple grant the token belongs to. Throws when Apple
 * cannot be reached or is failing (the same call can be made again).
 */
export async function revokeAppleSignIn(config: SiwaConfig, token: AppleToken, nowSeconds: number, fetcher: typeof fetch = fetch): Promise<RevokeOutcome> {
  const clientId = token.client === "native" ? config.bundleId : config.servicesId;
  if (!clientId) return "not_configured";
  const secret = clientSecret(config, clientId, nowSeconds);

  let value: string | undefined;
  let hint: "access_token" | "refresh_token" = "refresh_token";
  if (token.client === "native") {
    // The sheet's authorization code works once, for five minutes.
    const exchanged = await post(fetcher, "/auth/token", { client_id: clientId, client_secret: secret, code: token.code, grant_type: "authorization_code" });
    if (!exchanged.ok) return "refused";
    const answer = (await exchanged.json().catch(() => ({}))) as { access_token?: unknown; refresh_token?: unknown };
    value = tokenText(answer.refresh_token);
    if (!value) {
      value = tokenText(answer.access_token);
      hint = "access_token";
    }
  } else if (token.refreshToken) {
    value = token.refreshToken;
  } else {
    value = token.accessToken;
    hint = "access_token";
  }
  if (!value) return "refused";

  const revoked = await post(fetcher, "/auth/revoke", { client_id: clientId, client_secret: secret, token: value, token_type_hint: hint });
  return revoked.ok ? "revoked" : "refused";
}
