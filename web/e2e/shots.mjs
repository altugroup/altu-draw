// SPDX-License-Identifier: AGPL-3.0-or-later

// Stage 3 screenshots: board with toolbar, ⋯ menu, sticker drawer, account
// panel, shape dropdown with hints — at desktop and both iPad sizes.
import { resolve } from "node:path";
import { BASE, launch, newUser, ready, signedInContext } from "./lib.mjs";
import { mkdirSync } from "node:fs";

const OUT = resolve(process.argv[2] ?? "../../docs/screenshots");
mkdirSync(OUT, { recursive: true });
const sizes = [
  { name: "desktop", width: 1440, height: 900, touch: false },
  { name: "ipad-landscape", width: 1180, height: 820, touch: true },
  { name: "ipad-portrait", width: 820, height: 1180, touch: true },
];

const browser = await launch();
const user = await newUser("shots");

for (const size of sizes) {
  const context = await signedInContext(browser, user, {
    deviceScaleFactor: 2,
    hasTouch: size.touch,
    viewport: { width: size.width, height: size.height },
  });
  const page = await context.newPage();
  await page.goto(BASE + "/app");
  await ready(page);
  await page.getByRole("button", { name: "New board" }).first().click();
  await page.waitForURL(/\/c\//);
  await page.waitForSelector("canvas");
  await page.waitForTimeout(600);

  const stroke = async (pts) => {
    await page.mouse.move(...pts[0]);
    await page.mouse.down();
    for (const p of pts.slice(1)) await page.mouse.move(...p, { steps: 4 });
    await page.mouse.up();
  };
  const cx = size.width / 2;
  const cy = size.height / 2;
  // A bit of content: a squiggle, a highlighter line, a circle, a text box.
  await stroke([[cx - 300, cy], [cx - 250, cy - 40], [cx - 190, cy + 30], [cx - 130, cy - 20]]);
  await page.keyboard.press("h");
  await page.getByRole("button", { name: "Use #2563eb" }).click();
  await stroke([[cx - 60, cy - 60], [cx + 80, cy + 60]]);
  await page.keyboard.press("p");
  await page.keyboard.press("c");
  await page.getByRole("button", { name: "Use #e4572e" }).click();
  await stroke([[cx + 200, cy], [cx + 260, cy]]);
  await page.keyboard.press("f");
  await page.getByRole("button", { name: "Use #ffffff" }).click();
  await page.mouse.move(cx - 300, cy + 120);
  await page.keyboard.press("t");
  await page.keyboard.type("Area $A = \\pi r^2$");
  await page.keyboard.press("Escape");
  await page.keyboard.press("p");
  // Save a sticker so the drawer has tiles.
  await page.keyboard.press("v");
  await stroke([[cx - 330, cy - 80], [cx - 100, cy + 60]]);
  await page.waitForTimeout(100);
  await page.getByRole("button", { name: "Stickers" }).click();
  await page.getByRole("button", { name: "Save selection as sticker" }).click();
  await page.waitForTimeout(300);
  await page.keyboard.press("Escape");
  await page.keyboard.press("Escape");
  await page.keyboard.press("p");
  await page.mouse.move(cx, size.height - 40);
  await page.waitForTimeout(200);

  const shot = async (name) => {
    await page.waitForTimeout(250);
    await page.screenshot({ path: `${OUT}/${size.name}-${name}.png` });
  };
  await shot("board");

  await page.getByRole("button", { name: "More tools" }).click();
  await shot("more-menu");
  await page.keyboard.press("Escape");

  await page.getByRole("button", { name: "Stickers" }).click();
  // Rest the mouse on the drawer's hint text (no brush preview, no hover).
  await page.getByText("Press a sticker's number").hover();
  await shot("sticker-drawer");
  await page.keyboard.press("Escape");

  await page.getByRole("button", { name: "Account" }).click();
  await shot("account-panel");
  await page.keyboard.press("Escape");

  await page.keyboard.press("?");
  await page.getByRole("button", { name: "Shape" }).click();
  await shot("shape-dropdown-hints");
  await page.keyboard.press("Escape");
  await page.keyboard.press("?");

  await context.close();
}
await browser.close();
console.log("done");
