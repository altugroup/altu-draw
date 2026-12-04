// SPDX-License-Identifier: AGPL-3.0-or-later

// Presence, phase 2 (spec/collaboration.md §4.3 `cursor`, §4.6, §6.1, §6.2):
// Ann shares a board with Bob; both open it and see each other's avatar;
// Bob's cursor reaches Ann, at most 2 a second; Ann types in a text box and
// Bob cannot open it ("… is typing"); with the live-editor limit lowered to
// one, Bob only watches until Ann leaves.
//
// Needs the LOCAL stack with Realtime running and a dev server:
//   node server.mjs 3313 & CANVAS_BASE=http://localhost:3313 node presence.mjs
// It turns `sharing_enabled` on (and lowers `share_max_live_editors` for one
// check) and puts both back as they were when it ends, also on failure.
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
const readConfig = async () => (await (await fetch(`${env.API_URL}/rest/v1/app_config?select=sharing_enabled,share_max_live_editors&limit=1`, { headers: admin })).json())[0];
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

const [ann, bob] = [await newUser("ann"), await newUser("bob")];
try {
  await setConfig({ sharing_enabled: true });

  // ── Ann makes a board and shares it with Bob ──
  const a = await device(ann, "ann");
  await a.page.goto(`${BASE}/app`);
  await ready(a.page);
  await until(() => a.page.evaluate(() => window.__altu.account.sharing.refresh().then(() => window.__altu.account.sharing.enabled)), 10_000, 500);
  const canvas = await a.page.evaluate(() => window.__altu.account.library.create("canvas", "Presence", null));
  await sent(a.page);
  await a.page.evaluate(async ([id, email]) => {
    const sharing = window.__altu.account.sharing;
    await sharing.saveProfile({ colour: 3, displayName: "Ann Lind" });
    await sharing.api.inviteToNode(id, email, "editor");
    await sharing.refresh();
  }, [canvas, bob.email]);

  const b = await device(bob, "bob");
  await b.page.goto(`${BASE}/app`);
  await ready(b.page);
  await until(() => b.page.evaluate(() => window.__altu.account.sharing.refresh().then(() => window.__altu.account.sharing.getEntries().length > 0)), 10_000, 500);

  await a.page.goto(`${BASE}/c/${canvas}`);
  await a.page.waitForSelector("canvas");
  await b.page.goto(`${BASE}/c/${canvas}`);
  await profile(b.page, "Bob Berg");
  await b.page.waitForSelector("canvas", { timeout: 15_000 });
  check("both join the board's channel", Boolean(await joined(a.page)) && Boolean(await joined(b.page)));

  // ── Avatars (§6.1): names and colours from node_people ──
  const avatars = async (page) => (await page.locator('[data-testid="presence-avatar"]').allInnerTexts()).join(",");
  const annSees = await until(async () => ((await avatars(a.page)) === "BB" ? "BB" : null), 10_000);
  const bobSees = await until(async () => ((await avatars(b.page)) === "AL" ? "AL" : null), 10_000);
  check("Ann sees Bob's avatar and Bob sees Ann's (not their own)", annSees === "BB" && bobSees === "AL", `${await avatars(a.page)} / ${await avatars(b.page)}`);
  await b.page.locator('[data-testid="presence-avatars"]').click();
  const menu = await until(() => b.page.locator('[data-testid="presence-menu"]').innerText().catch(() => ""), 5000);
  check("the avatar menu names the person, their role, Go to, Where is everyone and People with access", /Ann Lind/.test(menu) && /Owner/.test(menu) && /Go to/.test(menu) && /Where is everyone/.test(menu) && /People with access/.test(menu), menu.replace(/\n/g, " | "));
  await b.page.keyboard.press("Escape");

  // ── Cursors (§4.3): Bob moves for 3 s; Ann gets his arrow; at most 2 a second ──
  await b.page.evaluate(() => {
    const channel = window.__altu.account.live["channel"];
    const send = channel.send.bind(channel);
    window.__cursorSends = [];
    channel.send = (event, payload) => {
      if (event === "cursor") window.__cursorSends.push(Date.now());
      return send(event, payload);
    };
  });
  await a.page.evaluate(() => {
    const room = window.__altu.account.live.room;
    const receive = room.receiveCursor.bind(room);
    window.__cursorGot = [];
    room.receiveCursor = (payload) => {
      window.__cursorGot.push(Date.now());
      return receive(payload);
    };
  });
  await b.page.mouse.move(300, 300);
  const started = Date.now();
  for (let i = 0; Date.now() - started < 3000; i += 1) {
    await b.page.mouse.move(300 + (i % 60) * 8, 300 + (i % 7) * 10);
    await sleep(20);
  }
  const arrow = await until(() => a.page.locator(`[data-testid="presence-cursor"][data-user-id="${bob.id}"]`).count(), 5000);
  check("Bob's cursor arrives on Ann's board with his name", arrow > 0 && /Bob Berg/.test(await a.page.locator('[data-testid="presence-cursor"]').first().innerText()));
  const sends = await b.page.evaluate(() => window.__cursorSends);
  const gaps = sends.slice(1).map((at, i) => at - sends[i]);
  check("cursors respect the throttle: ≤ 2 a second while moving for 3 s", sends.length >= 4 && sends.length <= 8 && gaps.every((gap) => gap >= 450), `${sends.length} sent, gaps ${gaps.join(",")}`);
  const got = await a.page.evaluate(() => window.__cursorGot.length);
  check("Ann receives them", got >= 3 && got <= sends.length, `${got} received`);
  await sleep(1500);
  const quiet = await b.page.evaluate(() => window.__cursorSends.length);
  await sleep(1500);
  check("nothing is sent once the pointer is still", (await b.page.evaluate(() => window.__cursorSends.length)) === quiet);

  // ── Viewport outlines and the overview (§6.1): Ann zooms in; Bob sees where she looks ──
  await a.page.mouse.move(600, 400);
  await a.page.keyboard.down("Control");
  for (let i = 0; i < 4; i += 1) await a.page.mouse.wheel(0, -200);
  await a.page.keyboard.up("Control");
  for (let i = 0; i < 6; i += 1) {
    await a.page.mouse.move(600 + i * 20, 400);
    await sleep(120);
  }
  const outline = await until(() => b.page.locator('[data-testid="presence-outline"]').innerText().catch(() => ""), 8000);
  check("Bob sees Ann's view as an outline with her name", outline.includes("Ann Lind"), outline);
  await b.page.locator('[data-testid="presence-avatars"]').click();
  await b.page.click('[data-testid="presence-where"]');
  const overview = await until(() => b.page.locator('[data-testid="presence-overview"] rect').count(), 5000);
  check("Where is everyone shows the overview with everyone's view", overview >= 2, `${overview} rects`);
  await b.page.locator('[data-testid="presence-overview"] button').click();
  // Back to start for Ann, so the next checks share one camera.
  await a.page.keyboard.down("Control");
  for (let i = 0; i < 4; i += 1) await a.page.mouse.wheel(0, 200);
  await a.page.keyboard.up("Control");

  // ── Soft lock (§6.2): Ann types in a box; Bob cannot open it ──
  await a.page.mouse.move(500, 400);
  await a.page.keyboard.press("t");
  await a.page.waitForSelector("textarea[data-text-id]");
  await a.page.keyboard.type("Ann's notes");
  const textId = await a.page.locator("textarea[data-text-id]").getAttribute("data-text-id");
  const locked = await until(() => b.page.evaluate((id) => window.__altu.account.live.room?.lockOf(id)?.name ?? null, textId), 10_000);
  check("Bob's device knows Ann is typing in the box", locked === "Ann Lind", String(locked));
  const label = await until(() => b.page.locator(`[data-testid="presence-typing"][data-text-id="${textId}"]`).innerText().catch(() => ""), 10_000);
  check("Bob sees “Ann Lind is typing…” on the box", label.includes("Ann Lind is typing"), label);
  await b.page.getByRole("button", { name: "Text", exact: true }).click();
  const box = await until(() => b.page.locator(`[data-text-id="${textId}"]`).first().boundingBox(), 10_000);
  await b.page.mouse.click(box.x + 10, box.y + 8);
  await sleep(300);
  check("Bob cannot enter the box: no editor opens", (await b.page.locator("textarea[data-text-id]").count()) === 0);
  check("… and he is told who is typing", (await b.page.content()).includes("Ann Lind is typing in this box."));
  await a.page.keyboard.press("Escape");
  const freed = await until(() => b.page.evaluate((id) => window.__altu.account.live.room?.lockOf(id) === null, textId), 10_000);
  check("the lock goes when Ann stops editing", Boolean(freed));

  // ── kick (§4.3): a courtesy from the owner's device makes Bob's ask the server ──
  const asked = [];
  b.page.on("request", (request) => {
    if (/rpc\/board_access/.test(request.url())) asked.push(Date.now());
  });
  const kickedAt = Date.now();
  const kicked = await a.page.evaluate((user) => window.__altu.account.live.kick(user, "role"), bob.id);
  const reacted = await until(() => asked.some((at) => at >= kickedAt), 5000, 50);
  check("a kick is sent on the channel and Bob's device calls board_access at once", kicked === true && Boolean(reacted));

  // ── The live-editor limit (§6.1): one place, the owner holds it ──
  await setConfig({ share_max_live_editors: 1 });
  await b.page.reload();
  await b.page.waitForSelector("canvas", { timeout: 15_000 });
  await ready(b.page);
  await b.page.evaluate(() => window.__altu.account.sharing.refresh());
  const limited = await until(() => b.page.locator('[data-testid="share-editor-limit"]').innerText().catch(() => ""), 15_000);
  check("past the limit, Bob gets the notice and the board is read-only", /1 person is editing this board\. You can watch/.test(limited) && (await b.page.locator('[data-testid="read-only-chip"]').count()) === 1, limited);
  await a.page.close();
  const back = await until(async () => (await b.page.locator('[data-testid="share-editor-limit"]').count()) === 0, 20_000, 250);
  check("when Ann leaves, Bob can edit again by himself", Boolean(back) && (await b.page.locator('[data-testid="read-only-chip"]').count()) === 0);

  check("no page errors", errors.length === 0, errors.slice(0, 5).join(" / "));
} finally {
  await browser.close().catch(() => {});
  await setConfig({ share_max_live_editors: before.share_max_live_editors, sharing_enabled: before.sharing_enabled }).catch((error) => console.error("could not restore app_config", error));
  for (const user of [ann, bob]) await user.remove().catch(() => {});
}

const failed = results.filter((result) => !result.ok);
console.log(`\n${results.length - failed.length}/${results.length} passed`);
process.exit(failed.length ? 1 : 0);
