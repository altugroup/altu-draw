// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * Shared pieces of the browser checks: the browser, accounts on the local
 * Supabase stack, and reading the board the app has stored.
 *
 * Tests only. Accounts are made with the stack's service-role key (read from
 * `supabase status`, or SUPABASE_SERVICE_ROLE_KEY); the key never reaches the
 * page — only the session it produced does, as supabase-js keeps it.
 */

import { execFileSync } from "node:child_process";
import { randomUUID } from "node:crypto";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright-core";

export const BASE = process.env.CANVAS_BASE ?? "http://localhost:3010";
const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), "../..");

/** Where supabase-js keeps the session (web/src/app/_lib/store/supabase.ts). */
const AUTH_STORAGE_KEY = "altu-draw-auth";

export const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

let stack = null;
/** The local stack's addresses and keys. */
export function stackEnv() {
  if (stack) return stack;
  const env = {};
  if (process.env.SUPABASE_URL && process.env.SUPABASE_SERVICE_ROLE_KEY && process.env.SUPABASE_ANON_KEY) {
    env.API_URL = process.env.SUPABASE_URL;
    env.SERVICE_ROLE_KEY = process.env.SUPABASE_SERVICE_ROLE_KEY;
    env.ANON_KEY = process.env.SUPABASE_ANON_KEY;
    env.MAILPIT_URL = process.env.MAILPIT_URL ?? "http://127.0.0.1:44324";
  } else {
    const out = execFileSync("pnpm", ["exec", "supabase", "status", "-o", "env"], { cwd: ROOT, encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] });
    for (const line of out.split("\n")) {
      const match = /^([A-Z_]+)="?(.*?)"?$/.exec(line.trim());
      if (match) env[match[1]] = match[2];
    }
  }
  if (!env.API_URL || !env.SERVICE_ROLE_KEY) throw new Error("the local Supabase stack is not running (pnpm db:start)");
  stack = env;
  return env;
}

async function api(path, { body, key, method = "POST", token } = {}) {
  const env = stackEnv();
  const response = await fetch(env.API_URL + path, {
    body: body === undefined ? undefined : JSON.stringify(body),
    headers: { apikey: key ?? env.ANON_KEY, authorization: `Bearer ${token ?? key ?? env.ANON_KEY}`, "content-type": "application/json" },
    method,
  });
  const text = await response.text();
  let json = null;
  try {
    json = text ? JSON.parse(text) : null;
  } catch {}
  return { json, status: response.status };
}

function userOf(id, email, password) {
  const env = stackEnv();
  const user = {
    email,
    id,
    /** REST as this user (path + options). */
    async rest(path, options = {}) {
      const session = await user.session();
      return api(path, { method: "GET", ...options, token: session.access_token });
    },
    /** REST with the service role (reads past row-level security; tests only). */
    admin: (path, options = {}) => api(path, { method: "GET", ...options, key: env.SERVICE_ROLE_KEY }),
    /** A fresh session (each browser context, like each device, has its own). */
    async session() {
      const signedIn = await api("/auth/v1/token?grant_type=password", { body: { email: user.email, password } });
      if (signedIn.status !== 200) throw new Error(`could not sign ${user.email} in: ${signedIn.status}`);
      return signedIn.json;
    },
    remove: () => api(`/auth/v1/admin/users/${id}`, { key: env.SERVICE_ROLE_KEY, method: "DELETE" }),
  };
  return user;
}

/** A new account. */
export async function newUser(label = "user") {
  const env = stackEnv();
  const email = `${label}-${randomUUID().slice(0, 8)}@e2e.test`;
  const password = randomUUID();
  const created = await api("/auth/v1/admin/users", { body: { email, email_confirm: true, password }, key: env.SERVICE_ROLE_KEY });
  if (created.status !== 200) throw new Error(`could not create ${email}: ${created.status} ${JSON.stringify(created.json)}`);
  return userOf(created.json.id, email, password);
}

/** An account that signed itself up in the app (by emailed code), for more "devices". */
export async function existingUser(id, email) {
  const env = stackEnv();
  const password = randomUUID();
  const updated = await api(`/auth/v1/admin/users/${id}`, { body: { password }, key: env.SERVICE_ROLE_KEY, method: "PUT" });
  if (updated.status !== 200) throw new Error(`could not set a password for ${email}: ${updated.status}`);
  return userOf(id, email, password);
}

export const launch = () =>
  chromium.launch({
    executablePath: process.env.CHROME_PATH ?? "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
    headless: true,
  });

/** A browser context (its own storage: one "device") signed in as `user`. */
export async function signedInContext(browser, user, options = {}) {
  const session = await user.session();
  return browser.newContext({
    viewport: { height: 800, width: 1200 },
    ...options,
    storageState: {
      cookies: [],
      origins: [{ localStorage: [{ name: AUTH_STORAGE_KEY, value: JSON.stringify(session) }], origin: new URL(BASE).origin }],
    },
  });
}

/** Wait until the account's data is loaded in the page. */
export const ready = (page) => page.waitForFunction(() => window.__altu?.account != null, undefined, { timeout: 30_000 });

/** The board as the device has stored it (after the 0.4 s save delay), or null. */
export async function readStored(page, id, wait = 700) {
  if (wait) await sleep(wait);
  return page.evaluate((boardId) => window.__altu.account.boards.stored(boardId), id);
}

/** The open board as the engine has it right now. */
export const readLive = (page) => page.evaluate(() => window.__altu.account.boards.liveBoard());

/** Wait until everything queued has been sent to the server. */
export async function sent(page, timeout = 15_000) {
  await page.waitForFunction(
    () => {
      const account = window.__altu?.account;
      return account && !account.boards.unsaved && account.outbox.state.pending === 0;
    },
    undefined,
    { timeout }
  );
}

/** One change check now, as if the tab had come back to the front. */
export const syncNow = (page) => page.evaluate(() => window.__altu.account.sync("front"));

/** The newest email to an address in Mailpit, or null. */
export async function latestMail(to) {
  const env = stackEnv();
  const base = env.MAILPIT_URL ?? env.INBUCKET_URL;
  const list = await (await fetch(`${base}/api/v1/search?query=${encodeURIComponent(`to:${to}`)}`)).json();
  const first = list.messages?.[0];
  if (!first) return null;
  return (await fetch(`${base}/api/v1/message/${first.ID}`)).json();
}
