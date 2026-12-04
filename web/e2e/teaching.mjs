// SPDX-License-Identifier: AGPL-3.0-or-later

// Teaching tools, phase 4 (spec/collaboration.md §7): Ann (owner) shares a
// board with Vic (viewer). Vic follows Ann and his camera follows her pans,
// until he scrolls; Ann brings everyone here; Ann's laser trail and ping
// reach Vic; Vic reacts on the audience topic and Ann sees the bubble on his
// avatar; Ann pins a comment, Vic sees it with her name and cannot reply;
// resolved, it is hidden.
//
// Needs the LOCAL stack with Realtime running and a dev server:
//   node server.mjs 3347 & CANVAS_BASE=http://localhost:3347 node teaching.mjs
// It turns `sharing_enabled` on and puts it back as it was when it ends,
// also on failure.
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
const readConfig = async () => (await (await fetch(`${env.API_URL}/rest/v1/app_config?select=sharing_enabled&limit=1`, { headers: admin })).json())[0];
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

const [ann, vic] = [await newUser("ann"), await newUser("vic")];
try {
  await setConfig({ sharing_enabled: true });

  // ── Ann makes a board and shares it with Vic as a viewer ──
  const a = await device(ann, "ann");
  await a.page.goto(`${BASE}/app`);
  await ready(a.page);
  await until(() => a.page.evaluate(() => window.__altu.account.sharing.refresh().then(() => window.__altu.account.sharing.enabled)), 10_000, 500);
  const canvas = await a.page.evaluate(() => window.__altu.account.library.create("canvas", "Lecture", null));
  await sent(a.page);
  await a.page.evaluate(async ([id, email]) => {
    const sharing = window.__altu.account.sharing;
    await sharing.saveProfile({ colour: 3, displayName: "Ann Lind" });
    await sharing.api.inviteToNode(id, email, "viewer");
    await sharing.refresh();
  }, [canvas, vic.email]);

  const v = await device(vic, "vic");
  await v.page.goto(`${BASE}/app`);
  await ready(v.page);
  await until(() => v.page.evaluate(() => window.__altu.account.sharing.refresh().then(() => window.__altu.account.sharing.getEntries().length > 0)), 10_000, 500);

  await a.page.goto(`${BASE}/c/${canvas}`);
  await a.page.waitForSelector("canvas");
  await v.page.goto(`${BASE}/c/${canvas}`);
  await profile(v.page, "Vic Viewer");
  await v.page.waitForSelector("canvas", { timeout: 15_000 });
  check("both join the board's channel", Boolean(await joined(a.page)) && Boolean(await joined(v.page)));
  const audience = (page) => until(() => page.evaluate(() => window.__altu.account.live.teaching?.canReact === true), 15_000);
  check("both join the audience topic (§7.5), the viewer too", Boolean(await audience(a.page)) && Boolean(await audience(v.page)));
  await until(async () => (await a.page.locator('[data-testid="presence-avatar"]').count()) === 1 && (await v.page.locator('[data-testid="presence-avatar"]').count()) === 1, 10_000);

  // ── Follow (§7.1): Vic follows Ann from the avatar menu ──
  await v.page.locator('[data-testid="presence-avatars"]').click();
  await v.page.locator('[data-testid="presence-follow"]').click();
  const followChip = await until(() => v.page.locator('[data-testid="follow-chip"]').innerText().catch(() => ""), 5000);
  check("Vic sees “Following Ann Lind · Stop”", /Following Ann Lind/.test(followChip) && /Stop/.test(followChip), followChip);
  const leaderChip = await until(() => a.page.locator('[data-testid="leader-chip"]').innerText().catch(() => ""), 10_000);
  check("Ann sees “1 following you”", leaderChip === "1 following you", leaderChip);

  // Ann pans far away with the pointer never on the board: Vic's view follows.
  const centreOf = (page) =>
    page.evaluate(() => {
      const surface = document.querySelector("[data-board-surface]");
      const box = surface.getBoundingClientRect();
      const engine = window.__altuEngine;
      const camera = engine?.camera;
      return camera ? { x: (box.width / 2 - camera.x) / camera.zoom, y: (box.height / 2 - camera.y) / camera.zoom, zoom: camera.zoom } : null;
    });
  await a.page.evaluate(() => window.__altuEngine.setCamera({ x: -3000, y: -2000, zoom: 1 }));
  const followed = await until(async () => {
    const [annC, vicC] = [await centreOf(a.page), await centreOf(v.page)];
    return annC && vicC && Math.abs(annC.x - vicC.x) < 2 && Math.abs(annC.y - vicC.y) < 2 ? { annC, vicC } : null;
  }, 10_000, 200);
  check("Vic's camera moves to Ann's view (centre within 2 units)", Boolean(followed), JSON.stringify(followed ?? [await centreOf(a.page), await centreOf(v.page)]));

  // Vic scrolls: following stops, and Ann's chip goes.
  await v.page.mouse.move(600, 400);
  await v.page.mouse.wheel(0, 200);
  const stopped = await until(async () => (await v.page.locator('[data-testid="follow-chip"]').count()) === 0, 5000);
  const chipGone = await until(async () => (await a.page.locator('[data-testid="leader-chip"]').count()) === 0, 10_000);
  check("scrolling stops following; Ann's chip goes", Boolean(stopped) && Boolean(chipGone));

  // ── Bring everyone here (§7.2) ──
  await a.page.evaluate(() => window.__altuEngine.setCamera({ x: 500, y: 300, zoom: 2 }));
  await sleep(700);
  await a.page.locator('[data-testid="presence-avatars"]').click();
  await a.page.locator('[data-testid="presence-bring-everyone"]').click();
  const annToast = await until(() => a.page.locator('[data-testid="teaching-toast"]').innerText().catch(() => ""), 5000);
  const vicToast = await until(() => v.page.locator('[data-testid="teaching-toast"]').innerText().catch(() => ""), 10_000);
  check("Ann sees “Everyone is following you”", annToast === "Everyone is following you", annToast);
  check("Vic follows Ann with the summon toast", /Ann Lind brought everyone here\. Pan to look around on your own\./.test(vicToast) && (await v.page.locator('[data-testid="follow-chip"]').count()) === 1, vicToast);
  const summoned = await until(async () => {
    const [annC, vicC] = [await centreOf(a.page), await centreOf(v.page)];
    return annC && vicC && Math.abs(annC.x - vicC.x) < 2 && Math.abs(annC.y - vicC.y) < 2;
  }, 10_000, 200);
  check("Vic's view moves to Ann's summoned view", Boolean(summoned));

  // ── Laser and ping (§7.3, §7.4) ──
  await v.page.evaluate(() => {
    const teaching = window.__altu.account.live.teaching;
    const receive = teaching.receive.bind(teaching);
    window.__got = [];
    teaching.receive = (event, payload) => {
      window.__got.push({ event, payload });
      return receive(event, payload);
    };
  });
  await a.page.locator('[aria-label="More tools"]').click();
  await a.page.getByRole("button", { name: "Laser" }).click();
  await a.page.mouse.move(400, 400);
  await a.page.mouse.down();
  for (let i = 1; i <= 12; i += 1) {
    await a.page.mouse.move(400 + i * 15, 400 + i * 5);
    await sleep(25);
  }
  await a.page.mouse.up();
  const lasers = await until(() => v.page.evaluate(() => window.__got.filter((m) => m.event === "laser")).then((list) => (list.some((m) => m.payload.end === "commit") ? list : null)), 10_000);
  check(
    "Ann's laser trail reaches Vic and ends with “commit”",
    Array.isArray(lasers) && lasers[0].payload.n === 0 && typeof lasers[0].payload.t0 === "number",
    Array.isArray(lasers) ? `${lasers.length} batches, ${lasers.reduce((n, m) => n + m.payload.points.length, 0)} points` : "none"
  );
  const annStrokes = await a.page.evaluate(() => window.__altuEngine.board.strokes.length);
  check("the laser stores nothing on the board", annStrokes === 0, String(annStrokes));
  await a.page.mouse.move(700, 300);
  await a.page.mouse.down();
  await sleep(800);
  await a.page.mouse.up();
  const ping = await until(() => v.page.evaluate(() => window.__got.find((m) => m.event === "ping")?.payload ?? null), 5000);
  check("a press held still sends a ping that reaches Vic", Boolean(ping) && typeof ping.x === "number", JSON.stringify(ping));

  // ── Reactions (§7.5): the viewer reacts, Ann sees the bubble on his avatar ──
  await v.page.locator('[data-testid="react-button"]').click();
  await v.page.locator('[data-testid="react-thumbs"]').click();
  const bubble = await until(() => a.page.locator('[data-testid="reaction-bubble"]').getAttribute("data-reaction").catch(() => null), 10_000);
  check("Ann sees 👍 on Vic's avatar", bubble === "thumbs", String(bubble));
  const own = await v.page.locator('[data-testid="own-reaction"]').getAttribute("data-reaction").catch(() => null);
  check("Vic sees his own reaction on the button", own === "thumbs");
  const gone = await until(async () => (await a.page.locator('[data-testid="reaction-bubble"]').count()) === 0, 6000, 200);
  check("the bubble goes after REACTION_MS", Boolean(gone));

  // ── Comment pins (§7.6) ──
  await a.page.locator('[aria-label="More tools"]').click();
  await a.page.getByRole("button", { name: "Comment", exact: true }).click();
  await a.page.mouse.click(500, 500);
  await a.page.locator('[data-testid="comment-composer-field"]').fill("Look at this step");
  await a.page.locator('[data-testid="comment-composer-submit"]').click();
  const annPins = await until(async () => ((await a.page.locator('[data-testid="comment-pin"]').count()) === 1 ? 1 : 0), 5000);
  check("Ann posts a pin", annPins === 1);
  await sent(a.page);
  // Vic still follows Ann, so the pin is in his view too.
  const vicPin = await until(() => v.page.locator('[data-testid="comment-pin"]').getAttribute("aria-label").catch(() => null), 15_000, 250);
  check("Vic sees the pin, named “Comment by Ann Lind”", vicPin === "Comment by Ann Lind", String(vicPin));
  await v.page.locator('[data-testid="comment-pin"]').click();
  const thread = await until(() => v.page.locator('[data-testid="comment-thread"]').innerText().catch(() => ""), 5000);
  check("the thread shows the text and author", /Look at this step/.test(thread) && /Ann Lind/.test(thread), thread.replace(/\n/g, " | "));
  check("a viewer cannot reply, resolve, edit or delete", (await v.page.locator('[data-testid="comment-reply-field"], [data-testid="comment-resolve"], [data-testid="comment-edit"], [data-testid="comment-delete"]').count()) === 0);
  const exported = await a.page.evaluate(() => window.__altuEngine.board.strokes.length + window.__altuEngine.board.texts.length);
  check("the pin is no board stroke or text", exported === 0);

  await a.page.locator('[data-testid="comment-pin"]').click();
  await a.page.locator('[data-testid="comment-resolve"]').click();
  await sent(a.page);
  const hidden = await until(async () => (await v.page.locator('[data-testid="comment-pin"]').count()) === 0, 15_000, 250);
  check("resolved, the pin is hidden for Vic", Boolean(hidden));
  await v.page.locator('[aria-label="More tools"]').click();
  await v.page.getByRole("button", { name: "Show resolved comments" }).click();
  const shownResolved = await until(() => v.page.locator('[data-testid="comment-pin"][data-resolved]').count(), 5000);
  await v.page.getByRole("button", { name: "Show resolved comments" }).click();
  const hiddenAgain = await until(async () => (await v.page.locator('[data-testid="comment-pin"]').count()) === 0, 5000);
  await v.page.keyboard.press("Escape");
  check("Show resolved comments shows it, marked resolved; off again hides it", shownResolved === 1 && Boolean(hiddenAgain), String(shownResolved));

  check("no page errors", errors.length === 0, errors.slice(0, 5).join(" / "));
} finally {
  await browser.close().catch(() => {});
  await setConfig({ sharing_enabled: before.sharing_enabled }).catch((error) => console.error("could not restore app_config", error));
  for (const user of [ann, vic]) await user.remove().catch(() => {});
}

const failed = results.filter((result) => !result.ok);
console.log(`\n${results.length - failed.length}/${results.length} passed`);
process.exit(failed.length ? 1 : 0);
