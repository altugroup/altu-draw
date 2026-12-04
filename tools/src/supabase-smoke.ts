// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * End-to-end check of the access rules through the real HTTP API of the local
 * Supabase stack: Auth, PostgREST (tables and SQL functions) and Storage.
 * supabase/tests/access_rules.test.sql proves the same rules inside Postgres;
 * this proves the clients' way in is wired to them.
 *
 *   pnpm db:smoke        (the stack must be running: pnpm db:start)
 *
 * Reads the address and keys from `supabase status`, or from SUPABASE_URL,
 * SUPABASE_ANON_KEY and SUPABASE_SERVICE_ROLE_KEY. Creates three throwaway
 * accounts and deletes them again.
 *
 * The billing checks turn `app_config.billing_enabled` on for a few requests
 * and put it back however the run ends. While it is on, every free account
 * on this stack is held to the free limits.
 */

import { execFileSync } from "node:child_process";
import { createHash, randomUUID } from "node:crypto";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), "../..");

function stackEnv(): Record<string, string> {
  if (process.env.SUPABASE_URL && process.env.SUPABASE_ANON_KEY && process.env.SUPABASE_SERVICE_ROLE_KEY) {
    return {
      API_URL: process.env.SUPABASE_URL,
      ANON_KEY: process.env.SUPABASE_ANON_KEY,
      SERVICE_ROLE_KEY: process.env.SUPABASE_SERVICE_ROLE_KEY,
    };
  }
  const out = execFileSync("pnpm", ["exec", "supabase", "status", "-o", "env"], {
    cwd: ROOT,
    encoding: "utf8",
    stdio: ["ignore", "pipe", "ignore"],
  });
  return Object.fromEntries(
    [...out.matchAll(/^([A-Z_]+)="(.*)"$/gm)].map((match) => [match[1], match[2]])
  );
}

const env = stackEnv();
const URL_BASE = env.API_URL;
const ANON = env.ANON_KEY;
const SERVICE = env.SERVICE_ROLE_KEY;

let passed = 0;
let failed = 0;
function check(name: string, ok: boolean, detail = ""): void {
  if (ok) passed += 1;
  else failed += 1;
  console.log(`${ok ? "PASS" : "FAIL"} ${name}${!ok && detail ? ` — ${detail}` : ""}`);
}

type Account = { id: string; token: string };

async function call(
  path: string,
  options: { method?: string; token?: string; key?: string; body?: unknown; raw?: Uint8Array; headers?: Record<string, string> } = {}
): Promise<{ status: number; json: any; bytes: Uint8Array }> {
  const key = options.key ?? ANON;
  const headers: Record<string, string> = {
    apikey: key,
    Authorization: `Bearer ${options.token ?? key}`,
    ...options.headers,
  };
  let body: BodyInit | undefined;
  if (options.raw) body = options.raw as unknown as BodyInit;
  else if (options.body !== undefined) {
    headers["Content-Type"] = "application/json";
    body = JSON.stringify(options.body);
  }
  const response = await fetch(`${URL_BASE}${path}`, { method: options.method ?? (body ? "POST" : "GET"), headers, body });
  const bytes = new Uint8Array(await response.arrayBuffer());
  let json: any = null;
  try {
    json = JSON.parse(new TextDecoder().decode(bytes));
  } catch {
    // Not JSON (a file download).
  }
  return { status: response.status, json, bytes };
}

/**
 * A confirmed account, made with the admin API, signed in with its password.
 * (The apps sign in with an emailed code; sign-up needs the address
 * confirmed, so a plain password sign-up gives no session.)
 */
async function signUp(label: string): Promise<Account> {
  const email = `smoke-${label}-${randomUUID()}@example.test`;
  const password = randomUUID();
  const created = await call("/auth/v1/admin/users", { key: SERVICE, body: { email, password, email_confirm: true } });
  if (!created.json?.id) throw new Error(`creating the account failed: ${created.status} ${JSON.stringify(created.json)}`);
  const session = await call("/auth/v1/token?grant_type=password", { body: { email, password } });
  if (!session.json?.access_token) {
    await call(`/auth/v1/admin/users/${created.json.id}`, { method: "DELETE", key: SERVICE });
    throw new Error(`sign-in failed: ${session.status} ${JSON.stringify(session.json)}`);
  }
  return { id: created.json.id, token: session.json.access_token };
}

