// SPDX-License-Identifier: AGPL-3.0-or-later

// Live editing, phase 3 (spec/collaboration.md §4.3 `live`, §6.3): Ann shares
// a board with Bob (editor) and Vic (viewer). Bob draws slowly; Ann sees his
// ghost stroke before he lifts the pen, and it turns into the committed
// stroke with no frame showing both (and no gap). A stroke dropped by a
// second finger removes its ghost at once. Vic sends nothing while trying to
// draw. With `live_strokes` false a stroke appears only on the patch. Ghost
// playback of several busy drawers is timed on Ann's page.
//
// Needs the LOCAL stack with Realtime running and a dev server:
//   node server.mjs 3314 & CANVAS_BASE=http://localhost:3314 node live.mjs
// It turns `sharing_enabled` on and sets `realtime_tuning` for one check,
// and puts both back as they were when it ends, also on failure.
import { BASE, launch, newUser, ready, sent, signedInContext, sleep, stackEnv } from "./lib.mjs";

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
const admin = { apikey: env.SERVICE_ROLE_KEY, authorization: `Bearer ${env.SERVICE_ROLE_KEY}`, "content-type": "application/json" };
const readConfig = async () => (await (await fetch(`${env.API_URL}/rest/v1/app_config?select=sharing_enabled,realtime_tuning&limit=1`, { headers: admin })).json())[0];
const setConfig = async (patch) => {
  const response = await fetch(`${env.API_URL}/rest/v1/app_config?id=eq.true`, { body: JSON.stringify(patch), headers: admin, method: "PATCH" });
  if (!response.ok) throw new Error(`app_config: ${response.status} ${await response.text()}`);
};

const before = await readConfig();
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
const profile = async (page, name) => {
  await page.waitForSelector('[data-testid="profile-name"]', { timeout: 15_000 });
  await page.fill('[data-testid="profile-name"]', name);
  await page.click('[data-testid="profile-continue"]');
};
const joined = (page) => until(() => page.evaluate(() => window.__altu.account.live.state === "joined"), 15_000);
const others = (page, n) => until(() => page.evaluate((count) => (window.__altu.account.live.room?.count ?? 0) >= count, n), 15_000);
const ghostIds = (page) => page.evaluate(() => window.__altu.account.live.room?.ghosts.strokes().map((stroke) => stroke.id) ?? []);
const strokeIds = (page) => page.evaluate(() => window.__altu.account.boards.liveBoard()?.strokes.map((stroke) => stroke.id) ?? []);

/** Record what the channel sends from a page (event names, in order). */
const spySends = (page) =>
  page.evaluate(() => {
    const channel = window.__altu.account.live["channel"];
    const send = channel.send.bind(channel);
    window.__sends = [];
    channel.send = (event, payload) => {
      window.__sends.push({ at: Date.now(), event, payload });
      return send(event, payload);
    };
  });
const sends = (page) => page.evaluate(() => window.__sends.map((item) => ({ at: item.at, end: item.payload?.end, event: item.event, n: item.payload?.n })));

/** Every animation frame on the page: per ghost id ever seen, the state changes (1 ghost, 2 stroke, 3 both, 0 neither). */
const recordFrames = (page) =>
  page.evaluate(() => {
    const log = {};
    window.__frameLog = log;
    const loop = () => {
      const room = window.__altu.account.live.room;
      const ghosts = new Set(room ? room.ghosts.strokes().map((stroke) => stroke.id) : []);
      for (const id of ghosts) if (!log[id]) log[id] = [];
      const ids = Object.keys(log);
      if (ids.length) {
        const strokes = new Set(window.__altu.account.boards.liveBoard()?.strokes.map((stroke) => stroke.id) ?? []);
        for (const id of ids) {
          const state = (ghosts.has(id) ? 1 : 0) + (strokes.has(id) ? 2 : 0);
          if (log[id].at(-1) !== state) log[id].push(state);
        }
      }
      requestAnimationFrame(loop);
    };
    requestAnimationFrame(loop);
  });

