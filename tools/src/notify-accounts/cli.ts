// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * Emails every account, for notices the terms promise by email (a material
 * change to the legal texts: 30 days ahead for the terms). One message per
 * address, never CC/BCC; paced; resumable. docs/SMTP.md §8 is the runbook.
 *
 *   pnpm --filter @altu-canvas/tools run notify-accounts \
 *     --subject "Changes to the Altu Draw terms" --body notice.txt            # dry run
 *   ... --test-to you@altu.se                                                  # one real test message
 *   ... --send --log ~/notices/2027-01-terms.sent.log --max 280                # really send
 *
 * Addresses come from Supabase Auth's admin API (SUPABASE_URL,
 * SUPABASE_SERVICE_ROLE_KEY), mail goes out over SMTP with the web server's
 * variables (SMTP_HOST, SMTP_PORT, SMTP_USER, SMTP_PASS, MAIL_FROM). The
 * sent log holds addresses: keep it off the repo, and keep it as the record
 * of when each notice was sent.
 */

import { appendFileSync, existsSync, readFileSync } from "node:fs";
import { createRequire } from "node:module";
import { resolve } from "node:path";

import {
  createPacer,
  isAppleRelay,
  isTemporaryFailure,
  listAccountAddresses,
  maskAddress,
  parseArgs,
  parseSentLog,
  pendingAddresses,
  sentLogHeader,
  sentLogLine,
  USAGE,
  type AuthUser,
  type Options,
} from "./lib.ts";

type Transport = {
  sendMail(message: { from: string; replyTo?: string; subject: string; text: string; to: string }): Promise<unknown>;
  close(): void;
};

let options: Options;
try {
  options = parseArgs(process.argv.slice(2), process.env);
} catch (error) {
  console.error(`${(error as Error).message}\n\n${USAGE}`);
  process.exit(2);
}

const text = readFileSync(resolve(process.cwd(), options.bodyFile), "utf8").replace(/\r\n/g, "\n");
if (!text.trim()) {
  console.error("notify-accounts: the body file is empty.");
  process.exit(2);
}

function need(name: string): string {
  const value = process.env[name];
  if (!value) {
    console.error(`notify-accounts: set ${name}.`);
    process.exit(2);
  }
  return value;
}

/** One page of GET /auth/v1/admin/users (what supabase-js's auth.admin.listUsers calls). */
async function fetchUsersPage(page: number, perPage: number): Promise<AuthUser[]> {
  const base = need("SUPABASE_URL").replace(/\/+$/, "");
  const key = need("SUPABASE_SERVICE_ROLE_KEY");
  const response = await fetch(`${base}/auth/v1/admin/users?page=${page}&per_page=${perPage}`, {
    headers: { apikey: key, authorization: `Bearer ${key}` },
  });
  if (!response.ok) throw new Error(`listing users failed: HTTP ${response.status}`);
  const body = (await response.json()) as { users?: AuthUser[] };
  if (!Array.isArray(body.users)) throw new Error("listing users failed: unexpected answer");
  return body.users;
}

/**
 * nodemailer, from the web package that already depends on it (and whose
 * src/server/email.ts uses the same settings), so the tools package needs no
 * second copy.
 */
function openTransport(): { from: string; transport: Transport } {
  const from = need("MAIL_FROM");
  const host = need("SMTP_HOST");
  const port = Number(process.env.SMTP_PORT ?? "587");
  const user = process.env.SMTP_USER;
  const pass = process.env.SMTP_PASS;
  const local = host === "127.0.0.1" || host === "localhost";
  const nodemailer = createRequire(new URL("../../../web/package.json", import.meta.url))("nodemailer") as {
    createTransport(options: object): Transport;
  };
  const transport = nodemailer.createTransport({
    auth: user && pass ? { pass, user } : undefined,
    host,
    port,
    // 465 is TLS from the first byte; other ports must upgrade with STARTTLS.
    requireTLS: port !== 465 && !local,
    secure: port === 465,
  });
  return { from, transport };
}

const message = (to: string) => ({ subject: options.subject, text, to, ...(options.replyTo ? { replyTo: options.replyTo } : {}) });

if (options.testTo) {
  const { from, transport } = openTransport();
  await transport.sendMail({ ...message(options.testTo), from });
  transport.close();
  console.log(`notify-accounts: test message sent to ${options.testTo}.`);
  process.exit(0);
}

const { addresses, skipped, users } = await listAccountAddresses(fetchUsersPage, { includeUnconfirmed: options.includeUnconfirmed });
const sent = options.log && existsSync(options.log) ? parseSentLog(readFileSync(options.log, "utf8")) : new Set<string>();
const todo = pendingAddresses(addresses, sent);
const relay = addresses.filter(isAppleRelay).length;

console.log(
  [
    `users listed:        ${users}`,
    `skipped:             ${skipped} (no address, unconfirmed or anonymous)`,
    `addresses:           ${addresses.length} (${relay} Apple relay; they need altu.se registered with Apple, docs/SMTP.md §7)`,
    `already in the log:  ${addresses.length - todo.length}`,
    `to send now:         ${options.max === null ? todo.length : Math.min(todo.length, options.max)}${options.max !== null && todo.length > options.max ? ` of ${todo.length} (--max)` : ""}`,
    `sample:              ${todo.slice(0, 5).map(maskAddress).join(", ") || "-"}`,
    `subject:             ${options.subject}`,
  ].join("\n"),
);

if (!options.send) {
  console.log("\nDry run: nothing was sent. Add --send --log <file> to send.");
  process.exit(0);
}

const { from, transport } = openTransport();
const pace = createPacer(options.intervalMs, { now: () => Date.now(), sleep: (ms) => new Promise((done) => setTimeout(done, ms)) });
const batch = options.max === null ? todo : todo.slice(0, options.max);
if (options.log && !existsSync(options.log)) appendFileSync(options.log, sentLogHeader(options.subject, new Date()), { mode: 0o600 });

let delivered = 0;
let failed = 0;
for (const to of batch) {
  await pace();
  try {
    await transport.sendMail({ ...message(to), from });
    // Written straight after each message, so a crash loses at most this line.
    appendFileSync(options.log!, sentLogLine(to, new Date()));
    delivered += 1;
  } catch (error) {
    const { code, responseCode } = (error ?? {}) as { code?: unknown; responseCode?: unknown };
    console.error(`not sent to ${maskAddress(to)}: ${String(responseCode ?? code ?? "error")}`);
    failed += 1;
    // A provider limit or a lost connection: stop here, run again later to resume.
    if (isTemporaryFailure(error)) {
      console.error("notify-accounts: temporary failure; stopping. Run the same command again to resume.");
      break;
    }
  }
  if (delivered % 50 === 0 && delivered > 0) console.log(`… ${delivered} sent`);
}
transport.close();
console.log(`notify-accounts: ${delivered} sent, ${failed} failed, ${todo.length - delivered} still to send.`);
process.exit(failed > 0 ? 1 : 0);
