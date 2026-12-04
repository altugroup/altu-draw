// SPDX-License-Identifier: AGPL-3.0-or-later

// More Stage 2 checks: text box resize, font size while editing, image
// resize and cancel, Pencil-only in Select, and the 80-page PDF limit.
import { BASE, launch, newUser, ready, signedInContext, sleep } from "./lib.mjs";

const results = [];
const check = (name, ok, detail = "") => {
  results.push({ name, ok });
  console.log(`${ok ? "PASS" : "FAIL"} ${name}${detail ? " — " + detail : ""}`);
};

const browser = await launch();
const user = await newUser("stage2b");
const context = await signedInContext(browser, user);
const page = await context.newPage();
const errors = [];
page.on("pageerror", (err) => errors.push(String(err)));
page.on("console", (m) => m.type() === "error" && errors.push(m.text()));

await page.goto(BASE + "/app");
await page.getByRole("button", { name: "New board" }).first().click();
await page.waitForURL(/\/c\//);
await page.waitForSelector("canvas");
await sleep(600);
const canvasId = decodeURIComponent(page.url().split("/c/")[1]);

const readBoard = async () => {
  await sleep(700);
  return page.evaluate(async (id) => (await window.__altu.account.boards.stored(id)) ?? { images: [], strokes: [], texts: [] }, canvasId);
};
async function drag(points) {
  const [first, ...rest] = points;
  await page.mouse.move(first[0], first[1]);
  await page.mouse.down();
  for (const [x, y] of rest) await page.mouse.move(x, y, { steps: 3 });
  await page.mouse.up();
}
const centre = (box) => [box.x + box.width / 2, box.y + box.height / 2];

// ── Text box corner resize ──
await page.mouse.move(300, 300);
await page.keyboard.press("t");
await page.keyboard.type("resize me");
let se = await page.locator("[data-corner='se']").boundingBox();
await drag([centre(se), [centre(se)[0] + 100, centre(se)[1] + 50]]);
let b = await readBoard();
let box = b.texts[0];
check("dragging a text corner resizes the box, top-left fixed", Math.abs(box.width - 360) < 0.5 && Math.abs(box.height - 130) < 0.5 && box.x === 300 && box.y === 300, JSON.stringify(box));
check("…font size unchanged", box.fontSize === 18);
const nw = await page.locator("[data-corner='nw']").boundingBox();
await drag([centre(nw), [centre(nw)[0] + 600, centre(nw)[1] + 400]]);
b = await readBoard();
box = b.texts[0];
check("a box never gets smaller than 130 × 44, opposite corner fixed", Math.abs(box.width - 130) < 0.5 && Math.abs(box.height - 44) < 0.5 && Math.abs(box.x + box.width - 660) < 0.5 && Math.abs(box.y + box.height - 430) < 0.5, JSON.stringify(box));
await page.keyboard.press("Meta+z");
b = await readBoard();
check("a resize is one undo step", Math.abs(b.texts[0].width - 360) < 0.5);
await page.keyboard.press("Escape");

// Size slider while editing sets the font size as one step.
await page.mouse.dblclick(320, 320);
await sleep(150);
await page.getByRole("button", { name: "More tools" }).click();
const slider = page.getByRole("slider", { name: "Brush size" });
await slider.fill("10");
await page.keyboard.press("Escape");
b = await readBoard();
check("Size while editing sets font size max(18, 4 × size)", b.texts[0].fontSize === 40, String(b.texts[0].fontSize));
await page.keyboard.press("Meta+z");
b = await readBoard();
check("…as one undo step", b.texts[0].fontSize === 18, String(b.texts[0].fontSize));
await page.keyboard.press("Escape");

// ── Image resize ──
const PNG =
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==";
const dropFiles = (files, at) =>
  page.evaluate(
    ({ at, files }) => {
      const dt = new DataTransfer();
      for (const f of files) {
        const bytes = Uint8Array.from(atob(f.b64), (c) => c.charCodeAt(0));
        dt.items.add(new File([bytes], f.name, { type: f.type }));
      }
      const surface = document.querySelector("canvas").parentElement;
      surface.dispatchEvent(new DragEvent("drop", { bubbles: true, cancelable: true, clientX: at[0], clientY: at[1], dataTransfer: dt }));
    },
    { at, files }
  );
await page.keyboard.press("o");
await dropFiles([{ b64: PNG, name: "dot.png", type: "image/png" }], [600, 400]);
await sleep(600);
await page.keyboard.down("Control");
await page.mouse.move(600, 400);
await page.mouse.wheel(0, 700); // zoom out so the whole image is on screen
await page.keyboard.up("Control");
await sleep(100);
b = await readBoard();
const img0 = b.images[0];
const handle = await page.getByRole("button", { name: "Resize image" }).boundingBox();
await drag([centre(handle), [centre(handle)[0] - 2000, centre(handle)[1] + 300]]);
b = await readBoard();
const img1 = b.images[0];
check("image resize keeps the aspect ratio and the top-left", img1.x === img0.x && img1.y === img0.y && Math.abs(img1.width - img1.height) < 0.01, JSON.stringify({ img0: [img0.x, img0.width], img1: [img1.x, img1.width] }));
check("image resize stops at 36 screen px wide", img1.width < img0.width && img1.width > 36, String(img1.width));
await page.keyboard.press("Meta+z");
b = await readBoard();
check("an image resize is one undo step", b.images[0].width === img0.width);

// A cancelled handle drag reverts.
const grip = await page.getByRole("button", { name: "Move image" }).boundingBox().catch(() => null);
if (grip) {
  await page.mouse.move(...centre(grip));
  await page.mouse.down();
  await page.mouse.move(centre(grip)[0] + 50, centre(grip)[1] + 50, { steps: 3 });
  await page.evaluate(() => window.dispatchEvent(new PointerEvent("pointercancel", { pointerId: 1, bubbles: true })));
  await page.mouse.up();
  b = await readBoard();
  check("a cancelled image drag reverts", b.images[0].x === img0.x, `${img0.x} -> ${b.images[0].x}`);
}

// ── Pencil-only: a finger in Select pans instead of selecting ──
await page.keyboard.press("o");
await page.keyboard.press("Escape");
await page.keyboard.press("p");
await drag([[700, 600], [800, 600]]);
await page.keyboard.press("v");
await page.getByRole("button", { name: "More tools" }).click();
await page.getByRole("button", { name: "Pencil only" }).click();
await page.keyboard.press("Escape");
const cdp = await context.newCDPSession(page);
await cdp.send("Emulation.setTouchEmulationEnabled", { enabled: true, maxTouchPoints: 5 });
const touch = (type, pts) => cdp.send("Input.dispatchTouchEvent", { type, touchPoints: pts.map(([x, y, id]) => ({ x, y, id })) });
const line0 = (await readBoard()).strokes.at(-1);
await touch("touchStart", [[750, 600, 1]]);
await touch("touchMove", [[760, 650, 1]]);
await touch("touchMove", [[770, 700, 1]]);
await touch("touchEnd", []);
const line1 = (await readBoard()).strokes.at(-1);
check("Pencil-only: a finger in Select does not move ink", JSON.stringify(line0.geometry) === JSON.stringify(line1.geometry));
const selected = (await page.getByRole("button", { name: "Delete", exact: true }).count()) > 0;
check("…and selects nothing (it pans)", !selected);
await cdp.send("Emulation.setTouchEmulationEnabled", { enabled: false });
await page.getByRole("button", { name: "More tools" }).click();
await page.getByRole("button", { name: "Pencil only" }).click();
await page.keyboard.press("Escape");

// ── PDF over 80 pages ──
// The page layout is chosen already (spec §10.3: otherwise the import asks first).
await page.evaluate(() => localStorage.setItem("canvas.importLayout", "horizontal"));
const many = makePdf(82);
await page.evaluate((b64) => {
  const dt = new DataTransfer();
  const bytes = Uint8Array.from(atob(b64), (c) => c.charCodeAt(0));
  dt.items.add(new File([bytes], "long.pdf", { type: "application/pdf" }));
  document.dispatchEvent(new ClipboardEvent("paste", { bubbles: true, clipboardData: dt }));
}, many.toString("base64"));
const sawProgress = await page.waitForFunction(() => /Rendering pages \d+\/80…/.test(document.body.innerText), null, { timeout: 15000 }).then(() => true).catch(() => false);
check("import progress shows “Rendering pages k/80…”", sawProgress);
await page.waitForFunction(() => document.body.innerText.includes("Added, with some parts missing"), null, { timeout: 60000 }).catch(() => {});
const warning = await page.getByRole("status").filter({ hasText: "Added, with some parts missing" }).innerText().catch(() => "");
check("over 80 pages: the warning card", warning.includes("Only the first 80 of 82 pages were added."), warning.replace(/\n/g, " / "));
b = await readBoard();
check("…and exactly 80 pages were added", b.images.length === 1 + 80, String(b.images.length));
const pdfPages = b.images.slice(1);
const cols = new Set(pdfPages.map((i) => Math.round(i.x))).size;
check("pages are laid out up to 4 wide", cols === 4, String(cols));
await page.keyboard.press("Meta+z");
b = await readBoard();
check("the whole file is one undo step", b.images.length === 1, String(b.images.length));

check("no console errors", errors.length === 0, errors.slice(0, 3).join(" | "));
await browser.close();
const failed = results.filter((r) => !r.ok);
console.log(`\n${results.length - failed.length}/${results.length} passed`);
process.exit(failed.length ? 1 : 0);

function makePdf(count) {
  const objects = ["<< /Type /Catalog /Pages 2 0 R >>", null];
  const kids = [];
  const content = "0 0.5 0 rg 10 10 80 80 re f";
  for (let i = 0; i < count; i++) {
    const pageNo = objects.length + 1;
    kids.push(`${pageNo} 0 R`);
    objects.push(`<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 140] /Contents ${pageNo + 1} 0 R /Resources << >> >>`);
    objects.push(`<< /Length ${content.length} >>\nstream\n${content}\nendstream`);
  }
  objects[1] = `<< /Type /Pages /Kids [${kids.join(" ")}] /Count ${count} >>`;
  let out = "%PDF-1.4\n";
  const offsets = [];
  objects.forEach((body, index) => {
    offsets.push(out.length);
    out += `${index + 1} 0 obj\n${body}\nendobj\n`;
  });
  const xref = out.length;
  out += `xref\n0 ${objects.length + 1}\n0000000000 65535 f \n`;
  for (const o of offsets) out += `${String(o).padStart(10, "0")} 00000 n \n`;
  out += `trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n${xref}\n%%EOF\n`;
  return Buffer.from(out, "latin1");
}
