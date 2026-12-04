// SPDX-License-Identifier: AGPL-3.0-or-later

import { BASE, launch, newUser, ready, signedInContext, sleep } from "./lib.mjs";

const results = [];
const check = (name, ok, detail = "") => {
  results.push({ name, ok });
  console.log(`${ok ? "PASS" : "FAIL"} ${name}${detail ? " — " + detail : ""}`);
};

const browser = await launch();
const user = await newUser("dbl");
const context = await signedInContext(browser, user);
const page = await context.newPage();
const errors = [];
page.on("pageerror", (e) => errors.push(String(e)));

await page.goto(BASE + "/app");
await page.getByRole("button", { name: "New board" }).first().click();
await page.waitForURL(/\/c\//);
const id = decodeURIComponent(page.url().split("/c/")[1]);
await sleep(800);

// A 1×1 PNG, as an image behind the ink at (400,300) 200×150, and a text box.
const png =
  "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==";
await ready(page);
await page.evaluate(
  async ({ id, png }) => {
    const account = window.__altu.account;
    const file = await account.files.put(await (await fetch(png)).blob(), "png", 1, 1);
    const p = account.device;
    const image = { file, height: 150, id: "00000000000000a1", layer: "behind", order: 0, width: 200, x: 400, y: 300 };
    const text = { color: "#ffffff", fontSize: 18, height: 80, id: "00000000000000b1", text: "hello", width: 260, x: 100, y: 500 };
    await account.boards.importBoard(
      id,
      {
        records: [
          { c: 1, d: image, id: image.id, k: "image", oc: 1, op: p, p },
          { c: 2, d: text, id: text.id, k: "text", oc: 2, op: p, p },
        ],
        tombstones: [],
      },
      crypto.randomUUID()
    );
  },
  { id, png }
);
await page.reload();
await page.waitForSelector("canvas");
await sleep(600);

const board = () =>
  page.evaluate((id) => window.__altu.account.boards.stored(id), id);
const deleteShown = async () => (await page.getByRole("button", { name: "Delete" }).count()) > 0;

// Mouse double-click on the image activates it and removes the click specks.
await page.mouse.dblclick(500, 375);
await sleep(700);
check("double-click on an image activates it (Delete shows)", await deleteShown());
check("the double-click's click specks are removed", (await board()).strokes.length === 0, String((await board()).strokes.length));

// One press deactivates it and draws nothing (spec §18.8).
await page.mouse.click(800, 600);
await sleep(700);
check("one press deactivates the image", !(await deleteShown()));
check("…and draws nothing", (await board()).strokes.length === 0);

// Pencil double-tap on the image.
const cdp = await context.newCDPSession(page);
const penTap = async (x, y) => {
  const base = { button: "left", pointerType: "pen", clickCount: 1 };
  await cdp.send("Input.dispatchMouseEvent", { ...base, type: "mousePressed", x, y, buttons: 1 });
  await cdp.send("Input.dispatchMouseEvent", { ...base, type: "mouseReleased", x, y, buttons: 0 });
};
await penTap(500, 380);
await sleep(120);
await penTap(505, 383);
await sleep(700);
// Two quick taps of the tip are writing (spec §8.2): nothing is activated.
check("Pencil double-tap on an image does not activate it", !(await deleteShown()));
check("…and its two dots stay", (await board()).strokes.length === 2, String((await board()).strokes.length));
await sleep(900);
await page.mouse.dblclick(450, 330);
await sleep(300);
await page.keyboard.press("Escape");
await sleep(100);
check("Escape deactivates it", !(await deleteShown()));

// "=" written quickly far apart from any box stays as two marks.
await penTap(900, 200);
await sleep(100);
await penTap(905, 202);
await sleep(700);
check("two quick pen taps on empty board stay as two dots", (await board()).strokes.length === 4, String((await board()).strokes.length));

// Double-click on the text box: switches to Text, editing that box.
await page.mouse.dblclick(150, 530);
await sleep(300);
const textPressed = await page.getByRole("button", { name: "Text" }).getAttribute("aria-pressed");
check("double-click on a text box switches to the Text tool", textPressed === "true");

// Backspace deletes an active image as one undo step.
await page.keyboard.press("d");
await page.mouse.dblclick(500, 375);
await sleep(200);
await page.keyboard.press("Backspace");
await sleep(700);
check("Backspace deletes the active image", (await board()).images.length === 0);
await page.keyboard.press("Meta+z");
await sleep(700);
check("undo brings it back", (await board()).images.length === 1);

check("no page errors", errors.length === 0, errors.join(" | "));
await browser.close();
const failed = results.filter((r) => !r.ok);
console.log(`\n${results.length - failed.length}/${results.length} passed`);
