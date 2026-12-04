// SPDX-License-Identifier: AGPL-3.0-or-later

// Realtime load test, LOCAL stack only (docs/COLLAB-REALTIME-SPIKE.md §7,
// spec/collaboration.md §10 phase 3). Headless supabase-js bots join real
// private board channels as real local users and replay synthetic Pencil
// strokes with the app's own P2 sending rules (bots.mjs). Scenarios:
//   a        a group of 4, two drawing (compressed duration)
//   lecture  1 drawer and 30 viewers, then a reconnect storm of all 31
//   rooms    many groups of 4 at once, in steps (--rooms 10,20,40)
// Measured per client and in total: messages sent and received (billed =
// sends + deliveries, spike §1.2), p50/p95 delivery latency, refused joins
// and channel errors. A local run measures message counts and logic, not
// Cloud latency or billing.
//
//   cd web/e2e/loadtest
//   node --experimental-transform-types --disable-warning=ExperimentalWarning \
//     --import ../../../tools/src/fixtures/ts-hooks.ts run.mjs [a lecture rooms] [--seconds 120] [--rooms 10,20,40]
//
// Accounts are `loadtest-…@e2e.test`, made with the service role and
// removed at the end (their boards go with them); leftovers of an
// interrupted run are swept at the start. Tokens are minted with the local
// JWT secret, so no password sign-in is used (the stack allows 30 per 5 min
// per address). `sharing_enabled` is turned on only while bots join (RLS is
// evaluated per join) and put back at once.
import { createHmac, randomUUID } from "node:crypto";
import { writeFileSync } from "node:fs";
import { newUser, sleep, stackEnv } from "../lib.mjs";
import { Bot, Metrics, TICK_MS } from "./bots.mjs";

const args = process.argv.slice(2);
const flag = (name, fallback) => {
  const at = args.indexOf(`--${name}`);
  return at >= 0 ? args[at + 1] : fallback;
};
const scenarios = args.filter((arg, i) => !arg.startsWith("--") && !args[i - 1]?.startsWith("--"));
const want = (name) => scenarios.length === 0 || scenarios.includes(name);
const SECONDS = Number(flag("seconds", "120"));
const ROOM_STEPS = flag("rooms", "10,20,40").split(",").map(Number);
const ROOMS_SECONDS = Number(flag("rooms-seconds", "45"));
const MAX_ROOMS = 40;

const env = stackEnv();
if (!/^https?:\/\/(127\.0\.0\.1|localhost)[:/]/.test(env.API_URL)) throw new Error(`refusing: ${env.API_URL} is not a local stack`);
if (!env.JWT_SECRET) throw new Error("no JWT_SECRET from `supabase status`");
const ADMIN = { apikey: env.SERVICE_ROLE_KEY, authorization: `Bearer ${env.SERVICE_ROLE_KEY}`, "content-type": "application/json" };

const b64u = (value) => Buffer.from(JSON.stringify(value)).toString("base64url");
function mint(sub) {
  const now = Math.floor(Date.now() / 1000);
  const head = b64u({ alg: "HS256", typ: "JWT" });
  const body = b64u({ aal: "aal1", aud: "authenticated", exp: now + 4 * 3600, iat: now, iss: `${env.API_URL}/auth/v1`, role: "authenticated", session_id: randomUUID(), sub });
  return `${head}.${body}.${createHmac("sha256", env.JWT_SECRET).update(`${head}.${body}`).digest("base64url")}`;
}

async function admin(path, method, body) {
  const response = await fetch(`${env.API_URL}${path}`, { body: body && JSON.stringify(body), headers: { ...ADMIN, prefer: "return=minimal" }, method });
  if (!response.ok) throw new Error(`${method} ${path}: ${response.status} ${await response.text()}`);
  return response;
}

async function sweep() {
  const list = await (await fetch(`${env.API_URL}/auth/v1/admin/users?page=1&per_page=1000`, { headers: ADMIN })).json();
  const stale = (list.users ?? []).filter((user) => user.email?.startsWith("loadtest-"));
  for (const user of stale) await fetch(`${env.API_URL}/auth/v1/admin/users/${user.id}`, { headers: ADMIN, method: "DELETE" });
  return stale.length;
}

