// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * The pure parts of the notify-accounts command (cli.ts): reading every
 * account address page by page, the sent log that makes a run resumable,
 * pacing under the mail provider's limits, and the command line. No network,
 * file or clock access here, so lib.test.ts can drive all of it.
 */

/** One user as Supabase Auth's admin API lists it (only the fields used). */
export type AuthUser = {
  email?: string | null;
  email_confirmed_at?: string | null;
  is_anonymous?: boolean;
};

/** Fetches one page (1-based) of users, `perPage` at most. */
export type FetchUsersPage = (page: number, perPage: number) => Promise<AuthUser[]>;

/** A loose check, enough to keep an empty or broken value out of a To: header. */
const ADDRESS = /^[^\s@<>",;]+@[^\s@<>",;]+\.[^\s@<>",;]+$/;

export const normalizeAddress = (address: string) => address.trim().toLowerCase();

/**
 * Every account address, lower-cased, without duplicates, in a stable order
 * (sorted, so a dry run and a later send see the same sample). Reads pages
 * until one comes back shorter than `perPage`; `maxPages` guards against an
 * API that keeps answering full pages.
 *
 * By default only addresses that were confirmed count: an address whose code
 * was never entered belongs to no one who agreed to the terms. Accounts from
 * Sign in with Apple or Google arrive confirmed.
 */
export async function listAccountAddresses(
  fetchPage: FetchUsersPage,
  options: { includeUnconfirmed?: boolean; maxPages?: number; perPage?: number } = {},
): Promise<{ addresses: string[]; skipped: number; users: number }> {
  const perPage = options.perPage ?? 1000;
  const maxPages = options.maxPages ?? 10_000;
  const found = new Set<string>();
  let users = 0;
  let skipped = 0;
  for (let page = 1; page <= maxPages; page += 1) {
    const batch = await fetchPage(page, perPage);
    users += batch.length;
    for (const user of batch) {
      const email = user.email ? normalizeAddress(user.email) : "";
      const confirmed = Boolean(user.email_confirmed_at) || options.includeUnconfirmed === true;
      if (!email || !ADDRESS.test(email) || user.is_anonymous || !confirmed) skipped += 1;
      else found.add(email);
    }
    if (batch.length < perPage) return { addresses: [...found].sort(), skipped, users };
  }
  throw new Error(`listing stopped after ${maxPages} full pages; is the API paginating?`);
}

/** Addresses from Sign in with Apple's "Hide My Email". */
export const isAppleRelay = (address: string) => /@privaterelay\.appleid\.com$/i.test(address);

// ── The sent log ────────────────────────────────────────────────────────────
// One line per message handed to the SMTP server: "<ISO time>\t<address>".
// Lines starting with "#" are comments. A rerun skips every address in it.

export function parseSentLog(text: string): Set<string> {
  const sent = new Set<string>();
  for (const raw of text.split(/\r?\n/)) {
    const line = raw.trim();
    if (!line || line.startsWith("#")) continue;
    const address = line.includes("\t") ? line.slice(line.lastIndexOf("\t") + 1) : line;
    if (address) sent.add(normalizeAddress(address));
  }
  return sent;
}

export const sentLogLine = (address: string, at: Date) => `${at.toISOString()}\t${normalizeAddress(address)}\n`;

export const sentLogHeader = (subject: string, at: Date) =>
  `# notify-accounts: ${subject.replace(/[\r\n]+/g, " ")}\n# started ${at.toISOString()}\n`;

/** The addresses still to send to, in the original order. */
export const pendingAddresses = (addresses: readonly string[], sent: ReadonlySet<string>) =>
  addresses.filter((address) => !sent.has(normalizeAddress(address)));

// ── Pacing ──────────────────────────────────────────────────────────────────

export type Clock = { now(): number; sleep(ms: number): Promise<void> };

/**
 * Spaces calls at least `intervalMs` apart, measured from the start of the
 * previous one. The first call does not wait.
 */
export function createPacer(intervalMs: number, clock: Clock) {
  let last: number | null = null;
  return async function pace(): Promise<void> {
    if (last !== null) {
      const wait = last + intervalMs - clock.now();
      if (wait > 0) await clock.sleep(wait);
    }
    last = clock.now();
  };
}

/** Whether an SMTP failure means "slow down / come back later" rather than a bad address. */
export function isTemporaryFailure(error: unknown): boolean {
  const { code, responseCode } = (error ?? {}) as { code?: unknown; responseCode?: unknown };
  if (typeof responseCode === "number") return responseCode >= 400 && responseCode < 500;
  return ["ECONNECTION", "ETIMEDOUT", "ESOCKET", "EDNS", "ECONNRESET"].includes(String(code));
}

// ── The command line ────────────────────────────────────────────────────────

export type Options = {
  bodyFile: string;
  includeUnconfirmed: boolean;
  intervalMs: number;
  log: string | null;
  max: number | null;
  replyTo: string | null;
  send: boolean;
  subject: string;
  testTo: string | null;
};

export const USAGE = `notify-accounts: email every account, one message per address.

  --subject <text>        the subject line (required)
  --body <file>           the message, plain text or Markdown, sent as text/plain (required)
  --send                  really send; without it this is a dry run (count and a sample)
  --log <file>            the sent log; required with --send; a rerun skips what it lists
  --test-to <address>     send one message to this address only (no log, no listing)
  --max <n>               stop after n messages this run (e.g. the provider's daily limit)
  --interval-ms <ms>      at least this long between two messages (default 1000)
  --reply-to <address>    Reply-To header (default: MAIL_REPLY_TO, else none)
  --include-unconfirmed   also addresses whose sign-in code was never entered

Environment: SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY (listing); SMTP_HOST,
SMTP_PORT (587), SMTP_USER, SMTP_PASS, MAIL_FROM, MAIL_REPLY_TO (sending).`;

export function parseArgs(argv: readonly string[], env: Record<string, string | undefined> = {}): Options {
  const options: Options = {
    bodyFile: "",
    includeUnconfirmed: false,
    intervalMs: 1000,
    log: null,
    max: null,
    replyTo: env.MAIL_REPLY_TO || null,
    send: false,
    subject: "",
    testTo: null,
  };
  const value = (index: number, flag: string) => {
    const next = argv[index + 1];
    if (next === undefined || next.startsWith("--")) throw new Error(`${flag} needs a value`);
    return next;
  };
  const count = (text: string, flag: string, min: number) => {
    const n = Number(text);
    if (!Number.isInteger(n) || n < min) throw new Error(`${flag} must be a whole number ≥ ${min}`);
    return n;
  };
  for (let i = 0; i < argv.length; i += 1) {
    const flag = argv[i];
    switch (flag) {
      case "--subject": options.subject = value(i++, flag); break;
      case "--body": options.bodyFile = value(i++, flag); break;
      case "--send": options.send = true; break;
      case "--log": options.log = value(i++, flag); break;
      case "--test-to": options.testTo = normalizeAddress(value(i++, flag)); break;
      case "--max": options.max = count(value(i++, flag), flag, 1); break;
      case "--interval-ms": options.intervalMs = count(value(i++, flag), flag, 0); break;
      case "--reply-to": options.replyTo = value(i++, flag); break;
      case "--include-unconfirmed": options.includeUnconfirmed = true; break;
      default: throw new Error(`unknown argument: ${flag}`);
    }
  }
  if (!options.subject.trim()) throw new Error("--subject is required");
  if (/[\r\n]/.test(options.subject)) throw new Error("--subject must be one line");
  if (!options.bodyFile) throw new Error("--body is required");
  if (options.testTo && !ADDRESS.test(options.testTo)) throw new Error("--test-to is not an email address");
  if (options.replyTo && !ADDRESS.test(normalizeAddress(options.replyTo))) throw new Error("--reply-to is not an email address");
  if (options.send && !options.testTo && !options.log) throw new Error("--send needs --log <file>");
  return options;
}

/** "a…@example.com": enough to recognise a sample without printing whole addresses. */
export const maskAddress = (address: string) => {
  const at = address.lastIndexOf("@");
  return at <= 0 ? "…" : `${address[0]}…${address.slice(at)}`;
};