/**
 * Billing through HTTP (docs/billing-contract.md): the state document, the
 * canvas limit as HTTP 402, a manual subscription that unlocks, and that a
 * client cannot write `subscriptions`.
 */
async function billingChecks(cat: Account): Promise<void> {
  const config = await call("/rest/v1/app_config?select=billing_enabled,free_max_canvases,free_max_bytes", { key: SERVICE });
  const before = config.json?.[0];
  if (!before) throw new Error(`app_config has no row: ${config.status} ${JSON.stringify(config.json)}`);
  const setConfig = (values: Record<string, unknown>) =>
    call("/rest/v1/app_config?id=is.true", { method: "PATCH", key: SERVICE, body: values, headers: { Prefer: "return=representation" } });
  const canvas = (name: string, extra: Record<string, unknown> = {}) =>
    call("/rest/v1/library_nodes", { token: cat.token, body: { id: randomUUID(), kind: "canvas", name, ...extra } });

  try {
    // --- Billing off --------------------------------------------------------
    const off = await setConfig({ billing_enabled: false, free_max_canvases: 3, free_max_bytes: null });
    if (off.json?.[0]?.billing_enabled !== false) throw new Error(`could not write app_config: ${off.status} ${JSON.stringify(off.json)}`);

    const keys = ["billing_enabled", "entitled", "frozen_at", "limits", "period_end", "product_id", "read_only_canvases", "source", "status", "trial_eligible", "usage", "will_renew"];
    const stateOff = await call("/rest/v1/rpc/get_billing_state", { token: cat.token, body: {} });
    check(
      "get_billing_state, billing off: the whole document, entitled",
      stateOff.status === 200 &&
        Object.keys(stateOff.json ?? {}).sort().join() === keys.join() &&
        stateOff.json.billing_enabled === false && stateOff.json.entitled === true &&
        stateOff.json.source === null && stateOff.json.product_id === null && stateOff.json.status === null &&
        stateOff.json.period_end === null && stateOff.json.will_renew === false && stateOff.json.trial_eligible === true &&
        stateOff.json.limits.max_canvases === 3 && stateOff.json.limits.max_bytes === null &&
        stateOff.json.usage.canvases === 0 && stateOff.json.usage.bytes === 0,
      `status ${stateOff.status} ${JSON.stringify(stateOff.json)}`
    );
    const anonState = await call("/rest/v1/rpc/get_billing_state", { body: {} });
    check("signed out: get_billing_state is refused", anonState.status === 401 || anonState.status === 403, `status ${anonState.status}`);
    const readConfig = await call("/rest/v1/app_config?select=billing_enabled,free_max_canvases", { token: cat.token });
    check("a client reads app_config", readConfig.status === 200 && readConfig.json?.length === 1 && readConfig.json[0].billing_enabled === false, JSON.stringify(readConfig.json));
    const writeConfig = await call("/rest/v1/app_config?id=is.true", { method: "PATCH", token: cat.token, body: { billing_enabled: true } });
    check("a client cannot write app_config", writeConfig.status === 403, `status ${writeConfig.status}`);

    const free = await Promise.all(["One", "Two", "Three", "Four"].map((name) => canvas(name)));
    check("billing off: four canvases are created", free.every((r) => r.status === 201), free.map((r) => r.status).join());
    const fourth = await call("/rest/v1/library_nodes?name=eq.Four&select=id", { token: cat.token });
    await call(`/rest/v1/library_nodes?id=eq.${fourth.json?.[0]?.id}`, { method: "DELETE", token: cat.token });

    // --- Billing on ---------------------------------------------------------
    await setConfig({ billing_enabled: true });

    const refused = await canvas("Too many");
    check(
      "billing on: the fourth canvas answers HTTP 402 with code PT402, message plan_limit_canvases",
      refused.status === 402 && refused.json?.code === "PT402" && refused.json?.message === "plan_limit_canvases",
      `status ${refused.status} ${JSON.stringify(refused.json)}`
    );
    const folder = await call("/rest/v1/library_nodes", { token: cat.token, body: { id: randomUUID(), kind: "folder", name: "Folder" } });
    check("billing on: a folder is still created", folder.status === 201, `status ${folder.status}`);
    const existing = await call("/rest/v1/library_nodes?kind=eq.canvas&select=id,name&limit=1", { token: cat.token });
    const retry = await call("/rest/v1/library_nodes?on_conflict=id", {
      token: cat.token,
      body: { id: existing.json?.[0]?.id, kind: "canvas", name: existing.json?.[0]?.name },
      headers: { Prefer: "resolution=ignore-duplicates" },
    });
    check("billing on: re-sending a canvas that exists (ignore-duplicates) is not refused", retry.status === 201 || retry.status === 200, `status ${retry.status} ${JSON.stringify(retry.json)}`);
    const rename = await call(`/rest/v1/library_nodes?id=eq.${existing.json?.[0]?.id}`, {
      method: "PATCH", token: cat.token, body: { name: "Renamed" }, headers: { Prefer: "return=representation" },
    });
    check("billing on, at the limit: renaming a canvas works", rename.status === 200 && rename.json?.[0]?.name === "Renamed", `status ${rename.status}`);
    const stateOn = await call("/rest/v1/rpc/get_billing_state", { token: cat.token, body: {} });
    check(
      "get_billing_state, billing on: not entitled, three canvases of three",
      stateOn.json?.billing_enabled === true && stateOn.json.entitled === false && stateOn.json.trial_eligible === true &&
        stateOn.json.usage.canvases === 3 && stateOn.json.limits.max_canvases === 3,
      JSON.stringify(stateOn.json)
    );

    const gift = { source: "manual", external_id: `smoke-${cat.id}`, user_id: cat.id, product_id: "smoke", status: "active" };
    const selfGift = await call("/rest/v1/subscriptions", { token: cat.token, body: gift });
    check("a client cannot write subscriptions", selfGift.status === 403, `status ${selfGift.status} ${JSON.stringify(selfGift.json)}`);
    const stillRefused = await canvas("Still too many");
    check("and is still refused a fourth canvas", stillRefused.status === 402, `status ${stillRefused.status}`);

    const granted = await call("/rest/v1/subscriptions", { key: SERVICE, body: gift });
    check("the service role adds a manual subscription", granted.status === 201, `status ${granted.status} ${JSON.stringify(granted.json)}`);
    const unlocked = await canvas("Unlocked");
    check("a manual subscription unlocks the fourth canvas", unlocked.status === 201, `status ${unlocked.status} ${JSON.stringify(unlocked.json)}`);
    const stateSub = await call("/rest/v1/rpc/get_billing_state", { token: cat.token, body: {} });
    check(
      "get_billing_state then: entitled, source manual, active, no longer trial-eligible",
      stateSub.json?.entitled === true && stateSub.json.source === "manual" && stateSub.json.status === "active" &&
        stateSub.json.product_id === "smoke" && stateSub.json.trial_eligible === false && stateSub.json.usage.canvases === 4,
      JSON.stringify(stateSub.json)
    );
    const ownSubs = await call("/rest/v1/subscriptions?select=external_id", { token: cat.token });
    check("a client reads its own subscription row", ownSubs.status === 200 && ownSubs.json?.length === 1 && ownSubs.json[0].external_id === gift.external_id, JSON.stringify(ownSubs.json));

    await call(`/rest/v1/subscriptions?external_id=eq.${gift.external_id}`, { method: "PATCH", key: SERVICE, body: { status: "expired" } });
    const lapsed = await canvas("Lapsed");
    const lapsedRead = await call("/rest/v1/library_nodes?kind=eq.canvas&select=id", { token: cat.token });
    check(
      "expired again: a fifth canvas is refused, the four stay readable",
      lapsed.status === 402 && lapsed.json?.code === "PT402" && lapsedRead.json?.length === 4,
      `status ${lapsed.status}, ${lapsedRead.json?.length} canvases`
    );

    // --- Read-only canvases (phase 2c) --------------------------------------
    // Four canvases, limit three, the subscription just expired: the status
    // change itself froze the account. "Unlocked" was made last, so one of
    // the three older ones is read-only.
    const stateLapsed = await call("/rest/v1/rpc/get_billing_state", { token: cat.token, body: {} });
    const locked: string[] = stateLapsed.json?.read_only_canvases ?? [];
    check(
      "expired with four canvases: get_billing_state lists exactly one read-only canvas and frozen_at",
      locked.length === 1 && typeof stateLapsed.json?.frozen_at === "string",
      JSON.stringify(stateLapsed.json)
    );
    const patchLocked = await call("/rest/v1/rpc/append_patch_b64", { token: cat.token, body: { p_board_id: locked[0], p_patch_id: randomUUID(), p_body: "AQ==" } });
    check(
      "a patch to a read-only canvas answers HTTP 403 with code PT403, message board_read_only",
      patchLocked.status === 403 && patchLocked.json?.code === "PT403" && patchLocked.json?.message === "board_read_only",
      `status ${patchLocked.status} ${JSON.stringify(patchLocked.json)}`
    );
    const renameLocked = await call(`/rest/v1/library_nodes?id=eq.${locked[0]}`, { method: "PATCH", token: cat.token, body: { name: "No" } });
    check("renaming it answers 403 / PT403 too", renameLocked.status === 403 && renameLocked.json?.code === "PT403", `status ${renameLocked.status}`);
    const readLocked = await call("/rest/v1/rpc/board_changes_b64", { token: cat.token, body: { p_board_id: locked[0], p_after_seq: 0 } });
    const flagLocked = await call(`/rest/v1/boards?id=eq.${locked[0]}`, { method: "PATCH", token: cat.token, body: { read_only: false } });
    check("it can be read, and a client cannot clear the flag", readLocked.status === 200 && flagLocked.status === 403, `read ${readLocked.status}, write ${flagLocked.status}`);
    const trashLocked = await call(`/rest/v1/library_nodes?id=eq.${locked[0]}`, { method: "PATCH", token: cat.token, body: { deleted: true } });
    const stateAfter = await call("/rest/v1/rpc/get_billing_state", { token: cat.token, body: {} });
    check(
      "moving it to the Trash works; with three left nothing is read-only",
      trashLocked.status === 204 && stateAfter.json?.read_only_canvases?.length === 0 && stateAfter.json.frozen_at === null,
      `status ${trashLocked.status} ${JSON.stringify(stateAfter.json)}`
    );
  } finally {
    const restored = await setConfig(before);
    check(
      "app_config is put back as it was",
      restored.json?.[0]?.billing_enabled === before.billing_enabled && restored.json[0].free_max_canvases === before.free_max_canvases,
      `status ${restored.status} ${JSON.stringify(restored.json)}`
    );
  }
}

