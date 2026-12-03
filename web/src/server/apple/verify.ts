// SPDX-License-Identifier: AGPL-3.0-or-later

import "server-only";

import {
  Environment,
  SignedDataVerifier,
  VerificationException,
  VerificationStatus,
  type JWSRenewalInfoDecodedPayload,
  type JWSTransactionDecodedPayload,
  type ResponseBodyV2DecodedPayload,
} from "@apple/app-store-server-library";

import { env } from "../core";
import { appleRootCertificates } from "./certs/roots";

/**
 * Checks what the App Store signs: a notification, a transaction, renewal
 * info. Each is a JWS whose certificate chain must end in one of Apple's
 * roots (Apple's own library does the chain, signature, bundle id and
 * environment checks). Nothing is trusted before it passes here.
 */

export type AppleSettings = {
  /** The App Apple ID (a number); Apple's library requires it for Production. */
  appAppleId?: number;
  bundleId: string;
  /** The environments this deployment accepts, e.g. [Production] or [Production, Sandbox]. */
  environments: Environment[];
  /** Check certificate revocation (OCSP) and expiry against the clock. */
  onlineChecks: boolean;
  /** DER root certificates. Empty = nothing verifies (fail closed). */
  roots: Buffer[];
};

/** Why signed data was refused. */
export type RejectionReason =
  /** Not signed by Apple, tampered with, or malformed. */
  | "invalid"
  /** Signed by Apple, but for another app or an environment this deployment does not accept. */
  | "mismatch"
  /** Could not be checked right now (the revocation check failed to answer). Try again. */
  | "retryable";

export class AppleRejected extends Error {
  constructor(
    readonly reason: RejectionReason,
    detail = ""
  ) {
    super(`App Store signed data refused: ${reason}${detail ? ` (${detail})` : ""}`);
    this.name = "AppleRejected";
  }
}

export type VerifiedNotification = {
  payload: ResponseBodyV2DecodedPayload;
  /** From `data.signedRenewalInfo`, verified. */
  renewal?: JWSRenewalInfoDecodedPayload;
  /** From `data.signedTransactionInfo`, verified. */
  transaction?: JWSTransactionDecodedPayload;
};

export type AppleVerifier = {
  notification(signedPayload: string): Promise<VerifiedNotification>;
  renewalInfo(signedRenewalInfo: string): Promise<JWSRenewalInfoDecodedPayload>;
  transaction(signedTransaction: string): Promise<JWSTransactionDecodedPayload>;
};

const ENVIRONMENTS: Record<string, Environment> = {
  localtesting: Environment.LOCAL_TESTING,
  production: Environment.PRODUCTION,
  sandbox: Environment.SANDBOX,
  xcode: Environment.XCODE,
};

/** Environments Apple's library does NOT verify signatures for: development only. */
const UNSIGNED = new Set<Environment>([Environment.XCODE, Environment.LOCAL_TESTING]);

/**
 * The Apple settings of this deployment, or null when they are absent or
 * unusable (the routes then answer 404).
 *
 * `APPLE_ENVIRONMENT` is `Production` or `Sandbox`; a comma-separated list
 * (`Production,Sandbox`) accepts both on one deployment. `Xcode` and
 * `LocalTesting` are accepted only outside a production build, because data
 * from those environments is not signed by Apple.
 */
export function appleSettingsFromEnv(): AppleSettings | null {
  const bundleId = env("APPLE_BUNDLE_ID");
  const wanted = env("APPLE_ENVIRONMENT");
  if (!bundleId || !wanted) return null;
  const environments: Environment[] = [];
  for (const name of wanted.split(",")) {
    const environment = ENVIRONMENTS[name.trim().toLowerCase()];
    if (!environment) return null;
    if (UNSIGNED.has(environment) && process.env.NODE_ENV === "production") continue;
    if (!environments.includes(environment)) environments.push(environment);
  }
  if (environments.length === 0) return null;
  const appId = env("APPLE_APP_ID");
  const appAppleId = appId && /^\d+$/.test(appId.trim()) ? Number(appId.trim()) : undefined;
  if (environments.includes(Environment.PRODUCTION) && appAppleId === undefined) return null;
  const online = (env("APPLE_ONLINE_CHECKS") ?? "on").trim().toLowerCase();
  return {
    appAppleId,
    bundleId,
    environments,
    onlineChecks: !["0", "false", "off", "no"].includes(online),
    roots: appleRootCertificates(),
  };
}

