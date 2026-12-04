// SPDX-License-Identifier: AGPL-3.0-or-later

import { BASE, launch, newUser, ready, signedInContext, sleep } from "./lib.mjs";

const results = [];
const check = (name, ok, detail = "") => {
  results.push({ name, ok, detail });
  console.log(`${ok ? "PASS" : "FAIL"} ${name}${detail ? " — " + detail : ""}`);
};

const browser = await launch();
const user = await newUser("run");
const context = await signedInContext(browser, user);
const page = await context.newPage();
const errors = [];
page.on("console", (msg) => {
  if (msg.type() === "error") errors.push(msg.text());
});
page.on("pageerror", (err) => errors.push(String(err)));

await page.goto(BASE + "/app");
await page.getByRole("button", { name: "New board" }).first().click();
await page.waitForURL(/\/c\//);
const canvasId = decodeURIComponent(page.url().split("/c/")[1]);
await page.waitForSelector("canvas");
await sleep(500);
check("canvas page opens", true, canvasId);
await sleep(1000);
check("title", (await page.title()).endsWith("· Altu Draw"), await page.title());

const cdp = await context.newCDPSession(page);

async function readBoard() {
  await sleep(700); // save debounce is 400 ms
  return page.evaluate((id) => window.__altu.account.boards.stored(id), canvasId);
}
const strokeCount = async () => (await readBoard())?.strokes?.length ?? 0;

async function mouseStroke(points, opts = {}) {
  const [first, ...rest] = points;
  await page.mouse.move(first[0], first[1]);
  if (opts.modifier) await page.keyboard.down(opts.modifier);
  await page.mouse.down();
  for (const [x, y] of rest) await page.mouse.move(x, y, { steps: 2 });
  if (opts.holdMs) await sleep(opts.holdMs);
  await page.mouse.up();
  if (opts.modifier) await page.keyboard.up(opts.modifier);
}

async function penStroke(points) {
  const base = { button: "left", pointerType: "pen", clickCount: 1 };
  const [first, ...rest] = points;
  await cdp.send("Input.dispatchMouseEvent", { ...base, type: "mousePressed", x: first[0], y: first[1], buttons: 1 });
  for (const [x, y] of rest) {
    await cdp.send("Input.dispatchMouseEvent", { ...base, type: "mouseMoved", x, y, buttons: 1 });
  }
  const last = points[points.length - 1];
  await cdp.send("Input.dispatchMouseEvent", { ...base, type: "mouseReleased", x: last[0], y: last[1], buttons: 0 });
}

async function touch(type, pts) {
  await cdp.send("Input.dispatchTouchEvent", {
    type,
    touchPoints: pts.map(([x, y, id]) => ({ x, y, id, radiusX: 5, radiusY: 5, force: 1 })),
  });
}

async function readZoom() {
  await page.getByRole("button", { name: "More tools" }).click();
  const dialog = page.getByRole("dialog", { name: "More tools" });
  await dialog.waitFor();
  const text = await dialog.locator("label", { hasText: "Zoom" }).innerText();
  await page.keyboard.press("Escape");
  await sleep(100);
  return text.replace(/\s+/g, " ");
}

async function pencilOnlyFlags() {
  return page.evaluate(() => localStorage.getItem("canvas.pencilOnly"));
}

// ── Mouse drawing, undo/redo ──
await mouseStroke([[300, 300], [350, 320], [400, 360], [450, 380]]);
check("mouse draws a stroke and it is saved", (await strokeCount()) === 1);
const board1 = await readBoard();
check("board has version 1 and freehand geometry",
  board1.version === 1 && board1.strokes[0].geometry.kind === "freehand",
  JSON.stringify(board1.strokes[0]).slice(0, 120));
check("stroke width = size 1.5 board units, white, pen",
  board1.strokes[0].width === 1.5 && board1.strokes[0].color === "#ffffff" && board1.strokes[0].brush === "pen");

await page.keyboard.press("Meta+z");
check("Cmd+Z undoes the first stroke (step 0 = loaded board)", (await strokeCount()) === 0);
await page.keyboard.press("Meta+Shift+z");
check("Cmd+Shift+Z redoes", (await strokeCount()) === 1);
await page.keyboard.press("Meta+z");
await page.keyboard.press("Meta+y");
check("Cmd+Y redoes", (await strokeCount()) === 1);
check("Undo button enabled", await page.getByRole("button", { name: "Undo" }).isEnabled());

// ── Tap → dot ──
await page.mouse.click(600, 600);
const dot = (await readBoard()).strokes.at(-1);
check("a tap commits a one-point dot", dot.geometry.kind === "freehand" && dot.geometry.points.length === 1);

// ── Modifier press pans, never draws ──
const before = await strokeCount();
await mouseStroke([[500, 500], [600, 550]], { modifier: "Shift" });
check("Shift+drag pans and does not draw", (await strokeCount()) === before);

// ── Shapes ──
await page.keyboard.press("l");
await mouseStroke([[200, 450], [300, 500]]);
let last = (await readBoard()).strokes.at(-1);
check("L then drag makes a line", last.geometry.kind === "line", JSON.stringify(last.geometry));
await page.keyboard.press("c");
await mouseStroke([[700, 450], [740, 480]]);
last = (await readBoard()).strokes.at(-1);
check("C makes a circle stored as centre+radius", last.geometry.kind === "circle" && Math.abs(last.geometry.r - 50) < 1, JSON.stringify(last.geometry));
const n1 = await strokeCount();
await page.mouse.click(800, 600);
check("a tap with a shape tool stores nothing", (await strokeCount()) === n1);
await page.keyboard.press("s");
await mouseStroke([[900, 500], [860, 420]]);
last = (await readBoard()).strokes.at(-1);
check("S makes a square extending in drag direction", last.geometry.kind === "square" && last.geometry.side === 80 && last.geometry.x === 720 && last.geometry.y === 370 /* camera panned by (100,50) */, JSON.stringify(last.geometry));
await page.keyboard.press("r");
await mouseStroke([[100, 600], [180, 680]]);
last = (await readBoard()).strokes.at(-1);
check("R makes a right triangle", last.geometry.kind === "rightTriangle", JSON.stringify(last.geometry));
await page.keyboard.press("g");
await mouseStroke([[1000, 600], [1080, 700]]);
last = (await readBoard()).strokes.at(-1);
check("G makes a triangle", last.geometry.kind === "triangle", JSON.stringify(last.geometry));

// ── Hold-to-snap: a rough circle held still ──
await page.keyboard.press("f");
const circle = [];
for (let i = 0; i <= 40; i++) {
  const a = (i / 40) * Math.PI * 2;
  circle.push([500 + Math.cos(a) * 80 + (i % 3) - 1, 250 + Math.sin(a) * 80]);
}
await mouseStroke(circle, { holdMs: 700 });
last = (await readBoard()).strokes.at(-1);
check("hold-to-snap turns a held circle into a circle", last.geometry.kind === "circle", last.geometry.kind);

// Line snap then follow.
await page.mouse.move(150, 200);
await page.mouse.down();
for (let x = 150; x <= 350; x += 10) await page.mouse.move(x, 200 + (x % 20 === 0 ? 1 : 0));
await sleep(700);
await page.mouse.move(400, 260, { steps: 3 });
await page.mouse.up();
last = (await readBoard()).strokes.at(-1);
check("held line snaps and keeps following the pointer",
  last.geometry.kind === "line" && Math.abs(last.geometry.to.x - 300) < 1 && Math.abs(last.geometry.to.y - 210) < 1,
  JSON.stringify(last.geometry));

// ── Highlighter ──
await page.keyboard.press("h");
await mouseStroke([[600, 650], [700, 700]]);
last = (await readBoard()).strokes.at(-1);
check("H draws with the highlighter in its own colour, size and opacity",
  last.brush === "highlighter" && last.color === "#f5c542" && last.width === 16 && last.opacity === 0.5,
  JSON.stringify({ brush: last.brush, color: last.color, opacity: last.opacity, width: last.width }));
await page.keyboard.press("p");

// ── Quick colour ──
await page.getByRole("button", { name: "Use #e4572e" }).click();
await mouseStroke([[650, 150], [700, 170]]);
last = (await readBoard()).strokes.at(-1);
check("quick colour applies to new strokes", last.color === "#e4572e");

// ── Stroke eraser sweep is one undo step ──
const beforeErase = await strokeCount();
await page.keyboard.press("x");
await mouseStroke([[250, 280], [460, 420], [700, 420], [760, 520]]);
const afterErase = await strokeCount();
check("stroke eraser removes touched strokes", afterErase < beforeErase, `${beforeErase} -> ${afterErase}`);
await page.keyboard.press("Meta+z");
check("one undo restores the whole sweep", (await strokeCount()) === beforeErase);
// Eraser does not erase the inside of a circle.
const circlesBefore = (await readBoard()).strokes.filter((s) => s.geometry.kind === "circle").length;
await mouseStroke([[500, 250], [505, 252]]); // centre of snapped circle
const circlesAfter = (await readBoard()).strokes.filter((s) => s.geometry.kind === "circle").length;
check("eraser inside a circle does not erase its ring", circlesAfter === circlesBefore, `${circlesBefore} -> ${circlesAfter}`);
await page.keyboard.press("p");

// ── Wheel: zoom, size, pan ──
const z0 = await readZoom();
await page.mouse.move(600, 400);
await page.keyboard.down("Control");
await page.mouse.wheel(0, -200);
await page.keyboard.up("Control");
await sleep(100);
const z1 = await readZoom();
check("Ctrl+wheel up zooms in", z0 !== z1, `${z0} -> ${z1}`);
await page.keyboard.press("o");
const z2 = await readZoom();
check("O returns to start (100%)", /100%/.test(z2), z2);

// ── Pen: Pencil detection arms Pencil-only and shows the notice ──
check("Pencil-only flags empty before a pen", (await pencilOnlyFlags()) === null);
await cdp.send("Emulation.setTouchEmulationEnabled", { enabled: true, maxTouchPoints: 5 });
const beforePen = await strokeCount();
await penStroke([[300, 650], [320, 655], [340, 660], [360, 670]]);
check("pen draws", (await strokeCount()) === beforePen + 1);
const flags = JSON.parse((await pencilOnlyFlags()) ?? "{}");
check("first pen arms Pencil-only", flags.enabled === true && flags.penSeen === true && flags.userChose === false, JSON.stringify(flags));
const notice = await page.getByRole("status").innerText().catch(() => "");
check("Pencil notice shown", notice.includes("Pencil detected"), notice.slice(0, 60));

// One finger pans in Pencil-only mode, never draws.
const beforeFinger = await strokeCount();
await touch("touchStart", [[600, 500, 1]]);
await touch("touchMove", [[650, 520, 1]]);
await touch("touchMove", [[700, 540, 1]]);
await touch("touchEnd", []);
check("Pencil-only: one finger does not draw", (await strokeCount()) === beforeFinger);

// Two fingers pinch.
const zp0 = await readZoom();
await touch("touchStart", [[500, 400, 1]]);
await touch("touchStart", [[500, 400, 1], [700, 400, 2]]);
await touch("touchMove", [[450, 400, 1], [750, 400, 2]]);
await touch("touchMove", [[400, 400, 1], [800, 400, 2]]);
await touch("touchEnd", [[800, 400, 2]]);
await touch("touchMove", [[820, 420, 2]]);
await touch("touchEnd", []);
const zp1 = await readZoom();
check("two-finger pinch zooms", zp0 !== zp1, `${zp0} -> ${zp1}`);
check("pinch drew nothing", (await strokeCount()) === beforeFinger);

// Palm: finger already down, then pen strokes; palm cannot pan or draw.
await touch("touchStart", [[900, 700, 3]]);
await penStroke([[400, 300], [430, 310], [460, 320]]);
await touch("touchMove", [[950, 720, 3]]);
await touch("touchEnd", []);
check("pen draws with a palm resting", (await strokeCount()) === beforeFinger + 1);

// Toggle Pencil-only off via menu: records userChose.
await page.keyboard.press("o");
await page.getByRole("button", { name: "More tools" }).click();
await page.getByRole("button", { name: "Pencil only" }).click();
await page.keyboard.press("Escape");
const flags2 = JSON.parse((await pencilOnlyFlags()) ?? "{}");
check("Pencil only tile turns it off and records the choice", flags2.enabled === false && flags2.userChose === true, JSON.stringify(flags2));

// Finger draws now; second finger aborts it.
const beforeF = await strokeCount();
await touch("touchStart", [[300, 500, 4]]);
await touch("touchMove", [[330, 520, 4]]);
await touch("touchMove", [[360, 540, 4]]);
await touch("touchEnd", []);
check("finger draws with Pencil-only off", (await strokeCount()) === beforeF + 1);
await touch("touchStart", [[300, 600, 5]]);
await touch("touchMove", [[330, 620, 5]]);
await touch("touchStart", [[330, 620, 5], [500, 620, 6]]);
await touch("touchMove", [[320, 620, 5], [520, 620, 6]]);
await touch("touchEnd", [[520, 620, 6]]);
await touch("touchEnd", []);
check("second finger aborts the finger stroke (nothing committed)", (await strokeCount()) === beforeF + 1);

// Palm stroke discarded when a pen lands.
const beforePalm = await strokeCount();
await touch("touchStart", [[800, 300, 7]]);
await touch("touchMove", [[805, 305, 7]]);
await penStroke([[600, 300], [620, 310], [640, 330]]);
await touch("touchEnd", []);
check("a palm's finger stroke is discarded when the pen lands", (await strokeCount()) === beforePalm + 1);
await cdp.send("Emulation.setTouchEmulationEnabled", { enabled: false });

// ── Clear board with confirmation ──
await page.getByRole("button", { name: "More tools" }).click();
await page.getByRole("button", { name: "Clear board" }).click();
await page.getByRole("button", { name: "Clear", exact: true }).click();
check("Clear board empties it", (await strokeCount()) === 0);
await page.keyboard.press("Meta+z");
check("Clear board is one undo step", (await strokeCount()) > 0);

// ── Shape dropdown ──
await page.getByRole("button", { name: "Shape" }).click();
await page.getByRole("option", { name: "Square" }).click();
const listboxGone = (await page.getByRole("listbox").count()) === 0;
check("choosing a shape closes the dropdown", listboxGone);
await page.getByRole("button", { name: "Shape" }).click();
await page.mouse.click(600, 760);
check("outside pointerdown closes the dropdown", (await page.getByRole("listbox").count()) === 0);
await page.keyboard.press("f");

// ── Reload shows the saved board ──
const savedCount = await strokeCount();
await page.reload();
await page.waitForSelector("canvas");
await sleep(500);
check("reload keeps the board", (await strokeCount()) === savedCount, String(savedCount));
check("after reload nothing to undo yet", !(await page.getByRole("button", { name: "Undo" }).isEnabled()));
await mouseStroke([[200, 200], [260, 240]]);
check("draw after reload", (await strokeCount()) === savedCount + 1);
await page.keyboard.press("Meta+z");
check("first change after reload can be undone back to the loaded board", (await strokeCount()) === savedCount);

// ── Hold at the stroke start: a straight line (spec §7) ──
await page.keyboard.press("p");
await page.mouse.move(300, 680);
await page.mouse.down();
await sleep(700);
await page.mouse.move(400, 640, { steps: 4 });
await page.mouse.move(500, 700, { steps: 4 });
await page.mouse.up();
last = (await readBoard()).strokes.at(-1);
check("holding at the stroke start draws a straight line from the press point to the lift",
  last.geometry.kind === "line" && Math.abs(last.geometry.to.x - last.geometry.from.x - 200) < 1 && Math.abs(last.geometry.to.y - last.geometry.from.y - 20) < 1,
  JSON.stringify(last.geometry));
await page.mouse.move(560, 700);
await page.mouse.down();
await sleep(700);
await page.mouse.up();
last = (await readBoard()).strokes.at(-1);
check("a start hold that never moves away stays a dot",
  last.geometry.kind === "freehand" && last.geometry.points.length === 1, JSON.stringify(last.geometry));

// ── Per-brush colour, size and opacity (spec §9.4) ──
const pressed = async (name) => (await page.getByRole("button", { name }).getAttribute("aria-pressed")) === "true";
await page.getByRole("button", { name: "Use #2563eb" }).click();
await page.keyboard.press("h");
const highlighterColour = await pressed("Use #f5c542");
await page.getByRole("button", { name: "Use #2e7d32" }).click();
await page.keyboard.press("p");
const penBack = await pressed("Use #2563eb");
await page.keyboard.press("h");
const highlighterBack = await pressed("Use #2e7d32");
await page.keyboard.press("p");
check("pen and highlighter keep their own colour", highlighterColour && penBack && highlighterBack,
  JSON.stringify({ highlighterBack, highlighterColour, penBack }));

// ── Highlighter ink is painted beneath pen ink (spec §13) ──
await page.getByRole("button", { name: "Use #ffffff" }).click();
await mouseStroke([[700, 740], [900, 740]]);
await page.keyboard.press("h");
await mouseStroke([[720, 740], [880, 740]]);
await page.keyboard.press("p");
await sleep(300);
const blueUnderPen = await page.evaluate(() => {
  const canvas = [...document.querySelectorAll("canvas")].find((c) => !c.hasAttribute("aria-hidden"));
  const rect = canvas.getBoundingClientRect();
  const scale = canvas.width / rect.width;
  const data = canvas.getContext("2d").getImageData(Math.round((810 - rect.left) * scale), Math.round((740 - rect.top) * scale) - 2, 1, 4).data;
  return Math.max(data[2], data[6], data[10], data[14]);
});
// White pen on top keeps blue near 200-255; the yellow highlighter (50%) on top brings it to about 130-160.
check("a highlighter stroke drawn after a pen stroke is painted beneath it", blueUnderPen > 170, String(blueUnderPen));

await page.screenshot({ path: "board.png" });
check("no console errors", errors.length === 0, errors.slice(0, 3).join(" | "));

await browser.close();
const failed = results.filter((r) => !r.ok);
console.log(`\n${results.length - failed.length}/${results.length} passed`);
process.exit(failed.length ? 1 : 0);
