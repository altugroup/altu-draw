// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * For tests only: a stand-in for Apple's certificate chain (root CA →
 * intermediate → leaf, EC P-256, with the two Apple extension OIDs the
 * library insists on) and JWS signed with it, so verification is exercised
 * for real without Apple's private keys.
 */

import { generateKeyPairSync, sign, type KeyObject } from "node:crypto";
import { createRequire } from "node:module";

// jsrsasign comes with Apple's library (it is what the library itself parses
// certificates with); it is not a dependency of this package, so it is
// resolved from the library's location.
const requireFromLibrary = createRequire(createRequire(import.meta.url).resolve("@apple/app-store-server-library"));
// eslint-disable-next-line @typescript-eslint/no-explicit-any
const { KJUR, KEYUTIL } = requireFromLibrary("jsrsasign") as any;

/** Marks a leaf certificate that signs App Store receipts. */
const LEAF_OID = "1.2.840.113635.100.6.11.1";
/** Marks Apple's Worldwide Developer Relations intermediate. */
const INTERMEDIATE_OID = "1.2.840.113635.100.6.2.1";

type Pair = { privateKey: KeyObject; privatePem: string; publicPem: string };

function pair(): Pair {
  const { privateKey, publicKey } = generateKeyPairSync("ec", { namedCurve: "prime256v1" });
  return {
    privateKey,
    privatePem: privateKey.export({ format: "pem", type: "pkcs8" }).toString(),
    publicPem: publicKey.export({ format: "pem", type: "spki" }).toString(),
  };
}

function certificate(options: {
  ca: boolean;
  issuer: string;
  issuerKey: Pair;
  oid?: string;
  serial: number;
  subject: string;
  subjectKey: Pair;
}): Buffer {
  const ext: unknown[] = [{ cA: options.ca, critical: true, extname: "basicConstraints" }];
  if (options.oid) ext.push({ extn: "0500", extname: options.oid });
  const built = new KJUR.asn1.x509.Certificate({
    cakey: KEYUTIL.getKey(options.issuerKey.privatePem),
    ext,
    issuer: { str: options.issuer },
    notafter: "20491231235959Z",
    notbefore: "20200101000000Z",
    serial: { int: options.serial },
    sigalg: "SHA256withECDSA",
    sbjpubkey: KEYUTIL.getKey(options.subjectKey.publicPem),
    subject: { str: options.subject },
    version: 3,
  });
  return Buffer.from(built.getEncodedHex() as string, "hex");
}

export type TestChain = {
  /** The root certificate (DER) to hand the verifier as its trust anchor. */
  root: Buffer;
  /** A compact ES256 JWS of `payload` with the chain in `x5c`. */
  sign(payload: Record<string, unknown>): string;
};

export function createTestChain(name = "Test"): TestChain {
  const rootKey = pair();
  const intermediateKey = pair();
  const leafKey = pair();
  const rootName = `/CN=${name} Root CA/O=Altu Tests`;
  const intermediateName = `/CN=${name} Intermediate/O=Altu Tests`;
  const root = certificate({ ca: true, issuer: rootName, issuerKey: rootKey, serial: 1, subject: rootName, subjectKey: rootKey });
  const intermediate = certificate({
    ca: true,
    issuer: rootName,
    issuerKey: rootKey,
    oid: INTERMEDIATE_OID,
    serial: 2,
    subject: intermediateName,
    subjectKey: intermediateKey,
  });
  const leaf = certificate({
    ca: false,
    issuer: intermediateName,
    issuerKey: intermediateKey,
    oid: LEAF_OID,
    serial: 3,
    subject: `/CN=${name} Leaf/O=Altu Tests`,
    subjectKey: leafKey,
  });
  const x5c = [leaf, intermediate, root].map((der) => der.toString("base64"));
  return {
    root,
    sign(payload) {
      const header = Buffer.from(JSON.stringify({ alg: "ES256", x5c })).toString("base64url");
      const body = Buffer.from(JSON.stringify(payload)).toString("base64url");
      const signature = sign("sha256", Buffer.from(`${header}.${body}`), { dsaEncoding: "ieee-p1363", key: leafKey.privateKey });
      return `${header}.${body}.${signature.toString("base64url")}`;
    },
  };
}

export const TEST_BUNDLE_ID = "se.altu.draw";
export const TEST_APP_ID = 6841857743;

export type TestTransaction = Record<string, unknown> & { originalTransactionId: string };

/** Builders for the documents Apple signs, with sensible defaults. */
export function appleDocuments(chain: TestChain, environment = "Production") {
  const transaction = (fields: Record<string, unknown> = {}) =>
    chain.sign({
      bundleId: TEST_BUNDLE_ID,
      environment,
      inAppOwnershipType: "PURCHASED",
      originalTransactionId: "2000000000000001",
      productId: "se.altu.draw.plus.monthly",
      signedDate: Date.now(),
      transactionId: "2000000000000001",
      type: "Auto-Renewable Subscription",
      ...fields,
    });
  const renewal = (fields: Record<string, unknown> = {}) =>
    chain.sign({
      autoRenewProductId: "se.altu.draw.plus.monthly",
      autoRenewStatus: 1,
      environment,
      originalTransactionId: "2000000000000001",
      productId: "se.altu.draw.plus.monthly",
      signedDate: Date.now(),
      ...fields,
    });
  const notification = (
    fields: { notificationType: string; notificationUUID?: string; signedDate?: number; subtype?: string },
    data: { bundleId?: string; renewal?: Record<string, unknown> | null; transaction?: Record<string, unknown> | null } = {}
  ) =>
    chain.sign({
      data: {
        appAppleId: TEST_APP_ID,
        bundleId: data.bundleId ?? TEST_BUNDLE_ID,
        environment,
        ...(data.transaction === null ? {} : { signedTransactionInfo: transaction(data.transaction ?? {}) }),
        ...(data.renewal === null ? {} : { signedRenewalInfo: renewal(data.renewal ?? {}) }),
      },
      ...fields,
      notificationUUID: fields.notificationUUID ?? crypto.randomUUID(),
      signedDate: fields.signedDate ?? Date.now(),
      version: "2.0",
    });
  return { notification, renewal, transaction };
}
