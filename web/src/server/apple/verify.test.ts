// SPDX-License-Identifier: AGPL-3.0-or-later

import { Environment } from "@apple/app-store-server-library";
import { afterEach, describe, expect, it, vi } from "vitest";

import { appleDocuments, createTestChain, TEST_APP_ID, TEST_BUNDLE_ID } from "./test-chain";
import { AppleRejected, appleSettingsFromEnv, createAppleVerifier, type AppleSettings } from "./verify";

const chain = createTestChain();
const documents = appleDocuments(chain);

const settings = (overrides: Partial<AppleSettings> = {}): AppleSettings => ({
  appAppleId: TEST_APP_ID,
  bundleId: TEST_BUNDLE_ID,
  environments: [Environment.PRODUCTION],
  onlineChecks: false,
  roots: [chain.root],
  ...overrides,
});

const reasonOf = async (run: Promise<unknown>): Promise<string> => {
  try {
    await run;
  } catch (error) {
    return error instanceof AppleRejected ? error.reason : `unexpected: ${String(error)}`;
  }
  return "accepted";
};

describe("App Store JWS verification", () => {
  it("accepts a notification signed by a chain that ends in the trusted root, with its inner documents", async () => {
    const verifier = createAppleVerifier(settings());
    const verified = await verifier.notification(
      documents.notification({ notificationType: "SUBSCRIBED", subtype: "INITIAL_BUY" }, { transaction: { expiresDate: 1_900_000_000_000 } })
    );
    expect(verified.payload.notificationType).toBe("SUBSCRIBED");
    expect(verified.transaction?.originalTransactionId).toBe("2000000000000001");
    expect(verified.transaction?.expiresDate).toBe(1_900_000_000_000);
    expect(verified.renewal?.autoRenewStatus).toBe(1);
  });

  it("accepts a transaction and renewal info on their own", async () => {
    const verifier = createAppleVerifier(settings());
    expect((await verifier.transaction(documents.transaction())).productId).toBe("se.altu.draw.plus.monthly");
    expect((await verifier.renewalInfo(documents.renewal())).autoRenewStatus).toBe(1);
  });

  it("rejects a chain that ends in another root", async () => {
    const other = appleDocuments(createTestChain("Other"));
    const verifier = createAppleVerifier(settings());
    expect(await reasonOf(verifier.notification(other.notification({ notificationType: "DID_RENEW" })))).toBe("invalid");
    expect(await reasonOf(verifier.transaction(other.transaction()))).toBe("invalid");
  });

  it("rejects a payload changed after signing", async () => {
    const verifier = createAppleVerifier(settings());
    const [header, , signature] = documents.transaction({ expiresDate: 1 }).split(".");
    const forged = Buffer.from(
      JSON.stringify({ bundleId: TEST_BUNDLE_ID, environment: "Production", expiresDate: 9_999_999_999_999, originalTransactionId: "1", signedDate: Date.now() })
    ).toString("base64url");
    expect(await reasonOf(verifier.transaction(`${header}.${forged}.${signature}`))).toBe("invalid");
  });

  it("rejects a notification whose inner transaction was swapped for one from another signer", async () => {
    const verifier = createAppleVerifier(settings());
    const foreign = appleDocuments(createTestChain("Other")).transaction();
    const envelope = chain.sign({
      data: { appAppleId: TEST_APP_ID, bundleId: TEST_BUNDLE_ID, environment: "Production", signedTransactionInfo: foreign },
      notificationType: "SUBSCRIBED",
      notificationUUID: "n-1",
      signedDate: Date.now(),
    });
    expect(await reasonOf(verifier.notification(envelope))).toBe("invalid");
  });

  it("rejects unsigned and malformed input", async () => {
    const verifier = createAppleVerifier(settings());
    const unsigned = `${Buffer.from('{"alg":"none"}').toString("base64url")}.${Buffer.from('{"environment":"Production"}').toString("base64url")}.`;
    expect(await reasonOf(verifier.transaction(unsigned))).toBe("invalid");
    expect(await reasonOf(verifier.transaction("not a jws"))).toBe("invalid");
    expect(await reasonOf(verifier.notification(""))).toBe("invalid");
  });

  it("refuses another app's bundle id as a mismatch", async () => {
    const verifier = createAppleVerifier(settings());
    expect(await reasonOf(verifier.notification(documents.notification({ notificationType: "DID_RENEW" }, { bundleId: "com.example.other" })))).toBe("mismatch");
    expect(await reasonOf(verifier.transaction(documents.transaction({ bundleId: "com.example.other" })))).toBe("mismatch");
  });

  it("refuses an environment this deployment does not accept as a mismatch", async () => {
    const sandbox = appleDocuments(chain, "Sandbox");
    const verifier = createAppleVerifier(settings());
    expect(await reasonOf(verifier.notification(sandbox.notification({ notificationType: "DID_RENEW" })))).toBe("mismatch");
    expect(await reasonOf(verifier.transaction(sandbox.transaction()))).toBe("mismatch");
    expect(await reasonOf(verifier.renewalInfo(sandbox.renewal()))).toBe("mismatch");
  });

  it("accepts both environments when both are listed", async () => {
    const verifier = createAppleVerifier(settings({ environments: [Environment.PRODUCTION, Environment.SANDBOX] }));
    expect((await verifier.transaction(appleDocuments(chain, "Sandbox").transaction())).environment).toBe("Sandbox");
    expect((await verifier.transaction(documents.transaction())).environment).toBe("Production");
  });

  it("fails closed when no root certificate is bundled", async () => {
    const verifier = createAppleVerifier(settings({ roots: [] }));
    expect(await reasonOf(verifier.transaction(documents.transaction()))).toBe("invalid");
  });
});