const created = [];
async function user(label) {
  const made = await newUser(`loadtest-${label}`);
  created.push(made);
  return made;
}

/** A shared board: its owner and members (role, drawing or not). */
async function makeRoom(name, people) {
  const users = await Promise.all(people.map((_, i) => user(`${name}-${i}`)));
  const owner = users[0];
  const id = randomUUID();
  await admin("/rest/v1/library_nodes", "POST", { id, kind: "canvas", name: `Load test ${name}`, owner_id: owner.id, parent_id: null, sort_order: 0 });
  const members = people.slice(1).map((person, i) => ({ added_by: owner.id, node_id: id, role: person.role, source: "email", user_id: users[i + 1].id }));
  if (members.length) await admin("/rest/v1/node_members", "POST", members);
  return { people: people.map((person, i) => ({ ...person, role: i === 0 ? "owner" : person.role, user: users[i] })), topic: `board:${id}:0` };
}

async function config() {
  return (await (await fetch(`${env.API_URL}/rest/v1/app_config?select=sharing_enabled&limit=1`, { headers: ADMIN })).json())[0];
}
/** Joins see `sharing_enabled` (members broadcast only while sharing is active); it is put back right after. */
async function withSharing(run) {
  const before = (await config()).sharing_enabled;
  try {
    if (!before) await admin("/rest/v1/app_config?id=eq.true", "PATCH", { sharing_enabled: true });
    return await run();
  } finally {
    if (!before) await admin("/rest/v1/app_config?id=eq.true", "PATCH", { sharing_enabled: false });
  }
}

/** Join in chunks well under the local tenant's 100 joins a second. */
async function joinAll(bots, perChunk = 40) {
  const statuses = [];
  await withSharing(async () => {
    for (let i = 0; i < bots.length; i += perChunk) {
      statuses.push(...(await Promise.all(bots.slice(i, i + perChunk).map((bot) => bot.join()))));
      if (i + perChunk < bots.length) await sleep(600);
    }
  });
  return statuses;
}

const pct = (values, p) => {
  if (!values.length) return null;
  const sorted = [...values].sort((a, b) => a - b);
  return sorted[Math.min(sorted.length - 1, Math.floor((sorted.length - 1) * p))];
};
const snapshot = (bot) => ({ presenceRecv: bot.metrics.presenceRecv, presenceSent: bot.metrics.presenceSent, recv: { ...bot.metrics.recv }, sent: { ...bot.metrics.sent } });
const sum = (object) => Object.values(object).reduce((a, b) => a + b, 0);
const minus = (a = {}, b = {}) => Object.fromEntries(Object.keys(a).map((k) => [k, a[k] - (b[k] ?? 0)]));

function bots(rooms, seed = 0) {
  return rooms.flatMap((room, r) =>
    room.people.map(
      (person, i) =>
        new Bot({ drawer: person.drawer, env, label: `${person.role} ${r}.${i}`, role: person.role, room: r, seed: seed + r * 10 + i, token: mint(person.user.id), topic: room.topic, userId: person.user.id })
    )
  );
}

/** Join, settle, behave for `seconds`, and measure the steady part. */
async function run(name, rooms, seconds) {
  const all = bots(rooms);
  const joinStarted = Date.now();
  const statuses = await joinAll(all);
  const joinMs = Date.now() - joinStarted;
  const refused = statuses.filter((status) => status !== "SUBSCRIBED");
  await sleep(2000);
  const joinCost = all.reduce((n, bot) => n + bot.metrics.presenceSent + bot.metrics.presenceRecv + sum(bot.metrics.recv) + sum(bot.metrics.sent), 0);
  const base = all.map(snapshot);
  for (const bot of all) {
    bot.metrics.latency = [];
    bot.metrics.errors = [];
    bot.arm();
    bot.start(Date.now());
  }
  const ticker = setInterval(() => {
    const now = Date.now();
    for (const bot of all) bot.tick(now);
  }, TICK_MS);
  const started = Date.now();
  const debug = process.env.LT_DEBUG ? setInterval(() => {
    console.log(`t+${Math.round((Date.now() - started) / 1000)}s`, all.map((bot) => `${bot.label} s${sum(bot.metrics.sent)} r${sum(bot.metrics.recv)} j${bot.joined ? 1 : 0} e${bot.metrics.errors.length}`).join(" | "));
  }, 10_000) : null;
  await sleep(seconds * 1000);
  if (debug) clearInterval(debug);
  clearInterval(ticker);
  for (const bot of all) bot.stop();
  const elapsed = (Date.now() - started) / 1000;
  await sleep(1500);
  return { all, base, elapsed, joinCost, joinMs, name, refused, rooms };
}

