// SPDX-License-Identifier: AGPL-3.0-or-later

// Sharing, phase 1 (spec/collaboration.md §10): Ann shares a folder with Bob
// by email and with Cid by link (view only). Bob finds it on Shared with me,
// opens the board and draws; Ann sees the stroke through the live channel
// without waiting for the poll, and through polling as well. A viewer cannot
// broadcast on the board's channel. Removing Bob rotates the channel and his
// open board closes.
//
// Needs the LOCAL stack with Realtime running and `sharing_enabled` true in
// app_config (this script does not change it), and a dev server:
//   node server.mjs 3311 & CANVAS_BASE=http://localhost:3311 node sharing.mjs
import { createClient } from "../node_modules/@supabase/supabase-js/dist/index.mjs";
import { BASE, launch, newUser, ready, sent, signedInContext, sleep, stackEnv, syncNow } from "./lib.mjs";

const results = [];
const check = (name, ok, detail = "") => {
  results.push({ name, ok });
  console.log(`${ok ? "PASS" : "FAIL"} ${name}${detail ? " — " + detail : ""}`);
};
const until = async (probe, timeout = 10_000, step = 100) => {
  const end = Date.now() + timeout;
  for (;;) {
    const value = await probe();
    if (value || Date.now() > end) return value;
    await sleep(step);
  }
};

const env = stackEnv();
if (!/^https?:\/\/(127\.0\.0\.1|localhost)[:/]/.test(env.API_URL)) throw new Error(`refusing: ${env.API_URL} is not a local stack`);

const browser = await launch();
const errors = [];
const watch = (page, label) => {
  page.on("pageerror", (err) => errors.push(`${label}: ${err}`));
  page.on("console", (m) => {
    if (m.type() === "error" && !/Failed to load resource|Failed to fetch/.test(m.text())) errors.push(`${label}: ${m.text()}`);
  });
};
const device = async (user, label) => {
  const context = await signedInContext(browser, user);
  const page = await context.newPage();
  watch(page, label);
  return { context, page };
};
const draw = async (page, points) => {
  const [first, ...rest] = points;
  await page.mouse.move(first[0], first[1]);
  await page.mouse.down();
  for (const [x, y] of rest) await page.mouse.move(x, y, { steps: 3 });
  await page.mouse.up();
};
const liveStrokes = (page) => page.evaluate(() => window.__altu.account.boards.liveBoard()?.strokes.map((stroke) => stroke.id) ?? []);
const profile = async (page, name) => {
  await page.waitForSelector('[data-testid="profile-name"]', { timeout: 10_000 });
  await page.fill('[data-testid="profile-name"]', name);
  await page.click('[data-testid="profile-continue"]');
};

