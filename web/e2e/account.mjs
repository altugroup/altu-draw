// SPDX-License-Identifier: AGPL-3.0-or-later

// Accounts and saving to Supabase (docs/PLAN.md §5): sign-in by emailed code,
// the library, boards, pictures and stickers moving between two devices of
// one account, offline work, compaction, the import of data from before
// accounts, a second account seeing nothing, and sign-out.
//
// "Device A" and "device B" are two browser contexts (separate storage)
// signed in to the same account. Needs the local Supabase stack
// (`pnpm db:start`) and `pnpm dev -p 3010`.
import { createHash, randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { BASE, existingUser, latestMail, launch, newUser, readLive, readStored, ready, sent, signedInContext, sleep, stackEnv, syncNow } from "./lib.mjs";

const FIXTURES = resolve(dirname(fileURLToPath(import.meta.url)), "../../fixtures");
const results = [];
const check = (name, ok, detail = "") => {
  results.push({ name, ok });
  console.log(`${ok ? "PASS" : "FAIL"} ${name}${detail ? " — " + detail : ""}`);
};

const browser = await launch();
const errors = [];
const watch = (page, label) => {
  page.on("pageerror", (err) => errors.push(`${label}: ${err}`));
  page.on("console", (m) => {
    // A request failing while a test has the network off is the point.
    if (m.type() === "error" && !/ERR_INTERNET_DISCONNECTED|Failed to fetch|Failed to load resource/.test(m.text())) errors.push(`${label}: ${m.text()}`);
  });
};
const until = async (probe, timeout = 10_000, step = 150) => {
  const end = Date.now() + timeout;
  for (;;) {
    const value = await probe();
    if (value || Date.now() > end) return value;
    await sleep(step);
  }
};
const draw = async (page, points) => {
  const [first, ...rest] = points;
  await page.mouse.move(first[0], first[1]);
  await page.mouse.down();
  for (const [x, y] of rest) await page.mouse.move(x, y, { steps: 3 });
  await page.mouse.up();
};
const strokeIds = async (page) => (await readLive(page)).strokes.map((stroke) => stroke.id);
const openCanvas = async (page, id) => {
  await page.goto(`${BASE}/c/${id}`);
  await page.waitForSelector("canvas");
  await ready(page);
  await sleep(700);
};
const front = (page) => page.evaluate(() => window.dispatchEvent(new Event("focus")));
const canonical = (value) =>
  JSON.stringify(value, (_key, item) => (item && typeof item === "object" && !Array.isArray(item) ? Object.fromEntries(Object.entries(item).sort(([x], [y]) => (x < y ? -1 : 1))) : item));
const same = (a, b) => canonical(a) === canonical(b);
const firstDifference = (a, b) => {
  for (let i = 0; i < Math.max(a.length, b.length); i += 1) if (!same(a[i], b[i])) return `#${i}: ${canonical(a[i])} vs ${canonical(b[i])}`;
  return "";
};

// ── Sign-in with a code sent by email ───────────────────────────────────
const contextA = await browser.newContext({ viewport: { height: 800, width: 1200 } });
await contextA.grantPermissions(["clipboard-read", "clipboard-write"], { origin: BASE });
const a = await contextA.newPage();
watch(a, "A");
await a.goto(BASE + "/app");
await a.getByRole("heading", { name: "Sign in" }).waitFor();
check("signed out, the app shows the sign-in page", (await a.getByRole("button", { name: "New board" }).count()) === 0);
await a.goto(`${BASE}/c/${randomUUID()}`);
await a.getByRole("heading", { name: "Sign in" }).waitFor();
check("a canvas link asks for sign-in too", (await a.locator("canvas").count()) === 0);
const sourceHref = await a.getByRole("link", { name: "Source code" }).getAttribute("href");
check("the sign-in page links to the source code", /^https?:\/\/.+/.test(sourceHref ?? ""), sourceHref);

await a.goto(BASE + "/app");
const email = `ann-${randomUUID().slice(0, 8)}@e2e.test`;
await a.getByLabel("Email").fill(email);
await a.getByRole("button", { name: "Email me a code" }).click();
await a.getByRole("heading", { name: "Enter the code" }).waitFor();
const mail = await until(() => latestMail(email));
const code = /\b(\d{6})\b/.exec(mail?.Subject ?? "")?.[1];
check("the email carries a 6-digit code", !!code && (mail.Text ?? "").includes(code), mail?.Subject);
check("…and no link to click", !/https?:\/\//.test(mail?.Text ?? ""));
const wrong = code === "000000" ? "111111" : "000000";
await a.getByLabel("Code").fill(wrong);
await a.getByRole("button", { name: "Sign in" }).click();
await a.getByRole("alert").waitFor();
check("a wrong code is refused with a message", (await a.getByRole("heading", { name: "Enter the code" }).count()) === 1, await a.getByRole("alert").innerText());
await a.getByLabel("Code").fill(code);
await a.getByRole("button", { name: "Sign in" }).click();
await a.getByText("No boards yet.").waitFor();
check("the right code signs in to an empty library", true);
await a.reload();
await a.getByText("No boards yet.").waitFor();
check("the session survives a reload", (await a.getByRole("heading", { name: "Sign in" }).count()) === 0);
await ready(a);
const userId = await a.evaluate(() => window.__altu.getState().user.id);
const user = await existingUser(userId, email);

// Device B: the same account in another browser.
const contextB = await signedInContext(browser, user);
const b = await contextB.newPage();
watch(b, "B");
await b.goto(BASE + "/app");
await ready(b);
await b.getByText("No boards yet.").waitFor();

// ── The library on two devices ──────────────────────────────────────────
await a.getByRole("button", { name: "New board" }).first().click();
await a.waitForURL(/\/c\//);
const canvasId = decodeURIComponent(a.url().split("/c/")[1]);
await a.waitForSelector("canvas");
await sleep(600);
await sent(a);
await front(b);
check("a canvas created on A appears in B's library", !!(await until(() => b.getByRole("link", { name: "Untitled board" }).count())));

await a.goto(BASE + "/app");
await a.getByRole("link", { name: "Untitled board" }).waitFor();
await a.getByRole("button", { name: "More actions" }).click();
await a.getByRole("menu").getByRole("button", { name: "Rename" }).click();
await a.getByLabel("Name").fill("Lecture 1");
await a.keyboard.press("Enter");
await sent(a);
await front(b);
check("a rename on A reaches B", !!(await until(() => b.getByRole("link", { name: "Lecture 1" }).count())));

await a.getByRole("button", { name: "New folder" }).click();
await a.getByLabel("Name").fill("Maths");
await a.keyboard.press("Enter");
await a.getByRole("link", { name: "Lecture 1" }).locator("xpath=ancestor::*[@data-kind='canvas']").getByRole("button", { name: "More actions" }).click();
await a.getByRole("menu").getByRole("button", { name: "Move to…" }).click();
await a.getByRole("dialog").getByRole("button", { name: "Maths" }).click();
// The library applies a move inside a view transition, a frame or more after
// the click: wait for it before waiting for the outbox to empty.
await a.waitForFunction(() => {
  const items = window.__altu.account.library.getItems();
  return items.find((item) => item.kind === "canvas")?.parentId === items.find((item) => item.kind === "folder")?.id;
});
await sent(a);
await front(b);
const movedOnB = await until(async () => {
  const items = await b.evaluate(() => window.__altu.account.library.getItems());
  const folder = items.find((item) => item.kind === "folder" && item.name === "Maths");
  return folder && items.find((item) => item.kind === "canvas")?.parentId === folder.id;
});
check("a new folder and a move into it reach B", !!movedOnB);
check("…and B's top level now shows only the folder", (await b.getByRole("link", { name: "Maths" }).count()) === 1 && (await b.getByRole("link", { name: "Lecture 1" }).count()) === 0);

// ── A board on two devices ──────────────────────────────────────────────
await openCanvas(a, canvasId);
await draw(a, [[300, 300], [400, 320]]);
await sent(a);
await openCanvas(b, canvasId);
check("a canvas drawn on A opens on B with its stroke", same(await strokeIds(b), await strokeIds(a)) && (await strokeIds(b)).length === 1, String((await strokeIds(b)).length));

await draw(a, [[300, 360], [400, 380]]);
await sent(a);
await front(b);
check("B gets A's next stroke when its tab comes back to the front", !!(await until(async () => (await strokeIds(b)).length === 2, 5000)));

await draw(a, [[300, 420], [400, 440]]);
await sent(a);
const startedWaiting = Date.now();
const onTimer = await until(async () => (await strokeIds(b)).length === 3, 36_000, 500);
check("…and within 30 s on its own while it stays open", !!onTimer, `${Math.round((Date.now() - startedWaiting) / 1000)} s`);

// A change arriving while B is in the middle of a stroke.
await draw(a, [[300, 480], [400, 500]]);
await sent(a);
await b.mouse.move(700, 300);
await b.mouse.down();
await b.mouse.move(740, 320, { steps: 4 });
await syncNow(b);
const midStroke = (await strokeIds(b)).length;
await b.mouse.move(800, 360, { steps: 4 });
await b.mouse.up();
const bBoard = await readLive(b);
const bStroke = bBoard.strokes.at(-1);
check(
  "a change arriving mid-stroke is merged without breaking the stroke being drawn",
  midStroke === 4 && bBoard.strokes.length === 5 && bStroke.geometry.points.length >= 8 && bStroke.geometry.points[0].x === 700 && bStroke.geometry.points.at(-1).x === 800,
  `${midStroke} then ${bBoard.strokes.length}, ${bStroke.geometry.points?.length} points`
);
await sent(b);
await syncNow(a);
check("both devices hold the same strokes in the same order", same(await strokeIds(a), await strokeIds(b)) && (await strokeIds(a)).length === 5);
const storedA = await readStored(a, canvasId);
check("a stroke carries the precision of the zoom it was drawn at (3 at 100%)", storedA.strokes.every((stroke) => stroke.precision === 3), JSON.stringify(storedA.strokes.map((stroke) => stroke.precision)));
check("item ids are 16 hex characters", storedA.strokes.every((stroke) => /^[0-9a-f]{16}$/.test(stroke.id)), storedA.strokes[0].id);

// ── Offline ─────────────────────────────────────────────────────────────
await contextA.setOffline(true);
await draw(a, [[500, 300], [600, 320]]);
await draw(a, [[500, 360], [600, 380]]);
await sleep(2600); // past the 1.5 s save
const offlineState = await a.evaluate(() => window.__altu.getState());
check("offline: the changes wait on the device", offlineState.pending > 0 && offlineState.blocked === "offline", JSON.stringify({ blocked: offlineState.blocked, pending: offlineState.pending }));
await a.getByRole("button", { name: "Account" }).click();
const offlineText = await a.getByTestId("save-state").innerText();
check("…and the account menu says so", /^Offline\./.test(offlineText), offlineText);
await a.keyboard.press("Escape");
await syncNow(b);
check("…and B does not have them yet", (await strokeIds(b)).length === 5);
await a.reload().catch(() => {});
await contextA.setOffline(false);
await openCanvas(a, canvasId);
check("offline edits are still there after the page is opened again", (await strokeIds(a)).length === 7, String((await strokeIds(a)).length));
await sent(a);
await front(b);
check("after reconnecting they reach B", !!(await until(async () => (await strokeIds(b)).length === 7, 8000)), String((await strokeIds(b)).length));

// ── Concurrent edits ────────────────────────────────────────────────────
await draw(a, [[100, 600], [200, 600]]);
await draw(b, [[900, 600], [1000, 600]]);
await Promise.all([sent(a), sent(b)]);
await syncNow(a);
await syncNow(b);
await syncNow(a);
check("strokes drawn on both devices at once all survive, in the same order", same(await strokeIds(a), await strokeIds(b)) && (await strokeIds(a)).length === 9, `${(await strokeIds(a)).length} / ${(await strokeIds(b)).length}`);

// Delete against edit, last writer wins. X is the stroke at y 600 on the
// left, Y the one on the right. Both devices start level.
const idAt = async (page, x) => (await readLive(page)).strokes.find((stroke) => stroke.geometry.points?.[0].y === 600 && stroke.geometry.points[0].x === x).id;
const xId = await idAt(a, 100);
const yId = await idAt(a, 900);
const select = async (page, x, y) => {
  await page.keyboard.press("v");
  await page.mouse.click(x, y);
};
const dragBy = async (page, x, y, dx) => {
  await page.mouse.move(x, y);
  await page.mouse.down();
  await page.mouse.move(x + dx, y, { steps: 4 });
  await page.mouse.up();
};
// X: A deletes it (one write); B moves it twice (the later write).
await select(a, 150, 600);
await a.keyboard.press("Delete");
await select(b, 150, 600);
await dragBy(b, 150, 600, 20);
await dragBy(b, 170, 600, 20);
// Y: A moves it once; B moves it and then deletes it (the later write).
await select(a, 950, 600);
await dragBy(a, 950, 600, 20);
await select(b, 950, 600);
await dragBy(b, 950, 600, -20);
await b.keyboard.press("Delete");
await a.keyboard.press("p");
await b.keyboard.press("p");
await Promise.all([sent(a), sent(b)]);
await syncNow(a);
await syncNow(b);
await syncNow(a);
const [liveA, liveB] = [await readLive(a), await readLive(b)];
const xOnA = liveA.strokes.find((stroke) => stroke.id === xId);
check("delete on A against a later edit on B: the edit wins on both", !!xOnA && xOnA.geometry.points[0].x === 140 && same(xOnA, liveB.strokes.find((stroke) => stroke.id === xId)), JSON.stringify(xOnA?.geometry.points[0]));
check("edit on A against a later delete on B: the delete wins on both", !liveA.strokes.some((stroke) => stroke.id === yId) && !liveB.strokes.some((stroke) => stroke.id === yId));
check("…and the two boards are the same", same(liveA.strokes, liveB.strokes) && liveA.strokes.length === 8, `${liveA.strokes.length} / ${liveB.strokes.length} ${firstDifference(liveA.strokes, liveB.strokes)}`);

// ── Leaving the page ────────────────────────────────────────────────────
const a2 = await contextA.newPage();
watch(a2, "A2");
await openCanvas(a2, canvasId);
await draw(a2, [[500, 480], [600, 500]]);
await a2.close(); // well inside the 1.5 s save delay
check("a stroke drawn just before the tab closes still reaches the server", !!(await until(async () => (await syncNow(b), (await strokeIds(b)).length === 9), 8000, 500)), String((await strokeIds(b)).length));
await syncNow(a);

// ── Pictures ────────────────────────────────────────────────────────────
const picture = await a.evaluate(async () => {
  const canvas = document.createElement("canvas");
  canvas.width = 400;
  canvas.height = 200;
  const ctx = canvas.getContext("2d");
  ctx.fillStyle = "#2060e0";
  ctx.fillRect(0, 0, 400, 200);
  ctx.fillStyle = "#ffffff";
  ctx.fillRect(20, 20, 60, 60);
  return canvas.toDataURL("image/png").split(",")[1];
});
const paste = (page, b64) =>
  page.evaluate((data) => {
    const dt = new DataTransfer();
    dt.items.add(new File([Uint8Array.from(atob(data), (c) => c.charCodeAt(0))], "picture.png", { type: "image/png" }));
    document.dispatchEvent(new ClipboardEvent("paste", { bubbles: true, clipboardData: dt }));
  }, picture);
await paste(a);
await until(async () => (await readLive(a)).images.length === 1);
await paste(a);
await until(async () => (await readLive(a)).images.length === 2);
await a.keyboard.press("Escape");
await sent(a);
const imagesA = (await readLive(a)).images;
const file = imagesA[0]?.file;
check("an opaque PNG is stored as a JPEG named by its SHA-256", imagesA.length === 2 && file?.format === "jpeg" && /^[0-9a-f]{64}$/.test(file.hash) && file.width === 400 && file.height === 200, JSON.stringify(file));
const stored = await user.admin(`/storage/v1/object/list/files`, { body: { limit: 100, prefix: userId }, method: "POST" });
check("the same picture pasted twice is stored once", stored.json?.length === 1 && stored.json[0].name === `${file.hash}.jpg`, JSON.stringify(stored.json?.map((entry) => entry.name)));
const download = await fetch(`${stackEnv().API_URL}/storage/v1/object/authenticated/files/${userId}/${file.hash}.jpg`, { headers: { apikey: stackEnv().ANON_KEY, authorization: `Bearer ${(await user.session()).access_token}` } });
const downloaded = Buffer.from(await download.arrayBuffer());
check("the stored bytes hash to the file's name", createHash("sha256").update(downloaded).digest("hex") === file.hash, `${downloaded.length} bytes`);
const fileRows = await user.rest(`/rest/v1/board_files?board_id=eq.${canvasId}&select=hash,ext,byte_size`);
check("the board has one board_files row for it", fileRows.json?.length === 1 && fileRows.json[0].hash === file.hash && fileRows.json[0].byte_size === downloaded.length, JSON.stringify(fileRows.json));
await syncNow(b);
const imagesB = (await readLive(b)).images;
check("the picture shows up on B", imagesB.length === 2 && imagesB.every((image) => image.file.hash === file.hash));
const shown = await until(
  () =>
    b.evaluate((image) => {
      const pixel = document.querySelector("canvas").getContext("2d").getImageData(Math.round((image.x + image.width * 0.3) * devicePixelRatio), Math.round((image.y + image.height * 0.1) * devicePixelRatio), 1, 1).data;
      return pixel[2] > 150 && pixel[0] < 100;
    }, imagesB[0]),
  8000
);
check("…downloaded and drawn there", !!shown, JSON.stringify(await b.evaluate((image) => ({ dpr: devicePixelRatio, image: { h: image.height, w: image.width, x: image.x, y: image.y }, pixel: [...document.querySelector("canvas").getContext("2d").getImageData(Math.round((image.x + image.width * 0.3) * devicePixelRatio), Math.round((image.y + image.height * 0.1) * devicePixelRatio), 1, 1).data], camera: window.__altu.account.boards.liveBoard().images.length }), imagesB[0])));
check("…and kept in B's device cache", await b.evaluate(async (hash) => (await window.__altu.account.db.keys("files")).includes(hash), file.hash));

// ── Stickers ────────────────────────────────────────────────────────────
await select(a, 350, 310);
await a.getByRole("button", { name: "Save as sticker" }).click();
await a.getByRole("button", { name: "Saved as sticker 1" }).waitFor();
await a.keyboard.press("Escape");
await a.keyboard.press("p");
await sent(a);
await syncNow(b);
check("a sticker saved on A is in B's account", (await b.evaluate(() => window.__altu.account.stickers.list().length)) === 1);
await b.getByRole("button", { name: "Stickers" }).click();
check("…and in B's sticker drawer as number 1", (await b.getByRole("button", { name: "Place sticker 1 on the board" }).count()) === 1);
await b.getByRole("button", { name: "Place sticker 1 on the board" }).hover();
await b.locator("[aria-label='Delete sticker']").first().click();
await b.keyboard.press("Escape");
await sent(b);
await syncNow(a);
check("deleting it on B removes it on A", (await a.evaluate(() => window.__altu.account.stickers.list().length)) === 0);

// ── Compaction ──────────────────────────────────────────────────────────
const boardRow = async () => (await user.rest(`/rest/v1/boards?id=eq.${canvasId}&select=head_seq,snapshot_seq,patch_bytes`)).json[0];
const before = await boardRow();
check("before 100 patches the board has no snapshot", before.snapshot_seq === 0 && before.head_seq > 0, JSON.stringify(before));
await a.keyboard.press("p");
for (let i = 0; before.head_seq + i < 101; i += 1) {
  const x = 60 + (i % 40) * 12;
  const y = 700 + Math.floor(i / 40) * 12;
  await draw(a, [[x, y], [x + 6, y + 4]]);
  await a.evaluate(() => window.__altu.account.boards.saveNow(false));
  await sent(a);
}
const compacted = await until(async () => {
  const row = await boardRow();
  return row.snapshot_seq >= 100 ? row : null;
}, 10_000);
const patchesLeft = (await user.rest(`/rest/v1/board_patches?board_id=eq.${canvasId}&select=seq`)).json;
check("past 100 patches the board is written back as one snapshot", !!compacted && patchesLeft.every((patch) => patch.seq > compacted.snapshot_seq) && compacted.patch_bytes < 2000, JSON.stringify({ compacted, left: patchesLeft.length }));
await syncNow(b);
check("B catches up through the snapshot to the same board", same(await strokeIds(a), await strokeIds(b)) && same((await readLive(a)).images, (await readLive(b)).images), `${(await strokeIds(a)).length} / ${(await strokeIds(b)).length} ${firstDifference(await strokeIds(a), await strokeIds(b))} ${firstDifference((await readLive(a)).images, (await readLive(b)).images)}`);
await b.keyboard.press("p");
await draw(b, [[900, 200], [1000, 220]]);
await sent(b);
await syncNow(a);
check("saving goes on after it", same(await strokeIds(a), await strokeIds(b)) && (await boardRow()).head_seq === compacted.snapshot_seq + 1 + (patchesLeft.length), JSON.stringify(await boardRow()));
const contextC = await signedInContext(browser, user);
const c = await contextC.newPage();
watch(c, "C");
await openCanvas(c, canvasId);
check("a device that has never seen the board opens it complete", same(await strokeIds(c), await strokeIds(a)) && (await readLive(c)).images.length === 2, String((await strokeIds(c)).length));
await contextC.close();

// ── Deleting a canvas ───────────────────────────────────────────────────
await b.goto(`${BASE}/app`);
await b.getByRole("link", { name: "Maths" }).click();
await b.getByRole("link", { name: "Lecture 1" }).waitFor();
await b.getByRole("button", { name: "More actions" }).click();
await b.getByRole("menu").getByRole("button", { name: "Delete" }).click();
await b.getByRole("dialog").getByRole("button", { name: "Delete" }).click();
await b.getByTestId("undo-toast").waitFor(); // the delete is applied in a view transition, after the click
await sent(b);
await front(a);
check("a canvas deleted on B closes on A with a notice", !!(await until(() => a.getByRole("heading", { name: "This board was deleted" }).count(), 8000)));
const trashed = (await user.rest(`/rest/v1/library_nodes?id=eq.${canvasId}&select=deleted`)).json;
check("on the server it is in the trash, not gone", trashed.length === 1 && trashed[0].deleted === true, JSON.stringify(trashed));
const keptFile = await user.admin(`/storage/v1/object/list/files`, { body: { limit: 100, prefix: userId }, method: "POST" });
check("…and its picture is kept while it is there", keptFile.json?.length === 1);

// ── A second account ────────────────────────────────────────────────────
// A canvas of Ann's that still exists, with something on it.
await a.goto(BASE + "/app");
await a.getByRole("button", { name: "New board" }).first().click();
await a.waitForURL(/\/c\//);
const privateId = decodeURIComponent(a.url().split("/c/")[1]);
await a.waitForSelector("canvas");
await sleep(600);
await draw(a, [[300, 300], [400, 320]]);
await sent(a);
const bob = await newUser("bob");
const contextBob = await signedInContext(browser, bob);
const bobPage = await contextBob.newPage();
watch(bobPage, "Bob");
await bobPage.goto(BASE + "/app");
await ready(bobPage);
await bobPage.getByText("No boards yet.").waitFor();
check("another account's library is empty", (await bobPage.evaluate(() => window.__altu.account.library.getItems().length)) === 0);
await bobPage.goto(`${BASE}/c/${privateId}`);
// With sharing on, an unreachable board shows "You need access" (spec/collaboration.md §1.4).
const sharingOn = await (async () => {
  const env = stackEnv();
  const response = await fetch(`${env.API_URL}/rest/v1/app_config?select=sharing_enabled&limit=1`, { headers: { apikey: env.SERVICE_ROLE_KEY, authorization: `Bearer ${env.SERVICE_ROLE_KEY}` } });
  const rows = response.ok ? await response.json() : [];
  return rows[0]?.sharing_enabled === true;
})();
const noAccessHeading = sharingOn ? "You need access" : "Board not found";
check("opening the first account's canvas link shows 'Board not found' (sharing off) or 'You need access' (sharing on)", !!(await until(() => bobPage.getByRole("heading", { name: noAccessHeading }).count(), 8000)) && (await bobPage.locator("canvas").count()) === 0, sharingOn ? "sharing on" : "sharing off");
const bobNodes = await bob.rest(`/rest/v1/library_nodes?id=eq.${privateId}&select=id`);
const bobChanges = await bob.rest(`/rest/v1/rpc/board_changes_b64`, { body: { p_after_seq: 0, p_board_id: privateId }, method: "POST" });
const bobFile = await bob.rest(`/storage/v1/object/authenticated/files/${userId}/${file.hash}.jpg`);
check("the server gives it nothing of the first account's: rows, board changes or files", bobNodes.json?.length === 0 && bobChanges.json?.length === 0 && bobFile.status >= 400, JSON.stringify({ changes: bobChanges.json, file: bobFile.status, nodes: bobNodes.json }));
await contextBob.close();
await bob.remove();

// ── Data from before accounts ───────────────────────────────────────────
const legacy = JSON.parse(readFileSync(resolve(FIXTURES, "legacy/board-v1.json"), "utf8"));
const carol = await newUser("carol");
const seedLegacy = (page) =>
  page.evaluate(async (board) => {
    const db = await new Promise((res, rej) => {
      const open = indexedDB.open("altu-canvas", 1);
      open.onupgradeneeded = () => {
        for (const name of ["kv", "boardMeta", "boardSnapshot"]) open.result.createObjectStore(name);
      };
      open.onsuccess = () => res(open.result);
      open.onerror = () => rej(open.error);
    });
    const tx = db.transaction(["kv", "boardMeta", "boardSnapshot"], "readwrite");
    tx.objectStore("kv").put({ clock: 2, records: [
      { c: 1, d: { createdAt: 1000, name: "School", parentId: null }, id: "old-folder", k: "folder", p: "dev" },
      { c: 2, d: { createdAt: 2000, name: "Old notes", parentId: "old-folder" }, id: board.id, k: "canvas", p: "dev" },
    ] }, "library");
    tx.objectStore("kv").put([{ createdAt: 5, height: 20, id: "old-sticker", images: [], number: 1, strokes: [board.snapshot.strokes[0]], texts: [], width: 20 }], "stickers");
    tx.objectStore("boardMeta").put(board.meta, board.id);
    tx.objectStore("boardSnapshot").put(board.snapshot, board.id);
    await new Promise((res) => (tx.oncomplete = res));
    db.close();
  }, legacy);
const importOn = async () => {
  const context = await browser.newContext({ viewport: { height: 800, width: 1200 } });
  const page = await context.newPage();
  watch(page, "legacy");
  await page.goto(BASE + "/app");
  await page.getByRole("heading", { name: "Sign in" }).waitFor();
  await seedLegacy(page);
  const session = await carol.session();
  await page.evaluate((value) => localStorage.setItem("altu-draw-auth", value), JSON.stringify(session));
  await page.reload();
  await ready(page);
  await until(() => page.evaluate(() => localStorage.getItem("altu-draw.legacy-imported") !== null), 15_000);
  await sent(page);
  return { context, page };
};
const first = await importOn();
const importedItems = await first.page.evaluate(() => window.__altu.account.library.getItems());
const importedCanvas = importedItems.find((item) => item.kind === "canvas");
const importedFolder = importedItems.find((item) => item.kind === "folder");
check("old local canvases and folders are imported into the account on first sign-in", importedItems.length === 2 && importedCanvas?.name === "Old notes" && importedFolder?.name === "School" && importedCanvas.parentId === importedFolder.id, JSON.stringify(importedItems.map((item) => item.name)));
const importedBoard = await readStored(first.page, importedCanvas.id, 0);
check(
  "the old board comes over whole: strokes, text and its picture as a file",
  importedBoard.strokes.length === legacy.snapshot.strokes.length && importedBoard.texts.length === legacy.snapshot.texts.length && importedBoard.images.length === 1 && /^[0-9a-f]{64}$/.test(importedBoard.images[0].file.hash),
  `${importedBoard.strokes.length} strokes, ${importedBoard.texts.length} texts, ${importedBoard.images.length} images`
);
check("old stickers come too", (await first.page.evaluate(() => window.__altu.account.stickers.list().map((sticker) => sticker.number))).join() === "1");
const oldStill = await first.page.evaluate(async (id) => {
  const db = await new Promise((res) => (indexedDB.open("altu-canvas").onsuccess = (event) => res(event.target.result)));
  const get = (store, key) => new Promise((res) => (db.transaction(store).objectStore(store).get(key).onsuccess = (event) => res(event.target.result)));
  return { library: (await get("kv", "library"))?.records.length, strokes: (await get("boardSnapshot", id))?.strokes.length };
}, legacy.id);
check("the old local data is left untouched", oldStill.library === 2 && oldStill.strokes === legacy.snapshot.strokes.length, JSON.stringify(oldStill));
// A second device with the same old data, signing in to the same account.
const second = await importOn();
await syncNow(second.page);
const carolNodes = (await carol.rest(`/rest/v1/library_nodes?select=id,name`)).json;
const carolPatches = (await carol.rest(`/rest/v1/board_patches?board_id=eq.${importedCanvas.id}&select=seq`)).json;
const carolStickers = (await carol.rest(`/rest/v1/stickers?select=id`)).json;
check("a second device importing the same old data makes no duplicates", carolNodes.length === 2 && carolPatches.length === 1 && carolStickers.length === 1 && (await second.page.evaluate(() => window.__altu.account.library.getItems().length)) === 2, JSON.stringify({ nodes: carolNodes.length, patches: carolPatches.length, stickers: carolStickers.length }));
await second.page.reload();
await ready(second.page);
await sleep(1500);
check("the import runs once per device", (await carol.rest(`/rest/v1/board_patches?board_id=eq.${importedCanvas.id}&select=seq`)).json.length === 1);
await first.context.close();
await second.context.close();
await carol.remove();

// ── Sign-out ────────────────────────────────────────────────────────────
await a.goto(BASE + "/app");
await ready(a);
await a.getByRole("button", { name: "Account" }).click();
check("the account menu shows who is signed in", (await a.getByRole("dialog", { name: "Account" }).innerText()).includes(email));
await a.getByRole("button", { name: "Sign out…" }).click();
await a.getByRole("button", { name: "Sign out", exact: true }).click();
await a.getByRole("heading", { name: "Sign in" }).waitFor();
const left = await a.evaluate(async (uid) => ({
  clipboard: localStorage.getItem("altu-canvas-clipboard"),
  databases: (await indexedDB.databases()).map((db) => db.name).filter((name) => name.includes(uid)),
  session: localStorage.getItem("altu-draw-auth"),
  user: localStorage.getItem("altu-draw.user"),
}), userId);
check("sign-out removes the session and this device's copy of the account", left.session === null && left.user === null && left.clipboard === null && left.databases.length === 0, JSON.stringify(left));
await a.reload();
await a.getByRole("heading", { name: "Sign in" }).waitFor();
check("…and stays signed out after a reload", true);
await b.reload();
await ready(b);
check("the other device stays signed in", (await b.getByRole("heading", { name: "Sign in" }).count()) === 0 && (await b.evaluate(() => window.__altu.getState().user !== null)));

// ── The codec in a real browser ─────────────────────────────────────────
const page = JSON.parse(readFileSync(resolve(FIXTURES, "boards/handwriting-page.json"), "utf8"));
await b.goto(BASE + "/dev/codec");
await b.waitForFunction(() => "__codec" in window);
const timing = await b.evaluate((content) => window.__codec.measure(content), { images: page.images, strokes: page.strokes, texts: page.texts });
console.log(`codec in Chrome, handwriting-page (${timing.records} items): ${JSON.stringify(timing)}`);
check(
  "a page of handwriting encodes and decodes in the browser, byte for byte, in well under a frame budget of 100 ms",
  timing.roundTrip && timing.records === page.strokes.length && timing.encodeMs < 100 && timing.decodeMs < 100 && timing.packMs < 200 && timing.unpackMs < 200,
  `encode ${timing.encodeMs.toFixed(1)} ms, decode ${timing.decodeMs.toFixed(1)} ms, deflate+encode ${timing.packMs.toFixed(1)} ms, inflate+decode ${timing.unpackMs.toFixed(1)} ms; ${timing.canonicalBytes} → ${timing.packedBytes} bytes`
);

check("no page errors", errors.length === 0, errors.slice(0, 5).join(" | "));

await browser.close();
await user.remove();
const failed = results.filter((r) => !r.ok);
console.log(`\n${results.length - failed.length}/${results.length} passed`);
process.exit(failed.length ? 1 : 0);