/** Draw slowly with the mouse for `ms`; `during` runs once halfway, before the pen lifts. */
const slowDraw = async (page, x0, y0, ms, during = null) => {
  await page.mouse.move(x0, y0);
  await page.mouse.down();
  const start = Date.now();
  let seen = null;
  for (let i = 1; Date.now() - start < ms; i += 1) {
    await page.mouse.move(x0 + i * 3, y0 + Math.sin(i / 6) * 25);
    await sleep(16);
    if (during && seen === null && Date.now() - start > ms / 2) seen = await during();
  }
  await page.mouse.up();
  return seen;
};

const [ann, bob, vic] = [await newUser("ann"), await newUser("bob"), await newUser("vic")];
try {
  await setConfig({ realtime_tuning: {}, sharing_enabled: true });

  // ── Ann makes a board and shares it: Bob edits, Vic views ──
  const a = await device(ann, "ann");
  await a.page.goto(`${BASE}/app`);
  await ready(a.page);
  await until(() => a.page.evaluate(() => window.__altu.account.sharing.refresh().then(() => window.__altu.account.sharing.enabled)), 10_000, 500);
  const canvas = await a.page.evaluate(() => window.__altu.account.library.create("canvas", "Live", null));
  await sent(a.page);
  await a.page.evaluate(async ([id, editor, viewer]) => {
    const sharing = window.__altu.account.sharing;
    await sharing.saveProfile({ colour: 3, displayName: "Ann Lind" });
    await sharing.api.inviteToNode(id, editor, "editor");
    await sharing.api.inviteToNode(id, viewer, "viewer");
    await sharing.refresh();
  }, [canvas, bob.email, vic.email]);

  const b = await device(bob, "bob");
  const v = await device(vic, "vic");
  for (const [d, name] of [[b, "Bob Berg"], [v, "Vic Vy"]]) {
    await d.page.goto(`${BASE}/app`);
    await ready(d.page);
    await until(() => d.page.evaluate(() => window.__altu.account.sharing.refresh().then(() => window.__altu.account.sharing.getEntries().length > 0)), 10_000, 500);
    await d.page.goto(`${BASE}/c/${canvas}`);
    await profile(d.page, name);
    await d.page.waitForSelector("canvas", { timeout: 15_000 });
  }
  await a.page.goto(`${BASE}/c/${canvas}`);
  await a.page.waitForSelector("canvas");
  const all = [a, b, v];
  check("all three join the board's channel", (await Promise.all(all.map((d) => joined(d.page)))).every(Boolean));
  check("each sees the two others in presence", (await Promise.all(all.map((d) => others(d.page, 2)))).every(Boolean));
  // node_people lists Bob and Vic once they have opened the board; Ann reads it again for unknown people.
  await sleep(1500);

  // ── Bob draws; Ann sees the ghost before pen-up, then the stroke, never both ──
  await recordFrames(a.page);
  await spySends(b.page);
  const midway = await slowDraw(b.page, 300, 300, 1600, () => until(async () => ((await ghostIds(a.page)).length > 0 ? ghostIds(a.page) : null), 1500, 50));
  check("Ann sees Bob's ghost stroke before he lifts the pen", Array.isArray(midway) && midway.length === 1, JSON.stringify(midway));
  const ghostId = midway?.[0];
  const landed = await until(async () => (await strokeIds(a.page)).includes(ghostId), 8000, 50);
  const ghostGone = await until(async () => !(await ghostIds(a.page)).includes(ghostId), 8000, 50);
  const ann1 = await strokeIds(a.page);
  check("the committed stroke arrives with the ghost's id, once", Boolean(landed) && ann1.filter((id) => id === ghostId).length === 1, `${ann1.length} strokes`);
  check("the ghost is gone after the merge", Boolean(ghostGone));
  const frameLog = await a.page.evaluate((id) => window.__frameLog[id], ghostId);
  check("no frame shows the ghost and the committed stroke together, and none shows neither in between", JSON.stringify(frameLog) === "[1,2]", JSON.stringify(frameLog));
  const bobSent = await sends(b.page);
  const live = bobSent.filter((item) => item.event === "live");
  check(
    "Bob sent live batches about every 250 ms, ending with commit, and no cursor while drawing",
    live.length >= 5 && live.at(-1).end === "commit" && live.every((item, i) => item.n === i),
    `${live.length} live, ${bobSent.filter((item) => item.event === "cursor").length} cursor (after pen-up)`
  );
  const drawStart = live[0]?.at ?? 0;
  const drawEnd = live.at(-1)?.at ?? 0;
  check("no cursor between the first batch and the end marker", !bobSent.some((item) => item.event === "cursor" && item.at > drawStart && item.at < drawEnd));
  const viewerGhost = await v.page.evaluate(() => window.__altu.account.boards.liveBoard()?.strokes.length ?? 0);
  check("Vic (viewer) gets the stroke too", viewerGhost >= 1);

  // ── A stroke dropped by a second finger: its ghost goes at once ──
  await b.page.evaluate(() => (window.__sends = []));
  const box = await b.page.locator("canvas").first().boundingBox();
  const touch = (type, id, x, y) =>
    b.page.evaluate(
      ([type, id, x, y]) => {
        const canvas = document.querySelector("canvas");
        canvas.dispatchEvent(new PointerEvent(type, { bubbles: true, clientX: x, clientY: y, isPrimary: id === 11, pointerId: id, pointerType: "touch", buttons: type === "pointerup" ? 0 : 1, pressure: 0.5 }));
      },
      [type, id, x, y]
    );
  const x0 = box.x + 300;
  const y0 = box.y + 500;
  await touch("pointerdown", 11, x0, y0);
  for (let i = 1; i < 50; i += 1) {
    await touch("pointermove", 11, x0 + i * 4, y0 + (i % 5));
    await sleep(16);
  }
  const ghostBefore = await until(async () => ((await ghostIds(a.page)).length > 0 ? ghostIds(a.page) : null), 3000, 50);
  await touch("pointerdown", 12, x0 + 50, y0 + 100);
  const abandonedAt = Date.now();
  const removed = await until(async () => (await ghostIds(a.page)).length === 0, 3000, 20);
  const removedMs = Date.now() - abandonedAt;
  await touch("pointerup", 12, x0 + 50, y0 + 100);
  await touch("pointerup", 11, x0 + 200, y0);
  const bobAbandon = (await sends(b.page)).filter((item) => item.event === "live");
  check(
    "a second finger drops the stroke: Bob sends abandon and Ann's ghost goes at once",
    Array.isArray(ghostBefore) && ghostBefore.length === 1 && Boolean(removed) && removedMs < 1000 && bobAbandon.at(-1)?.end === "abandon",
    `${removedMs} ms, last end ${bobAbandon.at(-1)?.end}`
  );
  await sleep(2500);
  check("the dropped stroke never reaches Ann's board", !(await strokeIds(a.page)).includes(ghostBefore?.[0]));

  // ── A viewer never sends ──
  await spySends(v.page);
  await slowDraw(v.page, 400, 250, 800);
  await v.page.mouse.move(600, 300);
  await sleep(800);
  const vicSent = await sends(v.page);
  check("Vic (viewer) sends nothing while trying to draw and moving", vicSent.length === 0, vicSent.map((item) => item.event).join(","));

  // ── Ghost playback performance on Ann's page: four busy drawers ──
  const perf = await a.page.evaluate(async () => {
    const room = window.__altu.account.live.room;
    const style = { brush: "pen", color: "#ff6060", fill: null, opacity: 1, width: 3 };
    const frames = [];
    let last = performance.now();
    let run = true;
    const tick = (t) => {
      frames.push(t - last);
      last = t;
      if (run) requestAnimationFrame(tick);
    };
    requestAnimationFrame(tick);
    // 4 drawers, 2000 points each over 4 s, batches every 250 ms (straight into the ghosts: the
    // presence and key checks were covered above).
    const start = Date.now();
    for (let n = 0; n < 16; n += 1) {
      for (let d = 0; d < 4; d += 1) {
        const points = [];
        for (let k = 0; k < 125; k += 1) {
          const i = n * 125 + k;
          points.push([100 + d * 150 + Math.sin(i / 40) * 60, 100 + i * 0.3, Math.round(i * 2)]);
        }
        room.ghosts.receive({ end: false, id: `ffffffffffff000${d}`, key: `perf:${d}`, n, points, shape: null, style, ...(n === 0 ? { t0: start } : {}), tip: null, v: 1 });
      }
      room["ghostsChanged"]();
      await new Promise((r) => setTimeout(r, 250));
    }
    await new Promise((r) => setTimeout(r, 600));
    run = false;
    const drawn = room.ghosts.strokes().map((stroke) => stroke.geometry.points.length);
    room.ghosts.clear();
    room["ghostsChanged"]();
    const sorted = frames.slice(5).sort((x, y) => x - y);
    return { drawn, frames: sorted.length, p50: sorted[Math.floor(sorted.length / 2)], p95: sorted[Math.floor(sorted.length * 0.95)], over34: sorted.filter((ms) => ms > 34).length };
  });
  check(
    "four ghosts of 2,000 points play back without dropped frames (headless Chrome)",
    perf.drawn.every((count) => count === 2000) && perf.over34 <= Math.ceil(perf.frames * 0.02),
    `${perf.frames} frames, p50 ${perf.p50?.toFixed(1)} ms, p95 ${perf.p95?.toFixed(1)} ms, ${perf.over34} over 34 ms`
  );

  // ── live_strokes false: strokes appear only on the patch ──
  await setConfig({ realtime_tuning: { live_strokes: false } });
  for (const d of [a, b]) await d.page.evaluate(() => window.__altu.account.live.refresh());
  const off = await until(() => b.page.evaluate(() => window.__altu.account.sharing.tuning.live_strokes === false), 5000);
  check("the tuning reaches the devices with board_access", Boolean(off));
  await spySends(b.page);
  const beforeOff = await strokeIds(a.page);
  const midOff = await slowDraw(b.page, 300, 600, 1200, async () => {
    await sleep(400);
    return { ghosts: (await ghostIds(a.page)).length, strokes: (await strokeIds(a.page)).length };
  });
  const offLanded = await until(async () => (await strokeIds(a.page)).length > beforeOff.length, 8000, 100);
  const offSent = await sends(b.page);
  check(
    "with live_strokes false Ann sees no ghost while Bob draws, Bob sends no live, and the stroke arrives on the patch",
    midOff?.ghosts === 0 && midOff.strokes === beforeOff.length && Boolean(offLanded) && !offSent.some((item) => item.event === "live"),
    `${JSON.stringify(midOff)}, sent ${[...new Set(offSent.map((item) => item.event))].join(",")}`
  );
  check("the channel stays joined (only the stream is off)", (await b.page.evaluate(() => window.__altu.account.live.state)) === "joined");
  await setConfig({ realtime_tuning: before.realtime_tuning ?? {} });

  check("no page errors", errors.length === 0, errors.slice(0, 5).join(" / "));
} finally {
  await browser.close().catch(() => {});
  await setConfig({ realtime_tuning: before.realtime_tuning ?? {}, sharing_enabled: before.sharing_enabled }).catch((error) => console.error("could not restore app_config", error));
  for (const user of [ann, bob, vic]) await user.remove().catch(() => {});
}

const failed = results.filter((result) => !result.ok);
console.log(`\n${results.length - failed.length}/${results.length} passed`);
process.exit(failed.length ? 1 : 0);
