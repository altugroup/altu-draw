// SPDX-License-Identifier: AGPL-3.0-or-later

// "Convert to math" (spec §9.7): handwriting drawn with the mouse, selected
// with the marquee, read by the on-device model (web/public/math, fetched by
// `node web/math-model.mjs`) and replaced by a LaTeX text box; undo brings
// the handwriting back.
import { BASE, launch, newUser, signedInContext, sleep } from "./lib.mjs";

const results = [];
const check = (name, ok, detail = "") => {
  results.push({ name, ok });
  console.log(`${ok ? "PASS" : "FAIL"} ${name}${detail ? " — " + detail : ""}`);
};

const browser = await launch();
const user = await newUser("math");
const context = await signedInContext(browser, user);
const page = await context.newPage();
const errors = [];
page.on("pageerror", (err) => errors.push(String(err)));
page.on("console", (m) => m.type() === "error" && errors.push(m.text()));
const outside = [];
page.on("request", (r) => !r.url().startsWith(BASE) && !r.url().includes("127.0.0.1:44321") && outside.push(r.url()));

await page.goto(BASE + "/app");
await page.getByRole("button", { name: "New board" }).first().click();
await page.waitForURL(/\/c\//);
await page.waitForSelector("canvas");
await sleep(600);
const canvasId = decodeURIComponent(page.url().split("/c/")[1]);
const live = () => page.evaluate(() => window.__altu.account.boards.liveBoard());

async function draw(points) {
  const [first, ...rest] = points;
  await page.mouse.move(first[0], first[1]);
  await page.mouse.down();
  for (const [x, y] of rest) await page.mouse.move(x, y, { steps: 2 });
  await page.mouse.up();
  await sleep(60);
}
const arc = (cx, cy, rx, ry, a0, a1, n = 16) =>
  Array.from({ length: n }, (_, i) => {
    const a = a0 + ((a1 - a0) * i) / (n - 1);
    return [cx + rx * Math.cos(a), cy + ry * Math.sin(a)];
  });

// x² + 1, written big at (300, 300).
await page.keyboard.press("d");
await draw([[300, 300], [312, 318], [326, 340], [340, 362]]);
await draw([[340, 300], [326, 322], [313, 342], [298, 362]]);
await draw([...arc(366, 276, 10, 10, Math.PI * 1.05, Math.PI * 2.25), [356, 302], [378, 302]]);
await draw([[400, 331], [450, 331]]);
await draw([[425, 306], [425, 356]]);
await draw([[470, 312], [484, 300], [484, 362]]);
const drawn = (await live()).strokes.length;
check("six strokes drawn", drawn === 6, String(drawn));

await page.keyboard.press("v");
await draw([[270, 250], [520, 390]]);
await sleep(150);
const pill = page.getByRole("button", { name: "Convert to math" });
check("Convert to math shows for a selection of ink", (await pill.count()) === 1);
const started = Date.now();
await pill.click();
await page.waitForFunction(() => window.__altu.account.boards.liveBoard().texts.length > 0, undefined, { timeout: 60_000 }).catch(() => {});
const ms = Date.now() - started;
const after = await live();
const latex = after.texts[0]?.text ?? "";
check("the handwriting becomes one $$…$$ box", after.strokes.length === 0 && /^\$\$.+\$\$$/.test(latex), `${JSON.stringify(latex)} in ${ms} ms (first use, with the download)`);
await sleep(300);
check("it renders with KaTeX", (await page.locator(".katex").count()) >= 1);
await page.screenshot({ path: process.env.MATH_SHOT ?? "math.png" });

await page.keyboard.press("Meta+z");
await sleep(200);
const undone = await live();
check("one undo brings the handwriting back", undone.strokes.length === 6 && undone.texts.length === 0);

check("nothing was fetched from another origin", outside.length === 0, outside.slice(0, 3).join(", "));
check("no page errors", errors.length === 0, errors.slice(0, 3).join(" | "));
await browser.close();
const passed = results.filter((r) => r.ok).length;
console.log(`${passed}/${results.length} passed`);
process.exit(passed === results.length ? 0 : 1);
