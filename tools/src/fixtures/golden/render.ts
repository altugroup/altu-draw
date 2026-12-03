// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * Renders the golden pictures of the sample boards with the web renderer
 * (docs/PLAN.md §2 item 3; fixtures/golden/README.md).
 *
 *   pnpm fixtures:golden          rewrite fixtures/golden/*.png and index.json
 *   pnpm fixtures:golden:check    render again and compare with the stored
 *                                 pictures, pixel for pixel (exit 1 on any
 *                                 difference; diff pictures go to a temp dir)
 *
 * The stored pictures are exact for one browser build (named in
 * index.json). `--check` with another build compares within the
 * cross-renderer tolerance instead. GOLDEN_BROWSER=webkit|chromium|chrome
 * picks a browser by name.
 *
 * Options: `--only <board>` (repeatable) renders some boards only and leaves
 * the others' files alone; `--out <dir>` writes somewhere else.
 *
 * The pictures come from the dev-only page /dev/golden of the web app, in a
 * headless browser. A dev server on CANVAS_BASE (default
 * http://localhost:3010) is used if one is running; otherwise this script
 * starts one and stops it afterwards.
 */

import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { CROSS_RENDERER, describeDiff, diffImages, SAME_RENDERER } from "./diff.ts";
import { decodePng, encodePng } from "./png.ts";
import { BASE, devServer, launch } from "./stage.ts";

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), "../../../..");
const BOARDS = join(ROOT, "fixtures/boards");
const GOLDEN = join(ROOT, "fixtures/golden");

/** The fixed parameters of every golden render. */
const VIEWPORT = { height: 600, width: 800 };
const DPR = 2;
const VIEWS = ["fit", "home", "zoom"] as const;

const args = process.argv.slice(2);
const CHECK = args.includes("--check");
const only: string[] = [];
let outDir = GOLDEN;
for (let index = 0; index < args.length; index += 1) {
  if (args[index] === "--only") only.push(args[++index]);
  if (args[index] === "--out") outDir = resolve(process.env.INIT_CWD ?? process.cwd(), args[++index]);
}

// ── Render ─────────────────────────────────────────────────────────────

type Camera = { x: number; y: number; zoom: number };
type Shot = { board: string; camera: Camera; file: string; grid: boolean; view: string };
type RenderInfo = { camera: Camera; fonts: string[]; grid: boolean; images: number; texts: number };

const boards = readdirSync(BOARDS)
  .filter((name) => name.endsWith(".json"))
  .map((name) => name.slice(0, -5))
  .sort()
  .filter((name) => only.length === 0 || only.includes(name));