function report(result) {
  const { all, base, elapsed, joinCost, joinMs, name, refused, rooms } = result;
  const total = new Metrics();
  const perClient = all.map((bot, i) => {
    const sent = minus(bot.metrics.sent, base[i].sent);
    const recv = minus(bot.metrics.recv, base[i].recv);
    const presence = bot.metrics.presenceSent - base[i].presenceSent + (bot.metrics.presenceRecv - base[i].presenceRecv);
    const steady = Object.assign(new Metrics(), { errors: bot.metrics.errors, latency: bot.metrics.latency, presenceRecv: bot.metrics.presenceRecv - base[i].presenceRecv, presenceSent: bot.metrics.presenceSent - base[i].presenceSent, recv, sent });
    total.add(steady);
    return { drawer: bot.drawer, label: bot.label, presence, recv: sum(recv), role: bot.role, sent: sum(sent), sentByEvent: sent };
  });
  // Expected deliveries: every send reaches the room's other joined clients.
  let expected = 0;
  for (const [r, room] of rooms.entries()) {
    const roomBots = all.filter((bot) => bot.room === r);
    const sends = perClient.filter((_, i) => all[i].room === r).reduce((n, client) => n + client.sent, 0);
    expected += sends * (roomBots.length - 1);
    void room;
  }
  const sends = sum(total.sent);
  const deliveries = sum(total.recv);
  const presence = total.presenceSent + total.presenceRecv;
  const billed = sends + deliveries + presence;
  const perRoomPerS = billed / elapsed / rooms.length;
  const roomHour = perRoomPerS * 3600;
  const summary = {
    billed,
    byEvent: { recv: total.recv, sent: total.sent },
    channelErrors: total.errors.length,
    rejoins: all.reduce((n, bot) => n + bot.metrics.rejoins, 0),
    clients: all.length,
    deliveries,
    deliveryRatio: expected ? deliveries / expected : null,
    elapsedS: Math.round(elapsed),
    errorsSample: [...new Set(total.errors)].slice(0, 5),
    joinCostMessages: joinCost,
    joinMs,
    latencyMs: { p50: pct(total.latency, 0.5), p95: pct(total.latency, 0.95), p99: pct(total.latency, 0.99), samples: total.latency.length },
    msgPerSRoom: Number(perRoomPerS.toFixed(2)),
    name,
    perClient: perClient.map(({ drawer, label, presence: p, recv, role, sent }) => ({ drawer, label, presence: p, recv, role, sent })),
    presence,
    refusedJoins: refused.length,
    refusedSample: [...new Set(refused)].slice(0, 3),
    roomHourMessages: Math.round(roomHour),
    roomHourUsd: Number(((roomHour / 1e6) * 2.5).toFixed(3)),
    rooms: rooms.length,
    sends,
  };
  console.log(`\n── ${name}: ${rooms.length} room(s), ${all.length} clients, ${summary.elapsedS} s ──`);
  console.log(`sends ${sends} (${JSON.stringify(total.sent)}), deliveries ${deliveries}, presence ${presence}, billed ${billed}`);
  console.log(`per room ${summary.msgPerSRoom} msg/s → ${summary.roomHourMessages} per room-hour → $${summary.roomHourUsd} above the quota`);
  console.log(`delivery ratio ${summary.deliveryRatio?.toFixed(4)}, latency p50 ${summary.latencyMs.p50} ms p95 ${summary.latencyMs.p95} ms p99 ${summary.latencyMs.p99} ms (${summary.latencyMs.samples})`);
  console.log(`joins ${joinMs} ms, refused ${refused.length} ${summary.refusedSample.join("; ")}, channel errors ${summary.channelErrors} ${summary.errorsSample.join("; ")}, rejoins ${summary.rejoins}`);
  return summary;
}

