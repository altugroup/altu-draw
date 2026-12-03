// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * Checks that a translucent neon stroke has a translucent core in WebKit
 * (fixtures/golden/README.md § The neon core in WebKit).
 *
 *   pnpm fixtures:golden:neon
 *
 * WebKit paints at full alpha when, within one save level, the shadow
 * changed since the previous draw and `globalAlpha` did not. In the neon
 * brush that was the white core: a stroke at 35% opacity got a solid white
 * core in Safari, against spec §9.1 ("at the stroke opacity"), Chromium and
 * the iPad app. `drawNeon` (web/src/app/_lib/board/render/strokes.ts) works
 * around it; this script holds it to that.
 *
 * It draws one neon line at opacity 0.35 through the real renderer (the
 * dev-only page /dev/golden), on the black board and on a white fill, in
 * WebKit and in Chromium, and reads the pixels at the middle of the line.
 * In WebKit the core must not be white, and must be within a few levels of
 * Chromium's. An opaque stroke is drawn as well: its core must be white, so
 * that a pass cannot come from reading the wrong pixels.
 *
 * Needs both browsers (Playwright's WebKit; Playwright's Chromium or Google
 * Chrome) and uses the dev server like `pnpm fixtures:golden`. Exit 1 on a
 * failure or a missing browser.
 */

import { decodePng } from "./png.ts";
import { BASE, devServer, launch, type Launched } from "./stage.ts";

const VIEWPORT = { height: 600, width: 800 };
const DPR = 2;
const COLOUR = "#F7B5A6";
const OPACITY = 0.35;
/** Board units; at the `zoom` view (250%) the core is 18 CSS px wide. */
const WIDTH = 16;

/** A channel of the core must be at least this far below 255 to count as "not white". */
const NOT_WHITE = 16;
/** Largest channel difference allowed between WebKit's and Chromium's core. */
const CLOSE = 12;

type Rgb = [number, number, number];
type Scene = { background: "black" | "white"; name: string; opacity: number };

const SCENES: Scene[] = [
  { background: "black", name: "opacity 0.35 on black", opacity: OPACITY },
  { background: "white", name: "opacity 0.35 on white", opacity: OPACITY },
  { background: "black", name: "opacity 1 on black (control)", opacity: 1 },
];

/** The neon line first, so the `zoom` view centres on it; fills are painted under all ink. */
function board(scene: Scene) {
  const line = {
    brush: "neon",
    color: COLOUR,
    geometry: { from: { x: 100, y: 300 }, kind: "line", to: { x: 700, y: 300 } },
    id: "neon-line",
    opacity: scene.opacity,
    precision: 4,
    width: WIDTH,
  };
  const sheet = {
    brush: "pen",
    color: "#ffffff",
    fill: "#ffffff",
    geometry: { kind: "square", side: 800, x: 0, y: -100 },
    id: "white-sheet",
    opacity: 1,
    precision: 4,
    width: 1,
  };
  return { images: [], strokes: scene.background === "white" ? [line, sheet] : [line], texts: [], version: 1 };
}

/** Mean colour of the 5 × 5 device pixels at the centre of the picture: the middle of the core. */
function centre(png: Uint8Array): Rgb {
  const image = decodePng(png);
  const sum = [0, 0, 0];
  const cx = image.width >> 1;
  const cy = image.height >> 1;
  for (let y = cy - 2; y <= cy + 2; y += 1) {
    for (let x = cx - 2; x <= cx + 2; x += 1) {
      const at = (y * image.width + x) * 4;
      for (let channel = 0; channel < 3; channel += 1) sum[channel] += image.data[at + channel];
    }
  }
  return sum.map((value) => Math.round(value / 25)) as Rgb;
}

async function cores({ browser }: Launched): Promise<Rgb[]> {
  const context = await browser.newContext({
    colorScheme: "light",
    deviceScaleFactor: DPR,
    locale: "en-US",
    reducedMotion: "reduce",
    timezoneId: "UTC",
    viewport: VIEWPORT,
  });
  const page = await context.newPage();
  const problems: string[] = [];
  page.on("pageerror", (error) => problems.push(String(error)));
  await page.goto(`${BASE}/dev/golden`, { waitUntil: "networkidle" });
  await page.waitForFunction(() => "__golden" in window, undefined, { timeout: 60_000 });
  const result: Rgb[] = [];
  for (const scene of SCENES) {
    await page.evaluate(
      ([data, width, height]) =>
        (window as unknown as { __golden: { render: (...a: unknown[]) => Promise<unknown> } }).__golden.render(data, "zoom", width, height),
      [board(scene), VIEWPORT.width, VIEWPORT.height] as const
    );
    result.push(centre(await page.screenshot({ animations: "disabled", caret: "hide", scale: "device", type: "png" })));
  }
  if (problems.length > 0) throw new Error(`page errors while rendering:\n${problems.join("\n")}`);
  return result;
}

async function start(wanted: string, install: string): Promise<Launched> {
  try {
    return await launch(wanted);
  } catch {
    throw new Error(`this check needs ${install}`);
  }
}

const stopServer = await devServer();
let failed = 0;
try {
  const browsers: Launched[] = [];
  const measured: Rgb[][] = [];
  try {
    browsers.push(await start("webkit", "Playwright's WebKit: pnpm --filter @altu-canvas/tools exec playwright-core install webkit"));
    browsers.push(await start("chrom", "Chromium: pnpm --filter @altu-canvas/tools exec playwright-core install chromium (or install Google Chrome)"));
    for (const launched of browsers) measured.push(await cores(launched));
  } finally {
    for (const { browser } of browsers) await browser.close();
  }
  const [webkitCores, chromiumCores] = measured;
  console.log(`core of a neon line, ${COLOUR}, width ${WIDTH} at 250%: ${browsers[0].engine} | ${browsers[1].engine}`);
  SCENES.forEach((scene, index) => {
    const inWebKit = webkitCores[index];
    const inChromium = chromiumCores[index];
    const apart = Math.max(...inWebKit.map((value, channel) => Math.abs(value - inChromium[channel])));
    const belowWhite = (rgb: Rgb) => 255 - Math.min(...rgb);
    const reasons: string[] = [];
    if (scene.opacity < 1) {
      if (belowWhite(inWebKit) < NOT_WHITE) reasons.push("the core is solid white in WebKit");
      if (belowWhite(inChromium) < NOT_WHITE) reasons.push("the core is solid white in Chromium");
    } else {
      if (belowWhite(inWebKit) > 2 || belowWhite(inChromium) > 2) reasons.push("an opaque stroke's core is not white: the wrong pixels were read");
    }
    if (apart > CLOSE) reasons.push(`WebKit and Chromium are ${apart} levels apart (limit ${CLOSE})`);
    if (reasons.length > 0) failed += 1;
    console.log(
      `${reasons.length > 0 ? "FAIL" : "ok  "} ${scene.name.padEnd(30)} rgb(${inWebKit.join(", ")}) | rgb(${inChromium.join(", ")})  apart ${apart}${reasons.length > 0 ? `  — ${reasons.join("; ")}` : ""}`
    );
  });
} finally {
  stopServer();
}
console.log(failed === 0 ? `neon core in WebKit: ${SCENES.length} scenes ok` : `neon core in WebKit: ${failed} of ${SCENES.length} scenes failed`);
if (failed > 0) process.exit(1);