/** The payload of a JWS, NOT verified: only used to pick which environment's rules to verify it under. */
function peek(jws: string): Record<string, unknown> {
  try {
    const parsed: unknown = JSON.parse(Buffer.from(jws.split(".")[1] ?? "", "base64url").toString("utf8"));
    return parsed && typeof parsed === "object" ? (parsed as Record<string, unknown>) : {};
  } catch {
    return {};
  }
}

const environmentOf = (value: unknown): string | undefined => {
  if (!value || typeof value !== "object") return undefined;
  const found = (value as { environment?: unknown }).environment;
  return typeof found === "string" ? found : undefined;
};

function rejection(error: unknown): AppleRejected {
  if (error instanceof AppleRejected) return error;
  if (error instanceof VerificationException) {
    const detail = VerificationStatus[error.status] ?? String(error.status);
    if (error.status === VerificationStatus.RETRYABLE_VERIFICATION_FAILURE) return new AppleRejected("retryable", detail);
    if (
      error.status === VerificationStatus.INVALID_APP_IDENTIFIER ||
      error.status === VerificationStatus.INVALID_ENVIRONMENT
    ) {
      return new AppleRejected("mismatch", detail);
    }
    return new AppleRejected("invalid", detail);
  }
  return new AppleRejected("invalid", "unexpected");
}

export function createAppleVerifier(settings: AppleSettings): AppleVerifier {
  const verifiers = new Map<string, SignedDataVerifier>();

  /** The library verifier for the environment a JWS says it is from. */
  const pick = (claimed: string | undefined): SignedDataVerifier => {
    const environment = settings.environments.find((candidate) => candidate === claimed) ?? (claimed === undefined ? settings.environments[0] : undefined);
    if (!environment) throw new AppleRejected("mismatch", "environment");
    if (settings.roots.length === 0 && !UNSIGNED.has(environment)) {
      throw new AppleRejected("invalid", "no root certificate bundled");
    }
    let verifier = verifiers.get(environment);
    if (!verifier) {
      verifier = new SignedDataVerifier(settings.roots, settings.onlineChecks, environment, settings.bundleId, settings.appAppleId);
      verifiers.set(environment, verifier);
    }
    return verifier;
  };

  const guarded = async <T>(run: () => Promise<T>): Promise<T> => {
    try {
      return await run();
    } catch (error) {
      throw rejection(error);
    }
  };

  const transaction = (jws: string) =>
    guarded(async () => {
      if (typeof jws !== "string" || jws.split(".").length !== 3) throw new AppleRejected("invalid", "not a JWS");
      return pick(environmentOf(peek(jws))).verifyAndDecodeTransaction(jws);
    });

  const renewalInfo = (jws: string) =>
    guarded(async () => {
      if (typeof jws !== "string" || jws.split(".").length !== 3) throw new AppleRejected("invalid", "not a JWS");
      return pick(environmentOf(peek(jws))).verifyAndDecodeRenewalInfo(jws);
    });

  const notification = (signedPayload: string) =>
    guarded(async () => {
      if (typeof signedPayload !== "string" || signedPayload.split(".").length !== 3) {
        throw new AppleRejected("invalid", "not a JWS");
      }
      const claimed = peek(signedPayload);
      const verifier = pick(
        environmentOf(claimed.data) ?? environmentOf(claimed.summary) ?? environmentOf(claimed.appData)
      );
      const payload = await verifier.verifyAndDecodeNotification(signedPayload);
      const result: VerifiedNotification = { payload };
      // The inner documents are signed separately; a notification is only as
      // good as the parts acted on, so each is verified too. One that is for
      // another app or environment than its envelope is a forgery, not a mismatch.
      try {
        if (payload.data?.signedTransactionInfo) {
          result.transaction = await verifier.verifyAndDecodeTransaction(payload.data.signedTransactionInfo);
        }
        if (payload.data?.signedRenewalInfo) {
          result.renewal = await verifier.verifyAndDecodeRenewalInfo(payload.data.signedRenewalInfo);
        }
      } catch (error) {
        const inner = rejection(error);
        throw inner.reason === "mismatch" ? new AppleRejected("invalid", "inner document does not match its envelope") : inner;
      }
      return result;
    });

  return { notification, renewalInfo, transaction };
}

let cached: { key: string; verifier: AppleVerifier } | null = null;

/** The verifier for this deployment's environment variables, or null when Apple billing is not configured. */
export function appleVerifierFromEnv(): AppleVerifier | null {
  const settings = appleSettingsFromEnv();
  if (!settings) return null;
  const key = JSON.stringify([settings.bundleId, settings.appAppleId, settings.environments, settings.onlineChecks]);
  if (cached?.key !== key) cached = { key, verifier: createAppleVerifier(settings) };
  return cached.verifier;
}