/** Everyone drops at once and rejoins at once (a lost network, spike §7 run B). */
async function storm(all) {
  for (const bot of all) bot.stop();
  await Promise.all(all.map((bot) => bot.drop()));
  const before = all.map(snapshot);
  await sleep(1000);
  const started = Date.now();
  const statuses = await withSharing(() => Promise.all(all.map((bot) => bot.join())));
  const rejoinMs = Date.now() - started;
  await sleep(3000);
  const presence = all.reduce((n, bot, i) => n + bot.metrics.presenceSent - before[i].presenceSent + bot.metrics.presenceRecv - before[i].presenceRecv, 0);
  const refused = statuses.filter((status) => status !== "SUBSCRIBED");
  const summary = { clients: all.length, presenceMessages: presence, refused: refused.length, refusedSample: [...new Set(refused)].slice(0, 3), rejoinMs };
  console.log(`\n── reconnect storm: ${all.length} rejoin at once in ${rejoinMs} ms; refused ${refused.length}; presence messages ${presence} ──`);
  return summary;
}

const results = { at: new Date().toISOString(), scenarios: {}, tuning: "P2 defaults (spec §4.8)" };
const open = [];
// Realtime re-checks a channel's RLS when it rejoins (a 120 s run saw one refused with
// "Unauthorized" after sharing went back off), so sharing stays on for the whole run.
const sharingBefore = (await config()).sharing_enabled;
try {
  if (!sharingBefore) await admin("/rest/v1/app_config?id=eq.true", "PATCH", { sharing_enabled: true });
  console.log(`swept ${await sweep()} leftover load-test accounts`);
  const editor = (drawer) => ({ drawer, role: "editor" });
  const viewer = { drawer: false, role: "viewer" };

  if (want("a")) {
    const room = await makeRoom("a", [editor(true), editor(true), editor(false), editor(false)]);
    const result = await run("A: group of 4, two drawing", [room], SECONDS);
    open.push(...result.all);
    results.scenarios.a = report(result);
    for (const bot of result.all) await bot.close();
  }

  if (want("lecture")) {
    const room = await makeRoom("lecture", [editor(true), ...Array.from({ length: 30 }, () => viewer)]);
    const result = await run("B: lecture, 1 drawer and 30 viewers", [room], SECONDS);
    open.push(...result.all);
    results.scenarios.lecture = report(result);
    results.scenarios.storm = await storm(result.all);
    for (const bot of result.all) await bot.close();
  }

  if (want("rooms")) {
    const most = Math.min(MAX_ROOMS, Math.max(...ROOM_STEPS));
    const rooms = [];
    for (let r = 0; r < most; r += 8) {
      rooms.push(...(await Promise.all(Array.from({ length: Math.min(8, most - r) }, (_, k) => makeRoom(`m${r + k}`, [editor(true), editor(true), editor(false), editor(false)])))));
    }
    results.scenarios.rooms = [];
    for (const step of ROOM_STEPS.filter((n) => n <= most)) {
      const result = await run(`many rooms: ${step} groups of 4 at once`, rooms.slice(0, step), ROOMS_SECONDS);
      open.push(...result.all);
      const summary = report(result);
      results.scenarios.rooms.push(summary);
      for (const bot of result.all) await bot.close();
      await sleep(3000);
      // Stop stepping up once the local stack refuses or drops a noticeable share.
      if (summary.refusedJoins > 0 || summary.channelErrors > result.all.length * 0.1 || (summary.deliveryRatio ?? 1) < 0.9) break;
    }
  }
} finally {
  for (const bot of open) await bot.close().catch(() => {});
  if (!sharingBefore) await admin("/rest/v1/app_config?id=eq.true", "PATCH", { sharing_enabled: false }).catch((e) => console.error("RESTORE sharing_enabled FAILED", e));
  console.log(`sharing_enabled restored to ${(await config().catch(() => ({}))).sharing_enabled}`);
  for (const made of created) await made.remove().catch(() => {});
  const left = await sweep().catch(() => -1);
  console.log(`\nremoved ${created.length} load-test accounts (${left} more swept)`);
  const out = flag("out", null);
  if (out) writeFileSync(out, JSON.stringify(results, null, 2));
}
process.exit(0);
