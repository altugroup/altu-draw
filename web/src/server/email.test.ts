// SPDX-License-Identifier: AGPL-3.0-or-later

import { afterEach, describe, expect, it, vi } from "vitest";

import { mailConfigured, mailer, smtpOptions } from "./email";

afterEach(() => vi.unstubAllEnvs());

describe("mail", () => {
  it("is configured only with a host and a sender", () => {
    vi.stubEnv("SMTP_HOST", "");
    vi.stubEnv("MAIL_FROM", "");
    expect(mailConfigured()).toBe(false);
    vi.stubEnv("SMTP_HOST", "smtp.example.test");
    expect(mailConfigured()).toBe(false);
    vi.stubEnv("MAIL_FROM", "Altu Draw <no-reply@example.test>");
    expect(mailConfigured()).toBe(true);
  });

  it("reads the SMTP settings from the environment", () => {
    vi.stubEnv("SMTP_HOST", "smtp.example.test");
    vi.stubEnv("SMTP_PORT", "");
    vi.stubEnv("SMTP_USER", "user");
    vi.stubEnv("SMTP_PASS", "pass");
    expect(smtpOptions()).toEqual({ auth: { pass: "pass", user: "user" }, host: "smtp.example.test", port: 587, requireTLS: true, secure: false });
    vi.stubEnv("SMTP_PORT", "465");
    vi.stubEnv("SMTP_PASS", "");
    expect(smtpOptions()).toEqual({ auth: undefined, host: "smtp.example.test", port: 465, requireTLS: false, secure: true });
  });

  it("sends plain text from MAIL_FROM through the transport it is given", async () => {
    vi.stubEnv("MAIL_FROM", "Altu Draw <no-reply@example.test>");
    const sent: unknown[] = [];
    const send = mailer({ sendMail: async (message) => void sent.push(message) });
    await send({ subject: "Hej", text: "Text", to: "a@example.test" });
    expect(sent).toEqual([{ from: "Altu Draw <no-reply@example.test>", subject: "Hej", text: "Text", to: "a@example.test" }]);
  });

  it("refuses header injection and a missing sender, and hides the transport's message", async () => {
    vi.stubEnv("MAIL_FROM", "no-reply@example.test");
    const send = mailer({
      sendMail: async () => {
        throw Object.assign(new Error("550 no such user a@example.test"), { code: "EENVELOPE" });
      },
    });
    await expect(send({ subject: "x\nBcc: b@example.test", text: "", to: "a@example.test" })).rejects.toThrow("mail refused");
    await expect(send({ subject: "x", text: "", to: "a@example.test\nb@example.test" })).rejects.toThrow("mail refused");
    await expect(send({ subject: "x", text: "", to: "a@example.test" })).rejects.toThrow("mail not sent (EENVELOPE)");
    vi.stubEnv("MAIL_FROM", "");
    await expect(send({ subject: "x", text: "", to: "a@example.test" })).rejects.toThrow("MAIL_FROM is not set");
  });
});