const [ann, bob, cid] = [await newUser("ann"), await newUser("bob"), await newUser("cid")];
try {
  // ── Ann makes a folder with a board and shares it with Bob by email ──
  const a = await device(ann, "ann");
  await a.page.goto(`${BASE}/app`);
  await ready(a.page);
  const enabled = await until(() => a.page.evaluate(() => window.__altu.account.sharing.enabled), 8000);
  check("sharing is enabled on the local stack", enabled === true);
  const { canvas, folder } = await a.page.evaluate(() => {
    const library = window.__altu.account.library;
    const folder = library.create("folder", "Course", null);
    const canvas = library.create("canvas", "Week 1", folder);
    return { canvas, folder };
  });
  await sent(a.page);
  await a.page.reload();
  await ready(a.page);
  await a.page.waitForSelector('[data-testid="open-shared"]');
  const card = a.page.locator(`li[data-card-id="${folder}"]`);
  await card.hover();
  await card.locator('button[aria-haspopup="menu"]').click();
  await a.page.click('[data-testid="share-item"]');
  await a.page.fill('[data-testid="share-email"]', bob.email);
  await a.page.click('[data-testid="share-invite"]');
  await profile(a.page, "Ann Lind");
  const invited = await until(async () => (await a.page.locator('[data-testid="share-person"]').count()) >= 1, 8000);
  check("the owner invites by email (after the profile prompt)", Boolean(invited));
  const emails = await a.page.locator('[data-testid="share-people"]').innerText();
  check("the owner sees the invited address", emails.includes(bob.email));

  // ── … and turns on the link (view only) ──
  await a.page.selectOption('[data-testid="share-general"]', "link");
  const key = await until(() => a.page.evaluate((id) => window.__altu.account.sharing.api.getSharing(id).then((s) => (s.mode === "link" ? s.key : null)), folder), 8000);
  check("Anyone with the link gives a key", typeof key === "string" && key.length === 22);
  await a.page.keyboard.press("Escape");

  // ── Bob: Shared with me after sign-in redeems the invite ──
  const b = await device(bob, "bob");
  await b.page.goto(`${BASE}/app`);
  await ready(b.page);
  const pill = await until(() => b.page.locator('[data-testid="shared-new-count"]').count(), 10_000);
  check("Bob's library shows the new-shares pill", pill > 0);
  check("Bob's own library stays empty", (await b.page.evaluate(() => window.__altu.account.library.getItems().length)) === 0);
  await b.page.click('[data-testid="open-shared"]');
  await b.page.waitForSelector('[data-testid="shared-card"]');
  const cardText = await b.page.locator('[data-testid="shared-card"]').first().innerText();
  check("Shared with me lists the folder with its owner and the New mark", cardText.includes("Course") && cardText.includes("Ann Lind") && cardText.includes("New"), cardText.replace(/\n/g, " | "));
  check("a member does not see the owner's address", !(await b.page.content()).includes(ann.email));
  await b.page.goto(`${BASE}/app/shared?folder=${folder}`);
  await b.page.waitForSelector('[data-testid="shared-card"]');
  check("the shared folder shows its board", (await b.page.locator('[data-testid="shared-card"]').innerText()).includes("Week 1"));

  // ── Both open the board; Bob draws; Ann gets it live ──
  await a.page.goto(`${BASE}/c/${canvas}`);
  await a.page.waitForSelector("canvas");
  await ready(a.page);
  await b.page.goto(`${BASE}/c/${canvas}`);
  await profile(b.page, "Bob Berg");
  await b.page.waitForSelector("canvas", { timeout: 15_000 });
  const joined = async (page) => until(() => page.evaluate(() => window.__altu.account.live.state === "joined"), 10_000);
  check("Ann joins the board's live channel", Boolean(await joined(a.page)));
  check("Bob joins the board's live channel", Boolean(await joined(b.page)));
  await sleep(500);
  const fetches = [];
  a.page.on("request", (request) => {
    if (/board_changes/.test(request.url())) fetches.push(Date.now());
  });
  await draw(b.page, [
    [400, 300],
    [480, 340],
    [560, 320],
  ]);
  const drawnAt = Date.now();
  const [bobStroke] = await liveStrokes(b.page);
  const arrived = await until(async () => (await liveStrokes(a.page)).includes(bobStroke), 8000, 50);
  const delay = Date.now() - drawnAt;
  check("Bob's stroke reaches Ann through the live channel, without a change check", Boolean(arrived) && fetches.length === 0, `${delay} ms, ${fetches.length} board_changes calls`);

  // ── Polling still works: Ann leaves the channel, Bob draws, Ann's check finds it ──
  // Off the channel (as when Realtime is out of reach), the board still open.
  await a.page.evaluate(() => window.__altu.account.live["leave"]());
  await draw(b.page, [
    [300, 500],
    [380, 520],
  ]);
  await sent(b.page);
  const second = (await liveStrokes(b.page)).find((id) => id !== bobStroke);
  await syncNow(a.page);
  const polled = await until(async () => (await liveStrokes(a.page)).includes(second), 8000);
  check("an edit also arrives through the change check (polling)", Boolean(polled));

  // ── A viewer by link opens the board read-only and cannot broadcast ──
  const c = await device(cid, "cid");
  await c.page.goto(`${BASE}/app?folder=${folder}#k=${key}`);
  await profile(c.page, "Cid Viewer");
  await c.page.waitForURL(/\/app\/shared\?folder=/, { timeout: 15_000 });
  check("the folder link opens Shared with me for the viewer", true);
  await c.page.goto(`${BASE}/c/${canvas}`);
  await c.page.waitForSelector("canvas", { timeout: 15_000 });
  await ready(c.page);
  check("the viewer's board shows the view-only notice", Boolean(await until(() => c.page.locator('[data-testid="share-banner"]').count(), 8000)));

  const access = await b.page.evaluate((id) => window.__altu.account.sharing.api.boardAccess(id), canvas);
  const topic = `board:${canvas}:${access.epoch}`;
  const client = async (user) => {
    const session = await user.session();
    const supabase = createClient(env.API_URL, env.ANON_KEY, { auth: { autoRefreshToken: false, persistSession: false } });
    await supabase.auth.setSession(session);
    supabase.realtime.setAuth(session.access_token);
    const got = [];
    const channel = supabase.channel(topic, { config: { broadcast: { self: false }, private: true } });
    channel.on("broadcast", { event: "probe" }, ({ payload }) => got.push(payload.from));
    const status = await new Promise((resolve) => channel.subscribe((s, err) => (s === "SUBSCRIBED" || s === "CHANNEL_ERROR" || s === "TIMED_OUT" ? resolve(err ? `${s}: ${err.message}` : s) : null)));
    return { channel, got, status, supabase };
  };
  const owner = await client(ann);
  const editor = await client(bob);
  const viewer = await client(cid);
  check("owner, editor and viewer may join the private channel", [owner, editor, viewer].every((x) => x.status === "SUBSCRIBED"), [owner, editor, viewer].map((x) => x.status).join(", "));
  await editor.channel.send({ event: "probe", payload: { from: "bob" }, type: "broadcast" });
  await viewer.channel.send({ event: "probe", payload: { from: "cid" }, type: "broadcast" });
  await sleep(1500);
  check("an editor's broadcast is delivered", owner.got.includes("bob"), JSON.stringify(owner.got));
  check("a viewer's broadcast is not delivered", !owner.got.includes("cid"), JSON.stringify(owner.got));
  for (const x of [owner, editor, viewer]) await x.supabase.removeAllChannels();

  // ── Removing Bob rotates the channel; his open board closes ──
  await b.page.evaluate(() => window.__altu.account.live.visibility(true));
  check("Bob is still joined before removal", Boolean(await joined(b.page)));
  await a.page.evaluate(([node, user]) => window.__altu.account.sharing.api.removeMember(node, user), [folder, bob.id]);
  const lost = await until(() => b.page.locator('[data-testid="share-lost"]').count(), 10_000, 100);
  check("after remove_member, Bob's open board closes (rotate → board_access → gone)", lost > 0);
  const dropped = await b.page.evaluate((id) => window.__altu.account.boards.stored(id), canvas);
  check("the board's copy is gone from Bob's device", dropped === null);

  check("no page errors", errors.length === 0, errors.slice(0, 5).join(" / "));
} finally {
  await browser.close();
  for (const user of [ann, bob, cid]) await user.remove().catch(() => {});
}

const failed = results.filter((result) => !result.ok);
console.log(`\n${results.length - failed.length}/${results.length} passed`);
process.exit(failed.length ? 1 : 0);
