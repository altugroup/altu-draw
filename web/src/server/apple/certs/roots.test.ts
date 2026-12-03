// SPDX-License-Identifier: AGPL-3.0-or-later

import { createHash, X509Certificate } from "node:crypto";
import { describe, expect, it } from "vitest";

import { APPLE_ROOT_CA_G3_SHA256, appleRootCertificates } from "./roots";

describe("bundled Apple root certificates", () => {
  it("is Apple Root CA - G3, byte for byte", () => {
    const roots = appleRootCertificates();
    expect(roots).toHaveLength(1);
    expect(createHash("sha256").update(roots[0]).digest("hex")).toBe(APPLE_ROOT_CA_G3_SHA256);
    const certificate = new X509Certificate(roots[0]);
    expect(certificate.subject).toContain("CN=Apple Root CA - G3");
    expect(certificate.ca).toBe(true);
    expect(certificate.verify(certificate.publicKey)).toBe(true);
    expect(new Date(certificate.validTo).getUTCFullYear()).toBe(2039);
  });
});