describe("Apple settings from the environment", () => {
  afterEach(() => vi.unstubAllEnvs());

  const stub = (values: Record<string, string>) => {
    for (const name of ["APPLE_BUNDLE_ID", "APPLE_APP_ID", "APPLE_ENVIRONMENT", "APPLE_ONLINE_CHECKS"]) vi.stubEnv(name, values[name] ?? "");
  };

  it("is absent without a bundle id or environment, or with an unknown environment", () => {
    stub({});
    expect(appleSettingsFromEnv()).toBeNull();
    stub({ APPLE_BUNDLE_ID: TEST_BUNDLE_ID, APPLE_ENVIRONMENT: "Staging" });
    expect(appleSettingsFromEnv()).toBeNull();
  });

  it("needs the App Apple ID for Production but not for Sandbox", () => {
    stub({ APPLE_BUNDLE_ID: TEST_BUNDLE_ID, APPLE_ENVIRONMENT: "Production" });
    expect(appleSettingsFromEnv()).toBeNull();
    stub({ APPLE_APP_ID: "6841857743", APPLE_BUNDLE_ID: TEST_BUNDLE_ID, APPLE_ENVIRONMENT: "Production" });
    expect(appleSettingsFromEnv()).toMatchObject({ appAppleId: 6841857743, environments: ["Production"], onlineChecks: true });
    stub({ APPLE_BUNDLE_ID: TEST_BUNDLE_ID, APPLE_ENVIRONMENT: "sandbox", APPLE_ONLINE_CHECKS: "off" });
    expect(appleSettingsFromEnv()).toMatchObject({ environments: ["Sandbox"], onlineChecks: false });
  });

  it("accepts a list, and bundles Apple's real root", () => {
    stub({ APPLE_APP_ID: "6841857743", APPLE_BUNDLE_ID: TEST_BUNDLE_ID, APPLE_ENVIRONMENT: "Production, Sandbox" });
    const found = appleSettingsFromEnv();
    expect(found?.environments).toEqual(["Production", "Sandbox"]);
    expect(found?.roots).toHaveLength(1);
  });

  it("never accepts the unsigned Xcode environments in a production build", () => {
    stub({ APPLE_BUNDLE_ID: TEST_BUNDLE_ID, APPLE_ENVIRONMENT: "Xcode" });
    vi.stubEnv("NODE_ENV", "production");
    expect(appleSettingsFromEnv()).toBeNull();
    vi.stubEnv("NODE_ENV", "development");
    expect(appleSettingsFromEnv()?.environments).toEqual(["Xcode"]);
  });
});
