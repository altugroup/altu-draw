// SPDX-License-Identifier: AGPL-3.0-or-later

// "Autocomplete" on a formula (spec §9.7): a typed $$…$$ box, selected,
// offers its results (worked out on the device), and the chosen one is
// added in a box under it as one undo step.
import { BASE, launch, newUser, signedInContext, sleep } from "./lib.mjs";

const results = [];
const check = (name, ok, detail = "") => {
  results.push({ name, ok });
  console.log(`${ok ? "PASS" : "FAIL"} ${name}${detail ? " — " + detail : ""}`);
};

const browser = await launch();
const user = await newUser("autocomplete");
const context = await signedInContext(browser, user);
const page = await context.newPage();
const errors = [];
page.on("pageerror", (err) => errors.push(String(err)));
page.on("console", (m) => m.type() === "error" && errors.push(m.text()));
const outside = [];
page.on("request", (r) => !r.url().startsWith(BASE) && !r.url().includes("127.0.0.1:54321") && !r.url().includes("127.0.0.1:44321") && outside.push(r.url()));

await page.goto(BASE + "/app");
await page.getByRole("button", { name: "New board" }).first().click();
await page.waitForURL(/\/c\//);
await page.waitForSelector("canvas");
await sleep(600);
const live = () => page.evaluate(() => window.__altu.account.boards.liveBoard());

async function typeBox(x, y, text) {
  await page.keyboard.press("Escape");
  await page.keyboard.press("d");
  await page.mouse.move(x, y);
  await page.keyboard.press("t");
  await sleep(150);
  await page.keyboard.type(text);
  await page.keyboard.press("Escape");
  await sleep(100);
}
async function selectAt(x, y) {
  await page.keyboard.press("v");
  await page.mouse.click(x, y);
  await sleep(150);
}
const pill = page.getByRole("button", { name: "Autocomplete" });
const menu = page.getByRole("menu", { name: "Autocomplete" });

// Plain text offers nothing.
await typeBox(200, 400, "hello");
await selectAt(230, 420);
check("plain text: no Autocomplete pill", (await pill.count()) === 0);

// 12·7+3 = → 87.
await typeBox(200, 150, "$$12\\cdot 7+3=$$");
await selectAt(230, 170);
check("a formula box shows the Autocomplete pill", (await pill.count()) === 1);
const started = Date.now();
await pill.click();
await menu.waitFor({ timeout: 30_000 }).catch(() => {});
check("the results are offered", (await menu.count()) === 1, `in ${Date.now() - started} ms (first use loads the engine)`);
const items = menu.getByRole("menuitem");
check("one result: Calculate = 87", (await items.count()) === 1 && /Calculate/.test(await items.first().innerText()), await items.first().innerText().catch(() => ""));
check("the result is shown with KaTeX", (await menu.locator(".katex").count()) >= 1);
await page.screenshot({ path: process.env.AUTOCOMPLETE_SHOT ?? "autocomplete.png" });

const before = await live();
const source = before.texts.find((t) => t.text === "$$12\\cdot 7+3=$$");
await items.first().click();
await sleep(200);
let after = await live();
const added = after.texts.find((t) => t.text === "$$=87$$");
check("choosing it adds $$=87$$", Boolean(added), JSON.stringify(after.texts.map((t) => t.text)));
check(
  "…under the formula, in its style",
  added && Math.abs(added.x - source.x) < 0.01 && added.y >= source.y + source.height - 0.01 && added.width === source.width && added.fontSize === source.fontSize && added.color === source.color,
  JSON.stringify({ added, source })
);
check("the menu closes", (await menu.count()) === 0);
check("the formula is left as it was", after.texts.some((t) => t.id === source.id && t.text === source.text));

await page.keyboard.press("Meta+z");
await sleep(150);
after = await live();
check("one undo removes the result", !after.texts.some((t) => t.text === "$$=87$$") && after.texts.some((t) => t.id === source.id));

// Solve: several results to choose from closes with Escape.
await typeBox(600, 150, "$$x^2-5x+6=0$$");
await selectAt(630, 170);
await pill.click();
await menu.waitFor({ timeout: 10_000 }).catch(() => {});
const solveText = await menu.innerText().catch(() => "");
check("an equation offers Solve for x", /Solve for/.test(solveText), solveText.replace(/\s+/g, " "));
await page.keyboard.press("Escape");
await sleep(100);
check("Escape closes the results", (await menu.count()) === 0);
await pill.click();
await menu.waitFor({ timeout: 10_000 }).catch(() => {});
await menu.getByRole("menuitem").first().click();
await sleep(200);
after = await live();
check("solving adds x=2, x=3", after.texts.some((t) => t.text === "$$x=2,\\quad x=3$$"), JSON.stringify(after.texts.map((t) => t.text)));

// Nothing to do: a notice.
await typeBox(200, 600, "$$x+y$$");
await selectAt(230, 620);
await pill.click();
await sleep(500);
const notice = await page.getByText("There's nothing to calculate in this formula.").count();
check("nothing to calculate: a notice, no menu", notice === 1 && (await menu.count()) === 0);

check("nothing was fetched from another origin", outside.length === 0, outside.slice(0, 3).join(", "));
check("no page errors", errors.length === 0, errors.slice(0, 3).join(" | "));

await browser.close();
const failed = results.filter((r) => !r.ok).length;
console.log(`\n${results.length - failed}/${results.length} passed`);
process.exit(failed ? 1 : 0);