async function renderAll(into: string): Promise<{ engine: string; shots: Shot[] }> {
  const stopServer = await devServer();
  const { browser, engine } = await launch();
  const shots: Shot[] = [];
  try {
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

    for (const board of boards) {
      const json = JSON.parse(readFileSync(join(BOARDS, `${board}.json`), "utf8"));
      const hasLatex = (json.texts as { text: string }[]).some((box) => /\$|\\\(|\\\[/.test(box.text));
      for (const view of VIEWS) {
        const info = (await page.evaluate(
          ([data, name, width, height]) =>
            (window as unknown as { __golden: { render: (...a: unknown[]) => Promise<unknown> } }).__golden.render(data, name, width, height),
          [json, view, VIEWPORT.width, VIEWPORT.height] as const
        )) as RenderInfo;
        if (info.texts > 0 && !info.fonts.some((font) => /hanken/i.test(font))) {
          throw new Error(`${board}@${view}: the UI font (Hanken Grotesk) is not loaded`);
        }
        if (hasLatex) {
          const formulas = await page.locator(".katex").count();
          if (formulas === 0 || !info.fonts.some((font) => /katex/i.test(font))) {
            throw new Error(`${board}@${view}: LaTeX is not rendered (${formulas} formulas, fonts: ${info.fonts.join(", ")})`);
          }
        }
        const file = `${board}@${view}.png`;
        const png = await page.screenshot({ animations: "disabled", caret: "hide", scale: "device", type: "png" });
        writeFileSync(join(into, file), png);
        shots.push({ board, camera: info.camera, file, grid: info.grid, view });
        process.stdout.write(".");
      }
    }
    process.stdout.write("\n");
    if (problems.length > 0) throw new Error(`page errors while rendering:\n${problems.join("\n")}`);
  } finally {
    await browser.close();
    stopServer();
  }
  return { engine, shots };
}

function manifest(engine: string, shots: Shot[]): string {
  const lines = shots.map((shot) => `    ${JSON.stringify(shot)}`);
  return [
    "{",
    '  "schema": "altu-canvas/golden-index@1",',
    `  "about": "Golden renders of fixtures/boards. Generated by \`pnpm fixtures:golden\`; see README.md.",`,
    `  "renderer": ${JSON.stringify(engine)},`,
    `  "viewport": ${JSON.stringify({ ...VIEWPORT, dpr: DPR })},`,
    `  "pixels": ${JSON.stringify({ height: VIEWPORT.height * DPR, width: VIEWPORT.width * DPR })},`,
    '  "shots": [',
    lines.join(",\n"),
    "  ]",
    "}",
    "",
  ].join("\n");
}

// ── Main ───────────────────────────────────────────────────────────────

if (boards.length === 0) throw new Error(`no boards in ${BOARDS}`);

if (CHECK) {
  const temp = mkdtempSync(join(tmpdir(), "golden-check-"));
  const { engine, shots } = await renderAll(temp);
  // The stored pictures are exact for the browser build that made them.
  // Another build (or engine) is held to the cross-renderer tolerance.
  const storedWith = existsSync(join(GOLDEN, "index.json")) ? (JSON.parse(readFileSync(join(GOLDEN, "index.json"), "utf8")).renderer as string) : "";
  const tolerance = storedWith === engine ? SAME_RENDERER : CROSS_RENDERER;
  if (tolerance !== SAME_RENDERER) {
    console.log(`note: fixtures/golden was rendered with ${storedWith}, this run uses ${engine}: comparing with threshold ${tolerance.threshold}, max ratio ${tolerance.maxRatio}`);
  }
  let failed = 0;
  let worst = 0;
  for (const shot of shots) {
    const stored = join(GOLDEN, shot.file);
    if (!existsSync(stored)) {
      console.log(`MISSING ${shot.file}`);
      failed += 1;
      continue;
    }
    const result = diffImages(decodePng(readFileSync(stored)), decodePng(readFileSync(join(temp, shot.file))), tolerance);
    worst = Math.max(worst, result.maxDelta);
    if (!result.match) {
      failed += 1;
      const diff = join(temp, shot.file.replace(/\.png$/, ".diff.png"));
      if (result.image) writeFileSync(diff, encodePng(result.image));
      console.log(`DIFFERENT ${shot.file}: ${describeDiff(result)} → ${diff}`);
    }
  }
  const expected = only.length === 0 ? readdirSync(GOLDEN).filter((name) => name.endsWith(".png")) : [];
  const stale = expected.filter((name) => !shots.some((shot) => shot.file === name));
  for (const name of stale) console.log(`STALE ${name} (no such board or view)`);
  console.log(
    `golden renders: ${shots.length} pictures rendered with ${engine}; ${shots.length - failed} ${tolerance === SAME_RENDERER ? "identical to" : "within tolerance of"} fixtures/golden, ${failed} different, ${stale.length} stale (largest channel difference ${worst})`
  );
  if (failed > 0 || stale.length > 0) {
    console.log(`rendered pictures and diffs are in ${temp}`);
    process.exit(1);
  }
  rmSync(temp, { force: true, recursive: true });
} else {
  mkdirSync(outDir, { recursive: true });
  const { engine, shots } = await renderAll(outDir);
  if (only.length === 0) {
    for (const name of readdirSync(outDir)) {
      if (name.endsWith(".png") && !shots.some((shot) => shot.file === name)) rmSync(join(outDir, name));
    }
    writeFileSync(join(outDir, "index.json"), manifest(engine, shots));
  }
  console.log(`golden renders: ${shots.length} pictures (${boards.length} boards × ${VIEWS.length} views) written to ${outDir} with ${engine}`);
}
