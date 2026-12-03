// SPDX-License-Identifier: AGPL-3.0-or-later

// One account on the web app and on the iPad app (docs/PLAN.md §7, phase 7a):
// a board drawn in the browser opens on the iPad with its stroke, the iPad
// adds to it and makes a board of its own, and the browser shows both.
//
//   node ios/e2e-web.mjs
//
// Needs the local Supabase stack (`pnpm db:start`), the web app on
// CANVAS_BASE (default http://localhost:3010, `pnpm --filter altu-canvas dev
// -p 3010` against the local stack), a booted iPad simulator (IOS_SIMULATOR),
// and the Xcode project (`pnpm ios:generate`). The browser signs in with the
// emailed code read from Mailpit; the iPad half is
// CanvasUITests/WebRoundTripTests, which signs in to the same account the
// same way. No service-role key is used.

import { spawnSync } from "node:child_process";
import { randomUUID } from "node:crypto";
import { dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { BASE, launch, readLive, ready, sent, sleep, syncNow } from "../web/e2e/lib.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const MAILPIT = process.env.MAILPIT_URL ?? "http://127.0.0.1:44324";
const SIMULATOR = process.env.IOS_SIMULATOR ?? "iPad Pro 13-inch (M5)";

let failed = 0;
const check = (name, ok, detail = "") => {
  if (!ok) failed += 1;
  console.log(`${ok ? "PASS" : "FAIL"} ${name}${detail ? " — " + detail : ""}`);
};
const until = async (probe, timeout = 15_000, step = 200) => {
  const end = Date.now() + timeout;
  for (;;) {
    const value = await probe();
    if (value || Date.now() > end) return value;
    await sleep(step);
  }
};
const latestMail = async (to) => {
  const list = await (await fetch(`${MAILPIT}/api/v1/search?query=${encodeURIComponent(`to:${to}`)}`)).json();
  const first = list.messages?.[0];
  return first ? (await fetch(`${MAILPIT}/api/v1/message/${first.ID}`)).json() : null;
};
const draw = async (page, points) => {
  const [first, ...rest] = points;
  await page.mouse.move(first[0], first[1]);
  await page.mouse.down();
  for (const [x, y] of rest) await page.mouse.move(x, y, { steps: 3 });
  await page.mouse.up();
};

const browser = await launch();
const context = await browser.newContext({ viewport: { height: 800, width: 1200 } });
const page = await context.newPage();
const errors = [];
page.on("pageerror", (error) => errors.push(String(error)));

// ── The web: sign in, make a board, draw ────────────────────────────────
const email = `round-${randomUUID().slice(0, 8)}@e2e.test`;
await page.goto(BASE + "/app");
await page.getByLabel("Email").fill(email);
await page.getByRole("button", { name: "Email me a code" }).click();
await page.getByRole("heading", { name: "Enter the code" }).waitFor();
const mail = await until(() => latestMail(email));
const code = /\b(\d{6})\b/.exec(mail?.Subject ?? "")?.[1];
await page.getByLabel("Code").fill(code ?? "");
await page.getByRole("button", { name: "Sign in" }).click();
await page.getByText("No boards yet.").waitFor();
await page.getByRole("button", { name: "New board" }).first().click();
await page.waitForURL(/\/c\//);
const webBoard = decodeURIComponent(page.url().split("/c/")[1]);
await page.waitForSelector("canvas");
await ready(page);
await sleep(600);
await draw(page, [[300, 300], [360, 330], [420, 300]]);
await sent(page);
const webStroke = (await readLive(page)).strokes.map((stroke) => stroke.id);
check("the web drew one stroke and sent it", webStroke.length === 1);

// ── The iPad: open it, add to it, make a board of its own ───────────────
console.log(`\nThe iPad half (${SIMULATOR}), as ${email} …`);
const ipad = spawnSync(
  "xcodebuild",
  ["-project", "Canvas.xcodeproj", "-scheme", "Canvas", "-destination", `platform=iOS Simulator,name=${SIMULATOR}`,
    ...(process.env.IOS_DERIVED_DATA ? ["-derivedDataPath", process.env.IOS_DERIVED_DATA] : []),
    process.env.IOS_TEST_ACTION ?? "test", "-only-testing:CanvasUITests/WebRoundTripTests"],
  {
    cwd: here,
    encoding: "utf8",
    env: { ...process.env, TEST_RUNNER_WEB_EMAIL: email, TEST_RUNNER_WEB_BOARD: webBoard, TEST_RUNNER_WEB_STROKE: webStroke[0] ?? "" },
    maxBuffer: 256 * 1024 * 1024,
  }
);
const ipadLines = (ipad.stdout ?? "").split("\n").filter((line) => /Test Case .*(passed|failed)|error:|ROUNDTRIP/.test(line));
console.log(ipadLines.join("\n"));
check("a board drawn on the web opens on the iPad with its stroke; the iPad draws on it and makes its own", ipad.status === 0);
const ipadBoard = /ROUNDTRIP board ([0-9a-f-]+)/.exec(ipad.stdout ?? "")?.[1];
const ipadStrokes = /ROUNDTRIP strokes (\d+)/.exec(ipad.stdout ?? "")?.[1];

// ── The web again ───────────────────────────────────────────────────────
await syncNow(page);
const both = await until(async () => ((await readLive(page)).strokes.length === 2 ? readLive(page) : null));
check("the stroke the iPad added shows on the web's open board", !!both && both.strokes[0].id === webStroke[0], `${(await readLive(page)).strokes.length} strokes`);
check("…as freehand ink with the precision of the zoom it was drawn at", both?.strokes[1]?.geometry.kind === "freehand" && both.strokes[1].precision === 3, JSON.stringify(both?.strokes[1]?.geometry.kind));
await page.goto(BASE + "/app");
await page.getByRole("link", { name: "From the iPad" }).waitFor({ timeout: 15_000 }).catch(() => {});
check("a board made on the iPad is in the web's library", (await page.getByRole("link", { name: "From the iPad" }).count()) === 1);
if (ipadBoard) {
  await page.goto(`${BASE}/c/${ipadBoard}`);
  await page.waitForSelector("canvas");
  await ready(page);
  const opened = await until(async () => ((await readLive(page)).strokes.length === Number(ipadStrokes) ? readLive(page) : null));
  check("…and opens on the web with what was drawn on the iPad", !!opened && opened.strokes.length > 0, `${(await readLive(page)).strokes.length} of ${ipadStrokes} strokes`);
} else {
  check("…and opens on the web with what was drawn on the iPad", false, "the iPad half did not name its board");
}
check("no page errors", errors.length === 0, errors.slice(0, 3).join(" | "));

await browser.close();
console.log(failed === 0 ? "\nRound trip: all checks passed." : `\nRound trip: ${failed} failed.`);
process.exit(failed === 0 ? 0 : 1);
