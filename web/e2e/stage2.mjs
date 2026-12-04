// SPDX-License-Identifier: AGPL-3.0-or-later

// Stage 2 checks: fill, text boxes, LaTeX, select/marquee, copy/paste,
// stickers, image/PDF import and layering.
import { createHash } from "node:crypto";
import { BASE, launch, newUser, ready, signedInContext, sleep } from "./lib.mjs";

const results = [];
const check = (name, ok, detail = "") => {
  results.push({ name, ok });
  console.log(`${ok ? "PASS" : "FAIL"} ${name}${detail ? " — " + detail : ""}`);
};

const browser = await launch();
const user = await newUser("stage2");
const context = await signedInContext(browser, user);
await context.grantPermissions(["clipboard-read", "clipboard-write"], { origin: BASE });
const errors = [];

async function openNewCanvas(page) {
  await page.goto(BASE + "/app");
  await page.getByRole("button", { name: "New board" }).first().click();
  // This suite makes eleven boards. With billing switched on for the local
  // stack (plan.mjs or `pnpm db:smoke` running at the same time) the free
  // plan stops at three, and the fourth "New board" opens the paywall.
  const opened = await Promise.race([
    page.waitForURL(/\/c\//).then(() => true, () => null),
    page.getByTestId("paywall").waitFor().then(() => false, () => null),
  ]);
  if (opened === false) throw new Error("New board opened the paywall: app_config.billing_enabled is on in the local stack (is plan.mjs or db:smoke running at the same time?)");
  await page.waitForURL(/\/c\//);
  await page.waitForSelector("canvas");
  await sleep(600);
  return decodeURIComponent(page.url().split("/c/")[1]);
}

const page = await context.newPage();
page.on("pageerror", (err) => errors.push(String(err)));
page.on("console", (m) => m.type() === "error" && errors.push(m.text()));
let canvasId = await openNewCanvas(page);

const readBoardOf = async (p, id) => {
  await sleep(700);
  return p.evaluate(async (id) => (await window.__altu.account.boards.stored(id)) ?? { images: [], strokes: [], texts: [] }, id);
};
const readBoard = () => readBoardOf(page, canvasId);

async function drag(points, p = page) {
  const [first, ...rest] = points;
  await p.mouse.move(first[0], first[1]);
  await p.mouse.down();
  for (const [x, y] of rest) await p.mouse.move(x, y, { steps: 3 });
  await p.mouse.up();
}
const deleteShown = async () => (await page.getByRole("button", { name: "Delete", exact: true }).count()) > 0;
const pixelAt = (x, y) =>
  page.evaluate(([x, y]) => {
    const c = document.querySelector("canvas");
    const dpr = c.width / c.getBoundingClientRect().width;
    const d = c.getContext("2d").getImageData(Math.round(x * dpr), Math.round(y * dpr), 1, 1).data;
    return [d[0], d[1], d[2]];
  }, [x, y]);

// ── Fill: the smallest closed shape under the tap ──
await page.keyboard.press("s");
await drag([[200, 200], [400, 400]]); // big square 200
await drag([[250, 250], [300, 300]]); // small square 50
await page.keyboard.press("k");
await page.getByRole("button", { name: "Use #e4572e" }).click();
await page.mouse.click(270, 270);
let b = await readBoard();
const small = b.strokes.find((s) => s.geometry.kind === "square" && s.geometry.side === 50);
const big = b.strokes.find((s) => s.geometry.kind === "square" && s.geometry.side === 200);
check("fill colours the smallest shape containing the tap", small?.fill === "#e4572e" && !big?.fill, JSON.stringify([small?.fill, big?.fill]));
await page.mouse.click(350, 350);
b = await readBoard();
check("tap outside the small one fills the big one", b.strokes.find((s) => s.id === big.id)?.fill === "#e4572e");
const pix = await pixelAt(350, 350);
check("fill is painted on the canvas", pix[0] > 150 && pix[1] < 150, JSON.stringify(pix));
await page.keyboard.press("Meta+z");
b = await readBoard();
check("each fill is one undo step", !b.strokes.find((s) => s.id === big.id)?.fill && b.strokes.find((s) => s.id === small.id)?.fill === "#e4572e");
await page.keyboard.press("Meta+Shift+z");
const canUndoBefore = await readBoard();
await page.mouse.click(700, 600); // empty board: no flood fill
b = await readBoard();
check("tapping the empty board fills nothing", JSON.stringify(b.strokes) === JSON.stringify(canUndoBefore.strokes));
// Freehand closed loop is fillable.
await page.keyboard.press("p");
await page.keyboard.press("f");
const loop = [];
for (let i = 0; i <= 24; i++) {
  const a = (i / 24) * Math.PI * 2;
  loop.push([700 + Math.cos(a) * 60, 250 + Math.sin(a) * 40]);
}
await drag(loop);
await page.keyboard.press("k");
await page.getByRole("button", { name: "Use #2563eb" }).click();
await page.mouse.click(700, 250);
b = await readBoard();
check("a closed freehand loop can be filled", b.strokes.at(-1).geometry.kind === "freehand" && b.strokes.at(-1).fill === "#2563eb");

// ── Select: marquee by drawn geometry, including a circle ──
await page.keyboard.press("Meta+z");
await page.keyboard.press("c");
await page.getByRole("button", { name: "Use #ffffff" }).click();
await drag([[700, 550], [780, 550]]); // circle centre (700,550) r 80
b = await readBoard();
const circle = b.strokes.at(-1);
check("circle drawn", circle.geometry.kind === "circle" && Math.abs(circle.geometry.r - 80) < 1, JSON.stringify(circle.geometry));
await page.keyboard.press("v");
// Marquee over the right part of the ring only (not the centre).
await drag([[830, 480], [770, 620]]);
await sleep(100);
check("marquee over part of a circle's ring selects it", await deleteShown());
await page.keyboard.press("Escape");
await sleep(50);
check("Escape clears the selection", !(await deleteShown()));
// Marquee wholly inside the circle, away from the ring.
await drag([[680, 530], [720, 570]]);
await sleep(100);
check("marquee inside a circle (not touching the ring) selects nothing", !(await deleteShown()));
// Marquee around both squares selects them; Backspace deletes as one step.
const before = (await readBoard()).strokes.length;
await drag([[190, 190], [410, 410]]);
await sleep(100);
const frameBox = await page.locator("[data-selection-frame]").boundingBox();
check("selection frame shows around the selection", frameBox && frameBox.width > 200 && frameBox.width < 240, JSON.stringify(frameBox));
await page.keyboard.press("Backspace");
b = await readBoard();
check("Backspace deletes the selection", b.strokes.length === before - 2, `${before} -> ${b.strokes.length}`);
await page.keyboard.press("Meta+z");
b = await readBoard();
check("…as one undo step", b.strokes.length === before);
check("undo clears the selection", !(await deleteShown()));

// Press on ink selects and moves it at once.
const sq = b.strokes.find((s) => s.id === big.id);
await drag([[200, 300], [260, 340]]);
b = await readBoard();
const moved = b.strokes.find((s) => s.id === big.id);
check("a press on a stroke selects and moves it", moved.geometry.x === sq.geometry.x + 60 && moved.geometry.y === sq.geometry.y + 40, JSON.stringify(moved.geometry));
await page.keyboard.press("Meta+z");
b = await readBoard();
check("the move is one undo step", b.strokes.find((s) => s.id === big.id).geometry.x === sq.geometry.x);

// Resize from a corner: uniform scale around the opposite corner.
await page.mouse.click(200, 300); // select big square (press without moving)
await sleep(100);
const corner = page.locator("[data-corner='se']").last();
const cb = await corner.boundingBox();
await drag([[cb.x + cb.width / 2, cb.y + cb.height / 2], [cb.x + cb.width / 2 + 100, cb.y + cb.height / 2 + 100]]);
b = await readBoard();
const scaled = b.strokes.find((s) => s.id === big.id);
check("corner drag scales the selection uniformly", scaled.geometry.side > 280 && scaled.width > sq.width, `${sq.geometry.side} -> ${scaled.geometry.side}, width ${scaled.width}`);
await page.keyboard.press("Meta+z");
await page.keyboard.press("Escape");

// The toolbar Delete button shows for a selection and deletes it.
await drag([[640, 460], [800, 640]]);
await sleep(100);
await page.getByRole("button", { name: "Delete", exact: true }).click();
b = await readBoard();
check("toolbar Delete deletes the selection", !b.strokes.some((s) => s.id === circle.id));
await page.keyboard.press("Meta+z");

// A finger that selects does not also pan.
const cdp = await context.newCDPSession(page);
await cdp.send("Emulation.setTouchEmulationEnabled", { enabled: true, maxTouchPoints: 5 });
const touch = (type, pts) =>
  cdp.send("Input.dispatchTouchEvent", { type, touchPoints: pts.map(([x, y, id]) => ({ x, y, id })) });
b = await readBoard();
const circ0 = b.strokes.find((s) => s.id === circle.id);
await touch("touchStart", [[780, 550, 1]]);
await touch("touchMove", [[800, 560, 1]]);
await touch("touchMove", [[820, 570, 1]]);
await touch("touchEnd", []);
b = await readBoard();
const circ1 = b.strokes.find((s) => s.id === circle.id);
const pxRing = await pixelAt(200, 300); // big square's left edge stays where it was
check("a finger drags a stroke in Select", Math.abs(circ1.geometry.cx - circ0.geometry.cx - 40) < 0.01, `${circ0.geometry.cx} -> ${circ1.geometry.cx}`);
check("…and does not pan the board", pxRing[0] > 150, JSON.stringify(pxRing));
await cdp.send("Emulation.setTouchEmulationEnabled", { enabled: false });
await page.keyboard.press("Meta+z");

// ── Copy and paste between two boards ──
await page.keyboard.press("Escape");
await drag([[190, 190], [410, 410]]);
await sleep(100);
await page.mouse.move(600, 400);
await page.keyboard.press("Meta+c");
await sleep(200);
const marker = await page.evaluate(() => navigator.clipboard.readText().catch(() => ""));
check("copy puts the marker on the system clipboard", marker.startsWith("altu-canvas-selection:"), marker);
const stored = await page.evaluate(() => localStorage.getItem("altu-canvas-clipboard"));
check("copy is stored for other tabs", !!stored && JSON.parse(stored).strokes.length === 2);

const pasteText = (p, text) =>
  p.evaluate((text) => {
    const dt = new DataTransfer();
    dt.setData("text/plain", text);
    document.dispatchEvent(new ClipboardEvent("paste", { bubbles: true, clipboardData: dt }));
  }, text);

const page2 = await context.newPage();
page2.on("pageerror", (err) => errors.push(String(err)));
const canvas2 = await openNewCanvas(page2);
await page2.mouse.move(500, 300);
await pasteText(page2, marker);
let b2 = await readBoardOf(page2, canvas2);
check("paste on another board adds the copied strokes", b2.strokes.length === 2, String(b2.strokes.length));
const idsA = new Set((await readBoard()).strokes.map((s) => s.id));
check("pasted items get fresh ids", b2.strokes.every((s) => !idsA.has(s.id)));
const bigPasted = b2.strokes.find((s) => s.geometry.side === 200);
check("paste is centred on the pointer", bigPasted && Math.abs(bigPasted.geometry.x + 100 - 500) < 6 && Math.abs(bigPasted.geometry.y + 100 - 300) < 6, JSON.stringify(bigPasted?.geometry));
const selPressed = await page2.getByRole("button", { name: "Select", exact: true }).getAttribute("aria-pressed");
check("after paste the Select tool is on with the items selected", selPressed === "true" && (await page2.getByRole("button", { name: "Delete", exact: true }).count()) > 0);
await page2.keyboard.press("Meta+z");
b2 = await readBoardOf(page2, canvas2);
check("paste is one undo step", b2.strokes.length === 0);
await pasteText(page2, "some other text");
b2 = await readBoardOf(page2, canvas2);
check("a different clipboard text pastes no board content", b2.strokes.length === 0);
await page2.close();

// Cut deletes the selection.
await page.bringToFront();
await page.keyboard.press("v");
await page.keyboard.press("Escape"); // the copied selection's corner sits where the marquee starts
await drag([[190, 190], [410, 410]]);
await sleep(100);
const nCut = (await readBoard()).strokes.length;
await page.keyboard.press("Meta+x");
b = await readBoard();
check("cut removes the selection", b.strokes.length === nCut - 2);
await page.mouse.move(300, 300);
await pasteText(page, await page.evaluate(() => navigator.clipboard.readText()));
b = await readBoard();
check("…and it pastes back", b.strokes.length === nCut);

// ── Text boxes ──
await page.keyboard.press("Escape");
await page.keyboard.press("d");
await page.mouse.move(900, 120);
await page.keyboard.press("t");
await sleep(150);
let focused = await page.evaluate(() => document.activeElement?.tagName);
check("T makes a text box and focuses it", focused === "TEXTAREA");
await page.keyboard.type("abc");
await sleep(1300); // the 1 s idle commit
await page.keyboard.type("def");
await page.keyboard.press("Escape");
b = await readBoard();
const tb = b.texts.at(-1);
check("text is saved", tb?.text === "abcdef", tb?.text);
check("new box is 260 × 80 at zoom 1, font 18", tb.width === 260 && tb.height === 80 && tb.fontSize === 18, JSON.stringify(tb));
await page.keyboard.press("Meta+z");
b = await readBoard();
check("one undo reverts the whole editing session", b.texts.find((t) => t.id === tb.id)?.text === "", JSON.stringify(b.texts.map((t) => t.text)));
await page.keyboard.press("Meta+z");
b = await readBoard();
check("the next undo removes the box", !b.texts.some((t) => t.id === tb.id));
await page.keyboard.press("Meta+Shift+z");
await page.keyboard.press("Meta+Shift+z");
b = await readBoard();
check("redo brings the text back", b.texts.find((t) => t.id === tb.id)?.text === "abcdef");

// Empty box cleanup: a new box left empty disappears without an undo step.
await page.keyboard.press("t");
await sleep(100);
await page.keyboard.press("Escape");
b = await readBoard();
check("an empty box is deleted when editing stops", b.texts.length === 1, String(b.texts.length));
await page.keyboard.press("Meta+z");
b = await readBoard();
check("…and leaves no empty undo step (undo reverts the typing before it)", b.texts.length === 1 && b.texts[0].text === "", JSON.stringify(b.texts.map((t) => t.text)));
await page.keyboard.press("Meta+Shift+z");

// Text tool: tap a box to edit it; grows with content; colour while editing.
await page.getByRole("button", { name: "Text", exact: true }).click();
await page.mouse.click(920, 140);
await sleep(150);
focused = await page.evaluate(() => document.activeElement?.value);
check("Text tool: tapping a box edits it", focused === "abcdef", String(focused));
await page.keyboard.press("End");
await page.keyboard.type("\nline2\nline3\nline4\nline5");
await sleep(200);
const grown = await page.evaluate(() => parseFloat(document.querySelector("textarea").style.height));
check("the box grows to fit its content", grown > 80, String(grown));
await page.getByRole("button", { name: "Use #e4572e" }).click();
b = await readBoard();
check("colour while editing recolours the box", b.texts.at(-1).color === "#e4572e");
await page.mouse.click(1000, 700); // empty: stops editing
await sleep(100);
check("tapping the board stops editing", (await page.locator("textarea").count()) === 0);
await page.mouse.click(1000, 700); // now creates a box
await sleep(100);
check("Text tool tap on empty board creates a box", (await page.locator("textarea").count()) === 1);
// Move grip.
const gripBox = await page.getByRole("button", { name: "Move box" }).boundingBox();
await drag([[gripBox.x + 18, gripBox.y + 11], [gripBox.x + 68, gripBox.y + 41]]);
b = await readBoard();
const movedBox = b.texts.at(-1);
check("the grip moves the box", Math.abs(movedBox.x - 1050) < 1 && Math.abs(movedBox.y - 730) < 1, `${movedBox.x},${movedBox.y}`);

// LaTeX.
await page.keyboard.type("Area $x^2$ and $$\\frac{a}{b}$$");
await page.keyboard.press("Escape");
await sleep(200);
check("LaTeX renders with KaTeX", (await page.locator(".katex").count()) >= 2);
await page.getByRole("button", { name: "More tools" }).click();
await page.getByRole("button", { name: "LaTeX" }).click();
await page.keyboard.press("Escape");
await sleep(100);
check("LaTeX tile toggles back to raw text", (await page.locator(".katex").count()) === 0 && (await page.getByText("$x^2$").count()) === 1);
await page.getByRole("button", { name: "More tools" }).click();
await page.getByRole("button", { name: "LaTeX" }).click();
await page.keyboard.press("Escape");

// Double-click a text box in Draw edits it (Stage 1 hook, now with the UI).
await page.keyboard.press("d");
await page.mouse.dblclick(930, 130);
await sleep(200);
check("double-click a text box edits it", (await page.evaluate(() => document.activeElement?.tagName)) === "TEXTAREA");
await page.keyboard.press("Escape");

// ── Stickers ──
await page.keyboard.press("v");
await drag([[190, 190], [410, 410]]);
await sleep(100);
await page.getByRole("button", { name: "Save as sticker" }).click();
await sleep(400);
check("the pill saves the selection as sticker 1", (await page.getByRole("button", { name: "Saved as sticker 1" }).count()) === 1);
await page.getByRole("button", { name: "Stickers" }).click();
const save = page.getByRole("button", { name: "Save selection as sticker" });
for (let i = 2; i <= 12; i++) {
  await save.click();
  await sleep(120);
}
await sleep(400);
const tiles = await page.getByRole("button", { name: /^Place sticker \d+ on the board$/ }).count();
check("stickers are numbered 1..12 in the drawer", tiles === 12, String(tiles));
// Delete sticker 3, then saving reuses the gap.
await page.getByRole("button", { name: "Place sticker 3 on the board" }).hover();
await page.locator("[aria-label='Delete sticker']").nth(2).click();
await sleep(300);
await save.click();
await sleep(400);
check("a new sticker reuses the lowest free number", (await page.getByRole("button", { name: "Place sticker 3 on the board" }).count()) === 1);
// Placing from the drawer: centred in the view, drawer closes.
const nBefore = (await readBoard()).strokes.length;
await page.getByRole("button", { name: "Place sticker 2 on the board" }).click();
await sleep(100);
check("placing from the drawer closes it", (await page.getByRole("dialog", { name: "Stickers" }).count()) === 0);
b = await readBoard();
check("placing from the drawer adds the content", b.strokes.length === nBefore + 2);
const placedBig = b.strokes.slice(-2).find((s) => s.geometry.side === 200);
check("…centred in the view", placedBig && Math.abs(placedBig.geometry.x + 100 - 600) < 6 && Math.abs(placedBig.geometry.y + 100 - 400) < 6, JSON.stringify(b.strokes.slice(-2).map((s) => s.geometry)));
await page.keyboard.press("Meta+z");

// Number keys: "5" places at once; "1" waits 600 ms (10, 11, 12 exist); "1","2" places 12 once.
await page.mouse.move(300, 600);
await page.keyboard.press("Escape");
let n0 = (await readBoard()).strokes.length;
await page.keyboard.press("5");
await sleep(100);
let n1 = (await readBoard()).strokes.length;
check("a digit with no longer number places at once", n1 === n0 + 2, `${n0} -> ${n1}`);
check("after placing, Select is on with the sticker selected", (await page.getByRole("button", { name: "Select", exact: true }).getAttribute("aria-pressed")) === "true" && (await deleteShown()));
n0 = n1;
await page.keyboard.press("1");
await sleep(600);
const midCount = (await readBoard()).strokes.length; // 950 ms after the key
check("“1” waits for a possible second digit, then places sticker 1", midCount === n0 + 2, `${n0} -> ${midCount}`);
n0 = midCount;
await page.keyboard.press("1");
await page.keyboard.press("2");
b = await readBoard();
check("two digits place sticker 12 once", b.strokes.length === n0 + 2, `${n0} -> ${b.strokes.length}`);
n0 = b.strokes.length;
await page.keyboard.press("9");
await page.keyboard.press("9");
await sleep(50);
b = await readBoard();
check("an unknown number… “99” places 9 then 9 (9 exists), never 99", b.strokes.length === n0 + 4, `${n0} -> ${b.strokes.length}`);

// Verify the wait more strictly: 1 then nothing for 300 ms is not placed yet.
const liveCount = () => page.evaluate(() => document.querySelectorAll("[data-selection-frame]").length);
await page.keyboard.press("Escape");
await page.keyboard.press("1");
await sleep(300);
const frameEarly = await liveCount();
await sleep(500);
const frameLate = await liveCount();
check("sticker 1 is not placed before 600 ms", frameEarly === 0 && frameLate === 1, `${frameEarly} / ${frameLate}`);

// ── Images and PDF ──
canvasId = await openNewCanvas(page);
const pdfBytes = makePdf();
const sendFiles = (kind, files, at) =>
  page.evaluate(
    ({ kind, files, at }) => {
      const dt = new DataTransfer();
      for (const f of files) {
        const bytes = Uint8Array.from(atob(f.b64), (c) => c.charCodeAt(0));
        dt.items.add(new File([bytes], f.name, { type: f.type }));
      }
      if (kind === "paste") {
        document.dispatchEvent(new ClipboardEvent("paste", { bubbles: true, clipboardData: dt }));
      } else {
        const surface = document.querySelector("canvas").parentElement;
        surface.dispatchEvent(new DragEvent("drop", { bubbles: true, cancelable: true, clientX: at[0], clientY: at[1], dataTransfer: dt }));
      }
    },
    { at, files, kind }
  );
const PNG =
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==";
await sendFiles("paste", [{ b64: pdfBytes.toString("base64"), name: "two.pdf", type: "application/pdf" }]);
// The first file of several pages asks how to lay pages out (spec §10.3); checked at the end.
const layoutPrompt = page.getByTestId("import-layout-prompt");
const askedFirst = await layoutPrompt.waitFor({ timeout: 15000 }).then(() => true).catch(() => false);
const askedTitle = askedFirst ? await layoutPrompt.innerText() : "";
if (askedFirst) await page.getByTestId("import-layout-horizontal").click();
await page.waitForFunction(() => !document.body.innerText.includes("…"), null, { timeout: 15000 }).catch(() => {});
await sleep(500);
b = await readBoard();
check("a pasted 2-page PDF adds two images", b.images.length === 2, String(b.images.length));
check("PDF pages go behind the ink", b.images.every((i) => i.layer === "behind"));
const [p1, p2] = b.images;
check("pasted PDF on an empty board starts at (0, 0)", p1 && p1.x === 0 && p1.y === 0, JSON.stringify(p1 && { x: p1.x, y: p1.y, w: p1.width }));
check("pages sit side by side with a 6% gap", p2 && Math.abs(p2.x - p1.width * 1.06) < 0.01 && p2.y === 0);
check("later pages are behind earlier ones", p2.order < p1.order);
check("page aspect ratio kept", Math.abs(p1.height / p1.width - 1.5) < 0.02 && Math.abs(p2.height / p2.width - 2 / 3) < 0.02, `${p1.width}x${p1.height}, ${p2.width}x${p2.height}`);
check("rendered as JPEG", p1.file.format === "jpeg" && Math.max(p1.file.width, p1.file.height) <= 1600, JSON.stringify(p1.file));
check("the first page becomes active (layer buttons show)", (await page.getByRole("button", { name: "Layer up" }).count()) === 1);
check("no progress card left", !(await page.locator("[role=status]").allInnerTexts()).some((t) => t.includes("…")));

// Layer up/down.
check("Layer down is disabled at the very back? (first page is not at the back)", await page.getByRole("button", { name: "Layer down" }).isEnabled());
await page.keyboard.press("]");
b = await readBoard();
check("] moves the active image across the ink to the front", b.images.find((i) => i.id === p1.id).layer === "front");
await page.keyboard.press("[");
b = await readBoard();
check("[ moves it back behind the ink, frontmost there", b.images.find((i) => i.id === p1.id).layer === "behind");
await page.getByRole("button", { name: "Layer down" }).click();
b = await readBoard();
check("Layer down button moves it behind the other page", b.images.find((i) => i.id === p1.id).order < b.images.find((i) => i.id === p2.id).order);
check("Layer down is disabled at the very back", !(await page.getByRole("button", { name: "Layer down" }).isEnabled()));
await page.keyboard.press("Meta+z");
b = await readBoard();
check("a layer change is one undo step", b.images.find((i) => i.id === p1.id).order > b.images.find((i) => i.id === p2.id).order);

// Paste an image: continues the column below the PDF, camera moves to it (top edge in view).
await sendFiles("paste", [{ b64: PNG, name: "dot.png", type: "image/png" }]);
await sleep(800);
b = await readBoard();
const img = b.images.at(-1);
const lowest = Math.max(p1.y + p1.height, p2.y + p2.height);
check("a pasted image continues the column below the content", Math.abs(img.x - p2.x) < 0.01 || Math.abs(img.x - p1.x) < 0.01, `x ${img.x}`);
check("…with a 6% gap below the lowest edge", Math.abs(img.y - (lowest + 0.06 * img.width)) < 0.5, `${img.y} vs ${lowest}`);
check("small PNG kept unchanged", img.file.format === "png" && img.file.hash === createHash("sha256").update(Buffer.from(PNG, "base64")).digest("hex"), JSON.stringify(img.file));

// Drop two images: centred on the drop point, second 48 px down-right.
await page.keyboard.press("o");
await sendFiles("drop", [
  { b64: PNG, name: "a.png", type: "image/png" },
  { b64: PNG, name: "b.png", type: "image/png" },
], [600, 600]);
await sleep(800);
b = await readBoard();
const [d1, d2] = b.images.slice(-2);
check("a dropped image is centred on the drop point", Math.abs(d1.x + d1.width / 2 - 600) < 0.5 && Math.abs(d1.y + d1.height / 2 - 600) < 0.5, JSON.stringify({ x: d1.x, y: d1.y, w: d1.width }));
check("the next dropped file moves 48 px down and right", Math.abs(d2.x - d1.x - 48) < 0.5 && Math.abs(d2.y - d1.y - 48) < 0.5);
check("drop width is clamp(0.8 × view, 360, 1000)", Math.abs(d1.width - 960) < 0.5, String(d1.width));

// Unsupported file → error card.
await sendFiles("drop", [{ b64: Buffer.from("hello").toString("base64"), name: "notes.txt", type: "text/plain" }], [600, 400]);
await sleep(300);
const alertCard = page.getByRole("alert").filter({ hasText: "notes.txt" });
const alert = await alertCard.innerText().catch(() => "");
check("an unsupported file shows the error card", alert.includes("notes.txt is not an image or a PDF. Export it to PDF to add it."), alert);
await alertCard.getByRole("button", { name: "Dismiss" }).click();
check("the error card dismisses", (await alertCard.count()) === 0);

// Active image: move with the grip; Delete button.
const grip = await page.getByRole("button", { name: "Move image" }).boundingBox();
b = await readBoard();
const activeBefore = b.images.find((i) => Math.abs(i.x - d2.x) < 0.01 && Math.abs(i.y - d2.y) < 0.01);
await drag([[grip.x + 18, grip.y + 11], [grip.x + 58, grip.y + 31]]);
b = await readBoard();
const activeAfter = b.images.find((i) => i.id === activeBefore?.id);
check("the image grip moves the active image", activeAfter && Math.abs(activeAfter.x - activeBefore.x - 40) < 0.01, JSON.stringify(activeAfter && { x: activeAfter.x }));
const nImg = b.images.length;
await page.getByRole("button", { name: "Delete", exact: true }).click();
b = await readBoard();
check("toolbar Delete removes the active image", b.images.length === nImg - 1);

// ── Page layout for imports (spec §10.3) ──
check("the first PDF of several pages asks “How should pages be laid out?”", askedFirst && askedTitle.includes("How should pages be laid out?"), askedTitle.replace(/\n/g, " / "));
check("…choosing Horizontal keeps it in localStorage", (await page.evaluate(() => localStorage.getItem("canvas.importLayout"))) === "horizontal");
canvasId = await openNewCanvas(page);
await sendFiles("paste", [{ b64: pdfBytes.toString("base64"), name: "two.pdf", type: "application/pdf" }]);
await page.waitForFunction(() => !document.body.innerText.includes("…"), null, { timeout: 15000 }).catch(() => {});
await sleep(500);
const askedAgain = await layoutPrompt.count();
b = await readBoard();
check("a later PDF does not ask and uses the kept layout (side by side)", askedAgain === 0 && b.images.length === 2 && b.images[1].y === 0 && b.images[1].x > 0, `${askedAgain} / ${JSON.stringify(b.images.map((i) => [i.x, i.y]))}`);
await page.getByRole("button", { name: "Account" }).click();
await page.getByTestId("open-settings").click();
await page.getByTestId("settings").waitFor();
await page.getByTestId("settings-layout-vertical").click();
const verticalPressed = await page.getByTestId("settings-layout-vertical").getAttribute("aria-pressed");
await page.keyboard.press("Escape");
await page.getByTestId("settings").waitFor({ state: "detached" }).catch(() => {});
canvasId = await openNewCanvas(page);
await sendFiles("paste", [{ b64: pdfBytes.toString("base64"), name: "two.pdf", type: "application/pdf" }]);
await page.waitForFunction(() => !document.body.innerText.includes("…"), null, { timeout: 15000 }).catch(() => {});
await sleep(500);
b = await readBoard();
const [v1, v2] = b.images;
check(
  "with Vertical chosen in Settings, a PDF's pages go in one column with a 6% gap",
  verticalPressed === "true" && v1 && v2 && v2.x === v1.x && Math.abs(v2.y - (v1.y + v1.height + 0.06 * v1.width)) < 0.01,
  JSON.stringify(b.images.map((i) => [i.x, i.y, i.width, i.height]))
);

// ── Dragging a sticker from the drawer onto the board (spec §11) ──
canvasId = await openNewCanvas(page);
await page.getByRole("button", { name: "Stickers" }).click();
const dragTile = await page.getByRole("button", { name: "Place sticker 2 on the board" }).boundingBox();
const tileAt = [dragTile.x + dragTile.width / 2, dragTile.y + dragTile.height / 2];
let dragStrokes = (await readBoard()).strokes.length;
await page.mouse.move(tileAt[0], tileAt[1]);
await page.mouse.down();
await page.mouse.move(tileAt[0] - 40, tileAt[1] + 120, { steps: 4 });
await page.mouse.move(500, 520, { steps: 6 });
await sleep(250);
const drawerOpacity = await page.getByRole("dialog", { name: "Stickers" }).evaluate((el) => Number(getComputedStyle(el).opacity));
const previewBox = await page.getByTestId("sticker-drag-preview").boundingBox();
check(
  "while a sticker is dragged out it follows the pointer and the drawer fades",
  previewBox && Math.abs(previewBox.x + previewBox.width / 2 - 500) < 2 && Math.abs(previewBox.y + previewBox.height / 2 - 520) < 2 && drawerOpacity < 0.5,
  JSON.stringify({ drawerOpacity, previewBox })
);
await page.mouse.up();
await sleep(150);
b = await readBoard();
const droppedBig = b.strokes.slice(dragStrokes).find((s) => s.geometry.side === 200);
check(
  "dropping it on the board places it centred on the drop point",
  b.strokes.length === dragStrokes + 2 && droppedBig && Math.abs(droppedBig.geometry.x + 100 - 500) < 6 && Math.abs(droppedBig.geometry.y + 100 - 520) < 6,
  JSON.stringify(b.strokes.slice(dragStrokes).map((s) => s.geometry))
);
const dropFrame = await page.locator("[data-selection-frame]").boundingBox();
check(
  "…the drawer closes, and Select is on with the dropped sticker selected",
  (await page.getByRole("dialog", { name: "Stickers" }).count()) === 0 &&
    (await page.getByRole("button", { name: "Select", exact: true }).getAttribute("aria-pressed")) === "true" &&
    dropFrame && Math.abs(dropFrame.x + dropFrame.width / 2 - 500) < 8 && Math.abs(dropFrame.y + dropFrame.height / 2 - 520) < 8,
  JSON.stringify(dropFrame)
);
await page.getByRole("button", { name: "Stickers" }).click();
const backTile = await page.getByRole("button", { name: "Place sticker 2 on the board" }).boundingBox();
dragStrokes = (await readBoard()).strokes.length;
await page.mouse.move(backTile.x + backTile.width / 2, backTile.y + backTile.height / 2);
await page.mouse.down();
await page.mouse.move(backTile.x + backTile.width / 2 + 30, backTile.y + backTile.height / 2 + 200, { steps: 4 });
await page.mouse.move(backTile.x + backTile.width / 2 + 20, backTile.y + backTile.height / 2, { steps: 4 });
await page.mouse.up();
await sleep(150);
check(
  "dropping it back on the drawer places nothing and the drawer stays open",
  (await readBoard()).strokes.length === dragStrokes && (await page.getByRole("dialog", { name: "Stickers" }).count()) === 1 &&
    (await page.getByTestId("sticker-drag-preview").count()) === 0
);
await page.keyboard.press("Escape");

// ── The eraser removes text boxes, never images (spec §6.7, issue #12) ──
canvasId = await openNewCanvas(page);
await sendFiles("paste", [{ b64: PNG, name: "keep.png", type: "image/png" }]);
await page.waitForFunction(() => !document.body.innerText.includes("…"), null, { timeout: 15000 }).catch(() => {});
await sleep(300);
await page.keyboard.press("Escape");
await page.keyboard.press("o"); // back to the start: board units = page px
await page.keyboard.press("p");
await drag([[300, 200], [300, 450]]);
await page.mouse.move(500, 300);
await page.keyboard.press("t");
await sleep(150);
await page.keyboard.type("erase me");
await page.keyboard.press("Escape");
await page.mouse.move(500, 520);
await page.keyboard.press("t");
await sleep(150);
await page.keyboard.type("$$x^2$$");
await page.keyboard.press("Escape");
b = await readBoard();
const eraseImg = b.images[0];
const eraseSetup = b.strokes.length === 1 && b.texts.length === 2 && b.images.length === 1;
await page.keyboard.press("x");
const imgAt = eraseImg ? [eraseImg.x + Math.min(eraseImg.width / 2, 200), eraseImg.y + Math.min(eraseImg.height / 2, 40)] : [900, 600];
await drag([[250, 330], [620, 330], [620, 540], imgAt]);
b = await readBoard();
check(
  "an eraser sweep removes the strokes and text boxes it touches (a LaTeX box too), never an image",
  eraseSetup && b.strokes.length === 0 && b.texts.length === 0 && b.images.length === 1,
  JSON.stringify({ eraseSetup, strokes: b.strokes.length, texts: b.texts.map((t) => t.text), images: b.images.length })
);
await page.keyboard.press("Meta+z");
b = await readBoard();
check(
  "one undo brings back the sweep's strokes and text boxes together",
  b.strokes.length === 1 && b.texts.length === 2 && b.texts.some((t) => t.text === "$$x^2$$"),
  JSON.stringify({ strokes: b.strokes.length, texts: b.texts.map((t) => t.text) })
);
await page.getByRole("button", { name: "Text", exact: true }).click();
await page.mouse.click(560, 330);
await sleep(150);
await page.keyboard.press("End");
await page.keyboard.type(" now");
await page.getByRole("button", { name: "Stroke eraser", exact: true }).click();
await drag([[480, 400], [520, 360]]);
await sleep(150);
b = await readBoard();
const erasedWhileEdited = (await page.locator("textarea").count()) === 0 && b.texts.length === 1 && b.texts[0].text === "$$x^2$$";
await page.keyboard.press("Meta+z");
b = await readBoard();
check(
  "a box just typed in is erased with no editor left, and one undo brings it back with its typing",
  erasedWhileEdited && b.texts.some((t) => t.text === "erase me now"),
  JSON.stringify({ erasedWhileEdited, texts: b.texts.map((t) => t.text) })
);

// ── Customising the colours: drag and drop, My colours, reset (spec §9.3) ──
canvasId = await openNewCanvas(page);
const quickColours = () => page.locator("[data-quick-colours] [data-quick-colour]").evaluateAll((els) => els.map((el) => el.title));
const quickBox = async (index) => (await page.locator("[data-quick-colours] [data-quick-colour]").nth(index).boundingBox());
const serverPrefs = async () => {
  await page.evaluate(() => window.__altu.account.outbox.flush());
  return page.evaluate(() => window.__altu.account.remote.getPreferences());
};
const sixColours = ["#ffffff", "#333B61", "#e4572e", "#2563eb", "#2e7d32", "#f5c542"];
await page.getByRole("button", { name: "More colours" }).click();
const purple = await page.getByRole("dialog", { name: "More colours" }).getByRole("button", { name: "Use #7b2cbf" }).boundingBox();
let q1 = await quickBox(1);
let q2 = await quickBox(2);
await page.mouse.move(purple.x + purple.width / 2, purple.y + purple.height / 2);
await page.mouse.down();
await page.mouse.move(purple.x + 30, purple.y - 40, { steps: 4 });
const between = [(q1.x + q1.width + q2.x) / 2, q1.y + q1.height / 2];
await page.mouse.move(between[0], between[1], { steps: 6 });
await sleep(150);
const gapShown = (await page.getByTestId("quick-colour-gap").count()) === 1;
const colourPreview = await page.getByTestId("colour-drag-preview").boundingBox();
check(
  "while a palette colour is dragged over the toolbar, the quick colours make room where it would land",
  gapShown && colourPreview && Math.abs(colourPreview.x + colourPreview.width / 2 - between[0]) < 2,
  JSON.stringify({ gapShown, colourPreview })
);
await page.mouse.up();
await sleep(200);
check(
  "dropping it between two quick colours adds it there",
  JSON.stringify(await quickColours()) === JSON.stringify(["#ffffff", "#333B61", "#7b2cbf", "#e4572e", "#2563eb", "#2e7d32", "#f5c542"]),
  JSON.stringify(await quickColours())
);
let prefsOnServer = await serverPrefs();
check("the quick colours are saved to the account", prefsOnServer?.quick_colours?.[2] === "#7b2cbf", JSON.stringify(prefsOnServer));
check(
  "the palette stays open and the active colour is unchanged",
  (await page.getByRole("dialog", { name: "More colours" }).count()) === 1 &&
    (await page.locator("[data-quick-colours]").getByRole("button", { name: "Use #ffffff" }).getAttribute("aria-pressed")) === "true"
);

// Reorder: the first quick colour dragged past the fourth.
let first = await quickBox(0);
let fourth = await quickBox(3);
let fifth = await quickBox(4);
await page.mouse.move(first.x + first.width / 2, first.y + first.height / 2);
await page.mouse.down();
await page.mouse.move(first.x + 20, first.y + first.height / 2, { steps: 3 });
await page.mouse.move((fourth.x + fourth.width + fifth.x) / 2, fourth.y + fourth.height / 2, { steps: 6 });
await page.mouse.up();
await sleep(200);
check(
  "a quick colour dragged along the toolbar moves there",
  JSON.stringify(await quickColours()) === JSON.stringify(["#333B61", "#7b2cbf", "#e4572e", "#ffffff", "#2563eb", "#2e7d32", "#f5c542"]),
  JSON.stringify(await quickColours())
);

// Remove: a quick colour dragged onto the trash under the toolbar.
const green = await quickBox(5);
await page.mouse.move(green.x + green.width / 2, green.y + green.height / 2);
await page.mouse.down();
await page.mouse.move(green.x + green.width / 2, green.y + 40, { steps: 4 });
const trash = await page.getByTestId("quick-colour-trash").boundingBox();
await page.mouse.move(trash.x + trash.width / 2, trash.y + trash.height / 2, { steps: 4 });
await sleep(100);
const trashLit = (await page.getByTestId("quick-colour-trash").getAttribute("data-over")) !== null;
await page.mouse.up();
await sleep(200);
check(
  "a quick colour dropped on the trash under the toolbar is removed",
  trashLit && JSON.stringify(await quickColours()) === JSON.stringify(["#333B61", "#7b2cbf", "#e4572e", "#ffffff", "#2563eb", "#f5c542"]),
  JSON.stringify({ trashLit, quick: await quickColours() })
);
check("the trash target goes when the drag ends", (await page.getByTestId("quick-colour-trash").count()) === 0);

// Dropped back on the palette: removed too.
const yellow = await quickBox(5);
const paletteBox = await page.getByRole("dialog", { name: "More colours" }).boundingBox();
await page.mouse.move(yellow.x + yellow.width / 2, yellow.y + yellow.height / 2);
await page.mouse.down();
await page.mouse.move(paletteBox.x + paletteBox.width / 2, paletteBox.y + paletteBox.height / 2, { steps: 8 });
await page.mouse.up();
await sleep(200);
check(
  "a quick colour dropped back on the palette is removed",
  JSON.stringify(await quickColours()) === JSON.stringify(["#333B61", "#7b2cbf", "#e4572e", "#ffffff", "#2563eb"]),
  JSON.stringify(await quickColours())
);

// At the cap of eight, a drop on a swatch replaces it.
for (const colour of ["#00a6a6", "#66bfbf", "#ff8a4c"]) {
  const src = await page.getByRole("dialog", { name: "More colours" }).getByRole("button", { name: `Use ${colour}` }).boundingBox();
  const last = await quickBox((await quickColours()).length - 1);
  await page.mouse.move(src.x + src.width / 2, src.y + src.height / 2);
  await page.mouse.down();
  await page.mouse.move(last.x + last.width + 10, last.y + last.height / 2, { steps: 8 });
  await page.mouse.up();
  await sleep(150);
}
const atCap = await quickColours();
const pink = await page.getByRole("dialog", { name: "More colours" }).getByRole("button", { name: "Use #d946ef" }).boundingBox();
const target = await quickBox(2);
await page.mouse.move(pink.x + pink.width / 2, pink.y + pink.height / 2);
await page.mouse.down();
await page.mouse.move(target.x + target.width / 2, target.y + target.height / 2, { steps: 8 });
await sleep(100);
const replaceShown = (await page.locator("[data-quick-colours] [data-replace]").count()) === 1;
await page.mouse.up();
await sleep(200);
const replaced = await quickColours();
check(
  "with eight quick colours, a palette colour dropped on one replaces it",
  atCap.length === 8 && replaceShown && replaced.length === 8 && replaced[2] === "#d946ef" && !replaced.includes("#e4572e"),
  JSON.stringify({ atCap, replaceShown, replaced })
);

// My colours: "+" opens the picker; a typed hex is added and chosen.
await page.getByTestId("add-colour").click();
await page.getByTestId("colour-hex").fill("#12ab9f");
await page.getByTestId("colour-save").click();
await sleep(150);
check(
  "“+” under My colours adds a typed colour, and it becomes the active colour",
  (await page.getByTestId("my-colours").getByRole("button", { name: "Use #12ab9f" }).count()) === 1 &&
    (await page.getByTestId("my-colours").getByRole("button", { name: "Use #12ab9f" }).getAttribute("aria-pressed")) === "true",
  JSON.stringify(await page.getByTestId("my-colours").locator("[data-custom-colour]").evaluateAll((els) => els.map((el) => el.title)))
);
// A custom colour drags to the toolbar like a built-in one (replacing at the cap).
const custom = await page.getByTestId("my-colours").getByRole("button", { name: "Use #12ab9f" }).boundingBox();
const slot0 = await quickBox(0);
await page.mouse.move(custom.x + custom.width / 2, custom.y + custom.height / 2);
await page.mouse.down();
await page.mouse.move(slot0.x + slot0.width / 2, slot0.y + slot0.height / 2, { steps: 8 });
await page.mouse.up();
await sleep(200);
check("a custom colour drags onto the toolbar like a built-in one", (await quickColours())[0] === "#12ab9f", JSON.stringify(await quickColours()));
// Holding it (a right click with a mouse) opens its editor; Delete removes it.
await page.getByTestId("my-colours").getByRole("button", { name: "Use #12ab9f" }).click({ button: "right" });
const editorOpen = (await page.getByTestId("colour-editor").count()) === 1 && (await page.getByTestId("colour-hex").inputValue()) === "#12ab9f";
await page.getByTestId("colour-delete").click();
await sleep(150);
prefsOnServer = await serverPrefs();
check(
  "holding a custom colour opens its editor, and Delete removes it from My colours",
  editorOpen && (await page.getByTestId("my-colours").locator("[data-custom-colour]").count()) === 0 && prefsOnServer?.custom_colours?.length === 0,
  JSON.stringify({ editorOpen, prefsOnServer })
);
await page.keyboard.press("Escape");

// The last quick colour stays.
await page.evaluate(() => window.__altu.account.preferences.set({ custom: [], quick: ["#e4572e"] }));
await sleep(100);
const only = await quickBox(0);
await page.mouse.move(only.x + only.width / 2, only.y + only.height / 2);
await page.mouse.down();
await page.mouse.move(only.x + only.width / 2, only.y + 40, { steps: 4 });
const lastTrash = await page.getByTestId("quick-colour-trash");
const lastTrashBox = await lastTrash.boundingBox();
const lastDisabled = (await lastTrash.getAttribute("data-disabled")) !== null;
await page.mouse.move(lastTrashBox.x + lastTrashBox.width / 2, lastTrashBox.y + lastTrashBox.height / 2, { steps: 4 });
await page.mouse.up();
await sleep(150);
check("the last quick colour cannot be removed", lastDisabled && JSON.stringify(await quickColours()) === JSON.stringify(["#e4572e"]));

// Settings → Reset colours to defaults.
await page.getByRole("button", { name: "Account" }).click();
await page.getByTestId("open-settings").click();
await page.getByTestId("settings").waitFor();
await page.getByTestId("settings-reset-colours").click();
await page.getByTestId("settings-reset-colours-done").waitFor();
await page.keyboard.press("Escape");
await page.getByTestId("settings").waitFor({ state: "detached" }).catch(() => {});
prefsOnServer = await serverPrefs();
check(
  "Settings → Reset colours to defaults brings back the six quick colours and empties My colours, on the account too",
  JSON.stringify(await quickColours()) === JSON.stringify(sixColours) &&
    JSON.stringify(prefsOnServer?.quick_colours) === JSON.stringify(sixColours) && prefsOnServer?.custom_colours?.length === 0,
  JSON.stringify({ quick: await quickColours(), prefsOnServer })
);

// ── Board backgrounds: paper, colour, grid settings (spec §13, §14.4) ──
canvasId = await openNewCanvas(page);
const openBackground = async () => {
  await page.getByRole("button", { name: "More tools" }).click();
  await page.getByRole("dialog", { name: "More tools" }).getByRole("button", { name: "Background" }).click();
  await page.getByTestId("background-panel").waitFor();
};
const closeMenu = async () => {
  await page.keyboard.press("Escape");
  await page.getByTestId("background-panel").waitFor({ state: "detached" }).catch(() => {});
};
const panel = () => page.getByTestId("background-panel");
await openBackground();
const papers = await panel().locator("[data-paper]").evaluateAll((els) => els.map((el) => el.dataset.paper));
check(
  "⋯ → Background opens the panel with the six papers, Square grid chosen",
  JSON.stringify(papers) === JSON.stringify(["blank", "square", "dot", "lined", "graph", "isometric"]) &&
    (await panel().locator('[data-paper="square"]').getAttribute("aria-pressed")) === "true",
  JSON.stringify(papers)
);
await panel().locator('[data-paper="lined"]').click();
await panel().getByRole("button", { name: "Cream" }).click();
await panel().locator('[data-spacing="large"]').click();
await panel().locator('[data-lines="2"]').click();
await panel().getByRole("button", { name: "Margin line" }).click();
b = await readBoard();
const creamLined = { color: "#f6f0e1", grid: true, lineOpacity: 0.16, major: true, margin: true, pattern: "lined", spacing: "large" };
check("choosing Lined, Cream, Large, Strong and the margin line stores them with the board", JSON.stringify(b.background) === JSON.stringify(creamLined), JSON.stringify(b.background));
await closeMenu();
const paperPixel = await pixelAt(700, 615);
check("the board is painted in the chosen colour", paperPixel[0] > 215 && paperPixel[1] > 210 && paperPixel[2] > 195, JSON.stringify(paperPixel));
// Default white ink, drawn on light paper: stored white, shown near-black.
await page.keyboard.press("p");
await page.getByRole("button", { name: "Use #ffffff" }).click();
await drag([[500, 500], [640, 500], [640, 520], [500, 520]]);
b = await readBoard();
const inkStroke = b.strokes.at(-1);
const inkPixel = await pixelAt(570, 500);
const swatchShown = await page.getByRole("button", { name: "Use #ffffff" }).evaluate((el) => getComputedStyle(el).backgroundColor);
check(
  "default white ink is stored as #ffffff but shown near-black on light paper, swatch too",
  inkStroke?.color === "#ffffff" && inkPixel.every((c) => c < 90) && swatchShown === "rgb(26, 26, 26)",
  JSON.stringify({ color: inkStroke?.color, inkPixel, swatchShown })
);
await page.keyboard.press("Meta+z");
b = await readBoard();
check("undo takes back the stroke but not the background", b.strokes.length === 0 && b.background?.color === "#f6f0e1", JSON.stringify(b.background));
await page.reload();
await page.waitForSelector("canvas");
await sleep(800);
b = await readBoard();
const reloadPixel = await pixelAt(700, 615);
check(
  "the background is kept after a reload",
  JSON.stringify(b.background) === JSON.stringify(creamLined) && reloadPixel[0] > 215 && reloadPixel[2] > 195,
  JSON.stringify({ background: b.background, reloadPixel })
);
// The Grid tile: Blank and back, the paper kept.
await page.getByRole("button", { name: "More tools" }).click();
await page.getByRole("dialog", { name: "More tools" }).getByRole("button", { name: "Grid" }).click();
b = await readBoard();
const blankStored = b.background?.grid === false && b.background?.pattern === "lined";
await page.getByRole("dialog", { name: "More tools" }).getByRole("button", { name: "Grid" }).click();
b = await readBoard();
await page.keyboard.press("Escape");
check("the Grid tile switches the paper to Blank and back, saved with the board", blankStored && JSON.stringify(b.background) === JSON.stringify(creamLined), JSON.stringify(b.background));
// A custom colour from the hex field.
await openBackground();
await panel().getByRole("textbox", { name: "Hex colour" }).fill("#2a4d3c");
await panel().getByRole("textbox", { name: "Hex colour" }).press("Enter");
b = await readBoard();
const customOk = b.background?.color === "#2a4d3c";
await panel().getByRole("button", { name: "White" }).click();
await panel().locator('[data-paper="dot"]').click();
b = await readBoard();
check("a typed hex colour becomes the background", customOk && b.background?.color === "#ffffff" && b.background?.pattern === "dot", JSON.stringify(b.background));
await closeMenu();
const lastChoice = await page.evaluate(() => JSON.parse(localStorage.getItem("canvas.lastBackground") ?? "null"));
canvasId = await openNewCanvas(page);
b = await readBoard();
check(
  "a new board gets the last background chosen on this device",
  lastChoice?.color === "#ffffff" && lastChoice?.pattern === "dot" && JSON.stringify(b.background) === JSON.stringify(lastChoice),
  JSON.stringify({ lastChoice, background: b.background })
);
// Back to the default, so later boards start black with the square grid.
await openBackground();
await panel().getByRole("button", { name: "Black" }).click();
await panel().locator('[data-paper="square"]').click();
await panel().locator('[data-spacing="medium"]').click();
await panel().locator('[data-lines="1"]').click();
await closeMenu();

check("no console errors", errors.length === 0, errors.slice(0, 3).join(" | "));
await browser.close();
const failed = results.filter((r) => !r.ok);
console.log(`\n${results.length - failed.length}/${results.length} passed`);
process.exit(failed.length ? 1 : 0);

// A two-page PDF: 200×300 and 300×200 pt, each with a filled rectangle.
function makePdf() {
  const objects = [
    "<< /Type /Catalog /Pages 2 0 R >>",
    "<< /Type /Pages /Kids [3 0 R 5 0 R] /Count 2 >>",
    "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 300] /Contents 4 0 R /Resources << >> >>",
    null,
    "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 200] /Contents 6 0 R /Resources << >> >>",
    null,
  ];
  const streams = { 3: "1 0 0 rg 20 20 100 100 re f", 5: "0 0 1 rg 50 50 150 80 re f" };
  let out = "%PDF-1.4\n";
  const offsets = [];
  objects.forEach((body, index) => {
    offsets.push(out.length);
    const content = body ?? `<< /Length ${streams[index].length} >>\nstream\n${streams[index]}\nendstream`;
    out += `${index + 1} 0 obj\n${content}\nendobj\n`;
  });
  const xref = out.length;
  out += `xref\n0 ${objects.length + 1}\n0000000000 65535 f \n`;
  for (const o of offsets) out += `${String(o).padStart(10, "0")} 00000 n \n`;
  out += `trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n${xref}\n%%EOF\n`;
  return Buffer.from(out, "latin1");
}
