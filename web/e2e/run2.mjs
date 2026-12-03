// SPDX-License-Identifier: AGPL-3.0-or-later

import { BASE, launch, newUser, ready, signedInContext, sleep } from "./lib.mjs";

const results = [];
const check = (name, ok, detail = "") => {
  results.push({ name, ok });
  console.log(`${ok ? "PASS" : "FAIL"} ${name}${detail ? " — " + detail : ""}`);
};

const browser = await launch();
const user = await newUser("run2");
const context = await signedInContext(browser, user);
const page = await context.newPage();
const errors = [];
page.on("pageerror", (err) => errors.push(String(err)));
page.on("console", (m) => m.type() === "error" && errors.push(m.text()));

await page.goto(BASE + "/app");
await page.getByRole("button", { name: "New board" }).first().click();
await page.waitForURL(/\/c\//);
const canvasUrl = page.url();
const canvasId = decodeURIComponent(canvasUrl.split("/c/")[1]);
await page.waitForSelector("canvas");
await sleep(400);
const cdp = await context.newCDPSession(page);

async function strokeCount() {
  await sleep(700);
  return page.evaluate(async (id) => (await window.__altu.account.boards.stored(id))?.strokes?.length ?? 0, canvasId);
}
async function readZoom(p = page) {
  await p.getByRole("button", { name: "More tools" }).click();
  const t = await p.getByRole("dialog", { name: "More tools" }).locator("label", { hasText: "Zoom" }).innerText();
  await p.keyboard.press("Escape");
  return t.replace(/\s+/g, " ");
}
async function readSize() {
  await page.getByRole("button", { name: "More tools" }).click();
  const t = await page.getByRole("dialog", { name: "More tools" }).locator("label", { hasText: "Size" }).innerText();
  await page.keyboard.press("Escape");
  return t.replace(/\s+/g, " ");
}
const previewDisplay = () =>
  page.evaluate(() => {
    const el = [...document.querySelectorAll("div[aria-hidden='true']")].find((d) => d.className.includes("preview"));
    return el ? { display: el.style.display, w: el.style.width } : null;
  });

// ── Brush preview on hover ──
await page.mouse.move(600, 400);
await page.mouse.move(610, 405);
let pv = await previewDisplay();
check("hover shows the brush preview", pv?.display === "block", JSON.stringify(pv));
await page.mouse.move(600, 20); // onto the toolbar: leaves the canvas
pv = await previewDisplay();
check("leaving the canvas hides the preview", pv?.display === "none", JSON.stringify(pv));

// ── Alt + wheel sizes the brush ──
await page.mouse.move(600, 400);
const s0 = await readSize();
await page.mouse.move(600, 400);
await page.keyboard.down("Alt");
await page.mouse.wheel(0, 100);
await page.mouse.wheel(0, 100);
await page.keyboard.up("Alt");
const s1 = await readSize();
check("Alt + wheel down grows the brush by size steps", /Size 2.5/.test(s1), `${s0} -> ${s1}`);

// ── Plain wheel pans (zoom unchanged) ──
const z0 = await readZoom();
await page.mouse.move(600, 400);
await page.mouse.wheel(50, 120);
const z1 = await readZoom();
check("plain wheel pans without zooming", z0 === z1, `${z0} / ${z1}`);

// ── Shortcut hints and Escape with a menu open ──
await page.keyboard.press("?");
check("? shows key caps", (await page.locator("kbd", { hasText: "V" }).count()) > 0);
await page.keyboard.press("?");
await page.getByRole("button", { name: "Shape" }).click();
await page.keyboard.press("Escape");
check("Escape closes the dropdown", (await page.getByRole("listbox").count()) === 0);
const focusedName = await page.evaluate(() => document.activeElement?.getAttribute("aria-label"));
check("Escape returns focus to the trigger", focusedName === "Shape", String(focusedName));

// ── Palm guard: a finger on the toolbar right after Pencil activity ──
await cdp.send("Emulation.setTouchEmulationEnabled", { enabled: true, maxTouchPoints: 5 });
const pen = async (pts) => {
  const base = { button: "left", pointerType: "pen", clickCount: 1 };
  await cdp.send("Input.dispatchMouseEvent", { ...base, type: "mousePressed", x: pts[0][0], y: pts[0][1], buttons: 1 });
  for (const [x, y] of pts.slice(1)) await cdp.send("Input.dispatchMouseEvent", { ...base, type: "mouseMoved", x, y, buttons: 1 });
  const l = pts.at(-1);
  await cdp.send("Input.dispatchMouseEvent", { ...base, type: "mouseReleased", x: l[0], y: l[1], buttons: 0 });
};
const tapAt = async (x, y, id = 20) => {
  await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x, y, id }] });
  await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
};
const undoBox = await page.getByRole("button", { name: "Undo" }).boundingBox();
await pen([[300, 500], [340, 520], [380, 540]]);
const afterPen = await strokeCount(); // waits 700 ms — still inside 1 s? no: measure fresh
await pen([[300, 600], [340, 620], [380, 640]]);
await tapAt(undoBox.x + undoBox.width / 2, undoBox.y + undoBox.height / 2);
const blocked = await strokeCount();
check("finger tap on Undo right after Pencil activity is blocked", blocked === afterPen + 1, `${afterPen + 1} vs ${blocked}`);
await sleep(1200);
await tapAt(undoBox.x + undoBox.width / 2, undoBox.y + undoBox.height / 2, 21);
const unblocked = await strokeCount();
check("finger tap with no recent Pencil activity works", unblocked === afterPen, `${afterPen} vs ${unblocked}`);
await cdp.send("Emulation.setTouchEmulationEnabled", { enabled: false });

// ── Pencil-only stays in sync across tabs (storage event) ──
const page2 = await context.newPage();
await page2.goto(canvasUrl);
await page2.waitForSelector("canvas");
await sleep(400);
const pressed = async (p) => {
  await p.getByRole("button", { name: "More tools" }).click();
  const v = await p.getByRole("button", { name: "Pencil only" }).getAttribute("aria-pressed");
  await p.keyboard.press("Escape");
  return v;
};
const before2 = await pressed(page2);
await page.bringToFront();
await page.getByRole("button", { name: "More tools" }).click();
await page.getByRole("button", { name: "Pencil only" }).click();
await page.keyboard.press("Escape");
await sleep(300);
const after2 = await pressed(page2);
check("toggling Pencil only in one tab updates the other", before2 !== after2, `${before2} -> ${after2}`);
await page2.close();

check("no console errors", errors.length === 0, errors.slice(0, 3).join(" | "));
await browser.close();
const failed = results.filter((r) => !r.ok);
console.log(`\n${results.length - failed.length}/${results.length} passed`);
