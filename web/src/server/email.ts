// SPDX-License-Identifier: AGPL-3.0-or-later

import "server-only";

import nodemailer from "nodemailer";

import { configured, env } from "./core";

/**
 * Plain-text mail over SMTP, for the two messages the server itself sends
 * (the withdrawal receipt and the yearly renewal reminder). Configured by
 * `SMTP_HOST`, `SMTP_PORT` (default 587; 465 means implicit TLS),
 * `SMTP_USER`, `SMTP_PASS` and `MAIL_FROM`.
 *
 * Addresses are used to send and are neither stored nor logged here.
 */

export type Mail = { subject: string; text: string; to: string };

/** Sends one message; rejects when it could not be handed to the mail server. */
export type Mailer = (mail: Mail) => Promise<void>;

/** The part of a nodemailer transport that is used (so a test can stand in for it). */
export type MailTransport = {
  sendMail(message: { from: string; subject: string; text: string; to: string }): Promise<unknown>;
};

/** Whether mail can be sent on this deployment. */
export const mailConfigured = () => configured("SMTP_HOST", "MAIL_FROM");

/** The SMTP settings, read from the environment. */
export function smtpOptions() {
  const port = Number(env("SMTP_PORT") ?? "587");
  const user = env("SMTP_USER");
  const pass = env("SMTP_PASS");
  return {
    auth: user && pass ? { pass, user } : undefined,
    host: env("SMTP_HOST"),
    port,
    // 465 is TLS from the first byte; other ports upgrade with STARTTLS, which is then required.
    requireTLS: port !== 465 && env("SMTP_HOST") !== "127.0.0.1" && env("SMTP_HOST") !== "localhost",
    secure: port === 465,
  };
}

/**
 * A sender. Without a transport, one is opened from the environment on first
 * use (so a deployment without SMTP only fails when it actually sends).
 */
export function mailer(transport?: MailTransport): Mailer {
  let live = transport;
  return async ({ subject, text, to }) => {
    const from = env("MAIL_FROM");
    if (!from) throw new Error("MAIL_FROM is not set");
    if (!to || /[\r\n]/.test(to) || /[\r\n]/.test(subject)) throw new Error("mail refused: bad recipient or subject");
    if (!live) {
      if (!env("SMTP_HOST")) throw new Error("SMTP_HOST is not set");
      live = nodemailer.createTransport(smtpOptions());
    }
    try {
      await live.sendMail({ from, subject, text, to });
    } catch (error) {
      // The transport's own message can quote the recipient; keep only its code.
      const code = (error as { code?: unknown; responseCode?: unknown }) ?? {};
      throw new Error(`mail not sent (${String(code.code ?? code.responseCode ?? "error")})`);
    }
  };
}