const hex = (bytes: Uint8Array) => "\\x" + Buffer.from(bytes).toString("hex");

// A 1×1 transparent PNG.
const PNG = Buffer.from(
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==",
  "base64"
);

/** The made-up Stripe subscription of the consent check (unique per run). */
const SMOKE_SUB = `sub_smoke_${Date.now()}`;
let consentsSeeded = false;

async function main(): Promise<void> {
  const ann = await signUp("ann");
  const bob = await signUp("bob");
  const cat = await signUp("cat");
  const board = randomUUID();
  const hash = createHash("sha256").update(PNG).digest("hex");
  const path = `${ann.id}/${hash}.png`;

  try {
    // --- Tables through PostgREST -----------------------------------------
    const anonRead = await call("/rest/v1/library_nodes?select=id");
    check("signed out: library_nodes is refused", anonRead.status === 401 || anonRead.status === 403, `status ${anonRead.status}`);

    const created = await call("/rest/v1/library_nodes", {
      token: ann.token,
      body: { id: board, kind: "canvas", name: "Smoke" },
      headers: { Prefer: "return=representation" },
    });
    check("Ann creates a canvas with her own id", created.status === 201 && created.json?.[0]?.owner_id === ann.id, `status ${created.status} ${JSON.stringify(created.json)}`);

    const annBoard = await call(`/rest/v1/boards?id=eq.${board}&select=head_seq,snapshot_seq`, { token: ann.token });
    check("the board row was created for it", annBoard.json?.length === 1 && annBoard.json[0].head_seq === 0);

    const bobSees = await call(`/rest/v1/library_nodes?id=eq.${board}&select=id`, { token: bob.token });
    check("Bob cannot read Ann's node", bobSees.status === 200 && bobSees.json.length === 0);
    const bobBoard = await call(`/rest/v1/boards?id=eq.${board}&select=id`, { token: bob.token });
    check("Bob cannot read Ann's board", bobBoard.status === 200 && bobBoard.json.length === 0);

    const bobRename = await call(`/rest/v1/library_nodes?id=eq.${board}`, {
      method: "PATCH", token: bob.token, body: { name: "hacked" }, headers: { Prefer: "return=representation" },
    });
    check("Bob's rename of Ann's node changes nothing", bobRename.json?.length === 0);

    const direct = await call(`/rest/v1/boards?id=eq.${board}`, { method: "PATCH", token: ann.token, body: { head_seq: 9 } });
    check("clients cannot update boards directly", direct.status === 403, `status ${direct.status}`);

    // --- Functions ---------------------------------------------------------
    const body1 = new Uint8Array([1, 2, 3]);
    const body2 = new Uint8Array([4, 5]);
    const patchId = randomUUID();
    const first = await call("/rest/v1/rpc/append_patch", { token: ann.token, body: { p_board_id: board, p_patch_id: patchId, p_body: hex(body1) } });
    check("append_patch returns seq 1", first.status === 200 && first.json === 1, `status ${first.status} ${JSON.stringify(first.json)}`);
    const retry = await call("/rest/v1/rpc/append_patch", { token: ann.token, body: { p_board_id: board, p_patch_id: patchId, p_body: hex(body1) } });
    check("a retried append_patch returns seq 1 again", retry.json === 1);
    const second = await call("/rest/v1/rpc/append_patch", { token: ann.token, body: { p_board_id: board, p_patch_id: randomUUID(), p_body: hex(body2) } });
    check("the next append_patch returns seq 2", second.json === 2);

    const bobAppend = await call("/rest/v1/rpc/append_patch", { token: bob.token, body: { p_board_id: board, p_patch_id: randomUUID(), p_body: hex(body2) } });
    check("Bob cannot append to Ann's board", bobAppend.status >= 400 && bobAppend.json?.code === "P0002", `status ${bobAppend.status} ${JSON.stringify(bobAppend.json)}`);
    const anonAppend = await call("/rest/v1/rpc/append_patch", { body: { p_board_id: board, p_patch_id: randomUUID(), p_body: hex(body2) } });
    check("signed out: append_patch is refused", anonAppend.status === 401 || anonAppend.status === 403, `status ${anonAppend.status}`);
    const bobCompact = await call("/rest/v1/rpc/compact_board", { token: bob.token, body: { p_board_id: board, p_snapshot: hex(body1), p_seq: 1 } });
    check("Bob cannot compact Ann's board", bobCompact.status >= 400 && bobCompact.json?.code === "P0002");

    const compact = await call("/rest/v1/rpc/compact_board", { token: ann.token, body: { p_board_id: board, p_snapshot: hex(new Uint8Array([9, 9])), p_seq: 1 } });
    check("Ann compacts at seq 1", compact.status === 200 && compact.json === true, `status ${compact.status} ${JSON.stringify(compact.json)}`);

    const changes = await call("/rest/v1/rpc/board_changes", { token: ann.token, body: { p_board_id: board, p_after_seq: 0 } });
    check(
      "board_changes returns the snapshot then patch 2, bodies as \\x hex",
      changes.json?.length === 2 &&
        changes.json[0].kind === "snapshot" && changes.json[0].seq === 1 && changes.json[0].body === "\\x0909" &&
        changes.json[1].kind === "patch" && changes.json[1].seq === 2 && changes.json[1].body === "\\x0405",
      JSON.stringify(changes.json)
    );
    const bobChanges = await call("/rest/v1/rpc/board_changes", { token: bob.token, body: { p_board_id: board, p_after_seq: 0 } });
    check("Bob gets nothing from board_changes on Ann's board", bobChanges.status === 200 && bobChanges.json.length === 0);

    // --- The same functions with base64 bodies (what the apps call) ---------
    const b64 = (bytes: Uint8Array) => Buffer.from(bytes).toString("base64");
    const b64Board = randomUUID();
    await call("/rest/v1/library_nodes", { token: ann.token, body: { id: b64Board, kind: "canvas", name: "Base64" } });
    const big = Uint8Array.from({ length: 70_000 }, (_, i) => (i * 31 + 7) & 0xff);
    const b64Patch = randomUUID();
    const b1 = await call("/rest/v1/rpc/append_patch_b64", { token: ann.token, body: { p_board_id: b64Board, p_patch_id: b64Patch, p_body: b64(big) } });
    check("append_patch_b64 returns seq 1", b1.status === 200 && b1.json === 1, `status ${b1.status} ${JSON.stringify(b1.json)}`);
    const b1again = await call("/rest/v1/rpc/append_patch_b64", { token: ann.token, body: { p_board_id: b64Board, p_patch_id: b64Patch, p_body: b64(big) } });
    check("a retried append_patch_b64 returns seq 1 again", b1again.json === 1);
    const b2 = await call("/rest/v1/rpc/append_patch_b64", { token: ann.token, body: { p_board_id: b64Board, p_patch_id: randomUUID(), p_body: b64(body2) } });
    check("the next append_patch_b64 returns seq 2", b2.json === 2);
    const stored = await call(`/rest/v1/boards?id=eq.${b64Board}&select=head_seq,patch_bytes`, { token: ann.token });
    check("the server stored the decoded bytes (70 000 + 2), not the base64 text", stored.json?.[0]?.patch_bytes === 70_002, JSON.stringify(stored.json));
    const b64Changes = await call("/rest/v1/rpc/board_changes_b64", { token: ann.token, body: { p_board_id: b64Board, p_after_seq: 0 } });
    check(
      "board_changes_b64 returns both patches byte for byte, base64 without line breaks",
      b64Changes.json?.length === 2 &&
        b64Changes.json[0].kind === "patch" && b64Changes.json[0].seq === 1 && b64Changes.json[0].body === b64(big) &&
        b64Changes.json[1].seq === 2 && b64Changes.json[1].body === b64(body2),
      JSON.stringify(b64Changes.json).slice(0, 200)
    );
    const b64Compact = await call("/rest/v1/rpc/compact_board_b64", { token: ann.token, body: { p_board_id: b64Board, p_snapshot: b64(big), p_seq: 2 } });
    check("compact_board_b64 at the head returns true", b64Compact.status === 200 && b64Compact.json === true, `status ${b64Compact.status} ${JSON.stringify(b64Compact.json)}`);
    const b64Stale = await call("/rest/v1/rpc/compact_board_b64", { token: ann.token, body: { p_board_id: b64Board, p_snapshot: b64(body1), p_seq: 1 } });
    check("compact_board_b64 behind the snapshot returns false", b64Stale.status === 200 && b64Stale.json === false, JSON.stringify(b64Stale.json));
    const b64After = await call("/rest/v1/rpc/board_changes_b64", { token: ann.token, body: { p_board_id: b64Board, p_after_seq: 0 } });
    check("after it, board_changes_b64 returns only the snapshot", b64After.json?.length === 1 && b64After.json[0].kind === "snapshot" && b64After.json[0].body === b64(big));
    const b64Bad = await call("/rest/v1/rpc/append_patch_b64", { token: ann.token, body: { p_board_id: b64Board, p_patch_id: randomUUID(), p_body: "not base64 !!" } });
    check("text that is not base64 is refused", b64Bad.status >= 400, `status ${b64Bad.status}`);
    const b64Bob = await call("/rest/v1/rpc/append_patch_b64", { token: bob.token, body: { p_board_id: b64Board, p_patch_id: randomUUID(), p_body: b64(body2) } });
    check("Bob cannot append_patch_b64 to Ann's board", b64Bob.status >= 400 && b64Bob.json?.code === "P0002", `status ${b64Bob.status}`);
    const b64BobChanges = await call("/rest/v1/rpc/board_changes_b64", { token: bob.token, body: { p_board_id: b64Board, p_after_seq: 0 } });
    check("Bob gets nothing from board_changes_b64 on Ann's board", b64BobChanges.status === 200 && b64BobChanges.json.length === 0);
    const b64Anon = await call("/rest/v1/rpc/board_changes_b64", { body: { p_board_id: b64Board, p_after_seq: 0 } });
    check("signed out: board_changes_b64 is refused", b64Anon.status === 401 || b64Anon.status === 403, `status ${b64Anon.status}`);

    // 25 saves at once: the row lock must hand out 1..25, each exactly once.
    const busy = randomUUID();
    await call("/rest/v1/library_nodes", { token: ann.token, body: { id: busy, kind: "canvas", name: "Busy" } });
    const seqs = await Promise.all(
      Array.from({ length: 25 }, () =>
        call("/rest/v1/rpc/append_patch", { token: ann.token, body: { p_board_id: busy, p_patch_id: randomUUID(), p_body: hex(body1) } }).then((r) => r.json as number)
      )
    );
    const head = await call(`/rest/v1/boards?id=eq.${busy}&select=head_seq,patch_bytes`, { token: ann.token });
    check(
      "25 concurrent append_patch calls get seq 1..25 with no gap or repeat",
      [...seqs].sort((a, b) => a - b).join() === Array.from({ length: 25 }, (_, i) => i + 1).join() &&
        head.json?.[0]?.head_seq === 25 && head.json[0].patch_bytes === 75,
      JSON.stringify({ seqs, head: head.json })
    );

    // --- Storage -----------------------------------------------------------
    const upload = await call(`/storage/v1/object/files/${path}`, { token: ann.token, raw: PNG, headers: { "Content-Type": "image/png", "x-upsert": "false", "cache-control": "max-age=31536000" } });
    check("Ann uploads an image into her folder", upload.status === 200, `status ${upload.status} ${JSON.stringify(upload.json)}`);
    const again = await call(`/storage/v1/object/files/${path}`, { token: ann.token, raw: PNG, headers: { "Content-Type": "image/png", "x-upsert": "false" } });
    check("uploading the same file again answers 'already exists'", again.status === 409 || again.json?.statusCode === "409", `status ${again.status} ${JSON.stringify(again.json)}`);
    const text = await call(`/storage/v1/object/files/${ann.id}/note.txt`, { token: ann.token, raw: new TextEncoder().encode("hi"), headers: { "Content-Type": "text/plain" } });
    check("a file that is not JPEG or PNG is refused", text.status >= 400, `status ${text.status}`);

    const download = await call(`/storage/v1/object/authenticated/files/${path}`, { token: ann.token });
    check("Ann downloads it back unchanged", download.status === 200 && Buffer.from(download.bytes).equals(PNG), `status ${download.status}`);

    const bobDownload = await call(`/storage/v1/object/authenticated/files/${path}`, { token: bob.token });
    check("Bob cannot download Ann's file", bobDownload.status >= 400, `status ${bobDownload.status}`);
    const publicDownload = await call(`/storage/v1/object/public/files/${path}`);
    check("the file has no public address", publicDownload.status >= 400, `status ${publicDownload.status}`);
    const bobUpload = await call(`/storage/v1/object/files/${ann.id}/${"e".repeat(64)}.png`, { token: bob.token, raw: PNG, headers: { "Content-Type": "image/png" } });
    check("Bob cannot upload into Ann's folder", bobUpload.status >= 400, `status ${bobUpload.status}`);
    const bobList = await call("/storage/v1/object/list/files", { token: bob.token, body: { prefix: ann.id, limit: 10 } });
    check("Bob sees nothing when listing Ann's folder", bobList.status === 200 && bobList.json.length === 0, JSON.stringify(bobList.json));
    await call(`/storage/v1/object/files/${path}`, { method: "DELETE", token: bob.token });
    const still = await call(`/storage/v1/object/authenticated/files/${path}`, { token: ann.token });
    check("Bob's delete of Ann's file removes nothing", still.status === 200);

    await call("/rest/v1/board_files", { token: ann.token, body: { board_id: board, hash, ext: "png", byte_size: PNG.length } });
    const fresh = await call("/rest/v1/rpc/unused_board_files", { token: ann.token, body: { p_board_id: board } });
    check("a file recorded less than an hour ago is not listed for deletion", fresh.status === 200 && fresh.json.length === 0, JSON.stringify(fresh.json));
    // Two hours pass (the service role moves the row's time back).
    await call(`/rest/v1/board_files?board_id=eq.${board}`, { method: "PATCH", key: SERVICE, body: { created_at: new Date(Date.now() - 2 * 3600_000).toISOString() } });
    const unused = await call("/rest/v1/rpc/unused_board_files", { token: ann.token, body: { p_board_id: board } });
    check("unused_board_files gives the Storage path to delete", unused.json?.length === 1 && unused.json[0].path === path, JSON.stringify(unused.json));

    const remove = await call(`/storage/v1/object/files/${path}`, { method: "DELETE", token: ann.token });
    const gone = await call(`/storage/v1/object/authenticated/files/${path}`, { token: ann.token });
    check("Ann deletes her own file through the Storage API", remove.status === 200 && gone.status >= 400, `delete ${remove.status}, then get ${gone.status}`);

    // --- Colour preferences (user_preferences), as the apps write them ----------
    const prefsHeaders = { Prefer: "resolution=merge-duplicates,return=minimal" };
    const prefs1 = await call("/rest/v1/user_preferences?on_conflict=user_id", {
      token: ann.token, headers: prefsHeaders, body: { custom_colours: ["#123456"], quick_colours: ["#ffffff", "#e4572e"] },
    });
    const prefs2 = await call("/rest/v1/user_preferences?on_conflict=user_id", {
      token: ann.token, headers: prefsHeaders, body: { custom_colours: [], quick_colours: ["#e4572e"] },
    });
    const prefsRead = await call("/rest/v1/user_preferences?select=user_id,quick_colours,custom_colours,updated_at", { token: ann.token });
    check(
      "Ann upserts her colour preferences twice; the last write wins, one row",
      prefs1.status === 201 && (prefs2.status === 200 || prefs2.status === 201) && prefsRead.json?.length === 1 && prefsRead.json[0].user_id === ann.id &&
        prefsRead.json[0].quick_colours.join() === "#e4572e" && prefsRead.json[0].custom_colours.length === 0,
      `status ${prefs1.status}/${prefs2.status} ${JSON.stringify(prefsRead.json)}`
    );
    const bobPrefs = await call("/rest/v1/user_preferences?select=user_id", { token: bob.token });
    check("Bob does not see Ann's colour preferences", bobPrefs.status === 200 && bobPrefs.json.length === 0, JSON.stringify(bobPrefs.json));
    const badPrefs = await call("/rest/v1/user_preferences?on_conflict=user_id", {
      token: ann.token, headers: prefsHeaders, body: { custom_colours: [], quick_colours: [] },
    });
    check("an empty quick-colour list is refused", badPrefs.status === 400 && badPrefs.json?.code === "23514", `status ${badPrefs.status}`);

    // --- Billing -------------------------------------------------------------
    await billingChecks(cat);
    // --- Consent records outlive the account, without it -----------------------
    const seeded = await call("/rest/v1/billing_consents", {
      body: [
        { kind: "immediate_start", reference: "cs_smoke_done", stripe_subscription_id: SMOKE_SUB, user_id: cat.id },
        { kind: "immediate_start", reference: "cs_smoke_left", stripe_subscription_id: null, user_id: cat.id },
      ],
      key: SERVICE,
      method: "POST",
    });
    consentsSeeded = seeded.status === 201;
  } finally {
    for (const account of [ann, bob, cat]) {
      await call(`/auth/v1/admin/users/${account.id}`, { method: "DELETE", key: SERVICE });
    }
  }

  const kept = await call(`/rest/v1/billing_consents?or=(stripe_subscription_id.eq.${SMOKE_SUB},reference.like.cs_smoke_*)&select=user_id,reference,detached_at,stripe_subscription_id`, { key: SERVICE });
  const row = kept.json?.[0];
  check(
    "deleting the account keeps its completed purchase's consent row without the account, and drops the abandoned one",
    consentsSeeded && kept.status === 200 && kept.json.length === 1 && row.user_id === null && row.reference === null && row.detached_at !== null && row.stripe_subscription_id === SMOKE_SUB,
    `seeded ${consentsSeeded}, status ${kept.status}, rows ${JSON.stringify(kept.json)}`
  );
  await call(`/rest/v1/billing_consents?stripe_subscription_id=eq.${SMOKE_SUB}`, { key: SERVICE, method: "DELETE" });

  const left = await call(`/rest/v1/library_nodes?id=eq.${board}&select=id`, { key: SERVICE });
  check("deleting the account removed its rows", left.status === 200 && left.json.length === 0, `status ${left.status}`);

  console.log(`\n${passed}/${passed + failed} passed`);
  process.exit(failed === 0 ? 0 : 1);
}

main().catch((error) => {
  console.error(error);
  process.exit(1);
});
