// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * What the golden tools share: the headless browser and the dev server that
 * serves /dev/golden (fixtures/golden/README.md).
 */

import { spawn, type ChildProcess } from "node:child_process";
import { existsSync, readdirSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium, webkit, type Browser, type BrowserType } from "playwright-core";

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), "../../../..");

// ── Browser ────────────────────────────────────────────────────────────

export type Launched = { browser: Browser; engine: string };

/** Newest installed Playwright build of `prefix` (e.g. chromium_headless_shell-1194), or null. */
function installedBuild(prefix: string, executable: string[]): string | null {
  const cache = process.env.PLAYWRIGHT_BROWSERS_PATH ?? join(homedir(), "Library/Caches/ms-playwright");
  if (!existsSync(cache)) return null;
  const builds = readdirSync(cache)
    .filter((name) => name.startsWith(`${prefix}-`))
    .sort((a, b) => Number(b.split("-").pop()) - Number(a.split("-").pop()));
  for (const build of builds) {
    for (const path of executable) {
      const full = join(cache, build, path);
      if (existsSync(full)) return full;
    }
  }
  return null;
}

/**
 * WebKit when the build this playwright-core drives is installed (it renders
 * like Safari on the iPad); otherwise Chromium: Playwright's own build if
 * there is one, else Google Chrome. `wanted` (default: GOLDEN_BROWSER) picks
 * one of them by name: "webkit", "chromium" or "chrome".
 */
export async function launch(wanted = process.env.GOLDEN_BROWSER?.toLowerCase()): Promise<Launched> {
  const attempts: [string, BrowserType, { executablePath?: string }][] = [];
  if (existsSync(webkit.executablePath())) attempts.push(["WebKit (Playwright)", webkit, {}]);
  if (existsSync(chromium.executablePath())) attempts.push(["Chromium (Playwright)", chromium, {}]);
  const shell = installedBuild("chromium_headless_shell", ["chrome-mac/headless_shell", "chrome-linux/headless_shell"]);
  if (shell) attempts.push(["Chromium headless shell (Playwright)", chromium, { executablePath: shell }]);
  const chrome = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
  if (existsSync(chrome)) attempts.push(["Google Chrome", chromium, { executablePath: chrome }]);
  // GOLDEN_BROWSER=chrome (or webkit, chromium) picks one of them by name.
  for (const [name, type, options] of attempts.filter(([name]) => !wanted || name.toLowerCase().includes(wanted))) {
    try {
      const browser = await type.launch({ ...options, timeout: 30_000 });
      return { browser, engine: `${name} ${browser.version()}` };
    } catch (error) {
      console.warn(`could not start ${name}: ${String((error as Error).message).split("\n")[0]}`);
    }
  }
  throw new Error("no browser to render with: install one with `pnpm --filter @altu-canvas/tools exec playwright-core install webkit`");
}

// ── Dev server ─────────────────────────────────────────────────────────

export const BASE = process.env.CANVAS_BASE ?? "http://localhost:3010";

async function reachable(): Promise<boolean> {
  try {
    const response = await fetch(`${BASE}/dev/golden`, { signal: AbortSignal.timeout(20_000) });
    return response.ok;
  } catch {
    return false;
  }
}

export async function devServer(): Promise<() => void> {
  if (await reachable()) return () => {};
  const port = new URL(BASE).port || "3010";
  console.log(`starting the dev server on port ${port}…`);
  const child: ChildProcess = spawn("pnpm", ["--filter", "altu-canvas", "dev", "-p", port], {
    cwd: ROOT,
    detached: true,
    stdio: "ignore",
  });
  const stop = () => {
    try {
      if (child.pid) process.kill(-child.pid, "SIGTERM");
    } catch {
      // Already gone.
    }
  };
  const deadline = Date.now() + 120_000;
  while (Date.now() < deadline) {
    if (await reachable()) return stop;
    await new Promise((done) => setTimeout(done, 500));
  }
  stop();
  throw new Error(`the dev server did not answer on ${BASE}/dev/golden`);
}
