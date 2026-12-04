// SPDX-License-Identifier: AGPL-3.0-or-later

import { existsSync, readdirSync, readFileSync, statSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";

/**
 * The public promise (privacy policy §4; engineering checklist D6b and D4):
 * notes, images and exports never pass through the web server. The server
 * has routes for billing, webhooks, account deletion and maintenance only,
 * and they handle identifiers.
 *
 * This check fails when a route appears that is not on the list, when a
 * route can reach the code that reads or writes boards, when a server
 * action or `next/image` appears, when the service-role key or server code
 * is referenced from the client side, or when a middleware/proxy file is
 * added. Changing the list is a change to what the privacy policy says.
 */

const SRC = fileURLToPath(new URL("..", import.meta.url)).replace(/[\\/]+$/, "");
const WEB = path.dirname(SRC);
const APP = path.join(SRC, "app");
const API = path.join(APP, "api");

/** Every route the server may have, as directories under src/app/api. */
export const ALLOWED_API_ROUTES = [
  "account/delete",
  // The App Review demo sign-in: an address and a code in, a session out.
  "auth/review-code",
  "billing/apple/notifications",
  "billing/apple/sync",
  "billing/renewal-reminders",
  "billing/stripe/checkout",
  "billing/stripe/portal",
  "billing/stripe/webhook",
  "billing/stripe/withdraw",
  "maintenance/purge",
  "maintenance/report-alert",
];

/** The one route handler outside src/app/api: sample pictures for the golden-render page, development only. */
const DEV_ROUTE = "dev/golden/files/[name]/route.ts";

/** Where board content is read, written, encoded or drawn. No route may reach these. */
const CONTENT_DIRS = ["app/_lib/store", "app/_lib/codec", "app/_lib/board", "app/_lib/sync", "app/_lib/stickers", "app/_components"];

const SOURCE = /\.(ts|tsx|js|jsx|mjs|cjs)$/;
const ROUTE_FILE = /^route\.(ts|tsx|js|jsx|mjs)$/;
const posix = (file: string) => file.split(path.sep).join("/");
const rel = (file: string) => posix(path.relative(SRC, file));

function walk(dir: string): string[] {
  if (!existsSync(dir)) return [];
  return readdirSync(dir).flatMap((name) => {
    const full = path.join(dir, name);
    if (name === "node_modules") return [];
    return statSync(full).isDirectory() ? walk(full) : [full];
  });
}

/** The module specifiers a source text imports, re-exports or requires. */
export function importsOf(source: string): string[] {
  const found: string[] = [];
  const patterns = [
    /\b(?:import|export)\b[^;'"`]*?\bfrom\s*["']([^"']+)["']/g,
    /\bimport\s*["']([^"']+)["']/g,
    /\b(?:import|require)\s*\(\s*["'`]([^"'`]+)["'`]/g,
  ];
  for (const pattern of patterns) for (const match of source.matchAll(pattern)) found.push(match[1]);
  return found;
}

/** The file a specifier names, when it is one of ours (relative or `@/`); null for packages. */
function resolve(specifier: string, from: string): string | null {
  const base = specifier.startsWith("@/") ? path.join(SRC, specifier.slice(2)) : specifier.startsWith(".") ? path.resolve(path.dirname(from), specifier) : null;
  if (!base) return null;
  const candidates = [base, ...[".ts", ".tsx", ".js", ".jsx", ".mjs"].map((ext) => base + ext), ...["index.ts", "index.tsx", "index.js"].map((name) => path.join(base, name))];
  return candidates.find((candidate) => existsSync(candidate) && statSync(candidate).isFile()) ?? `${base} (unresolved)`;
}

/** Every file of ours reachable from `entry` through imports. */
function reachable(entry: string): string[] {
  const seen = new Set<string>();
  const queue = [entry];
  while (queue.length > 0) {
    const file = queue.pop()!;
    if (seen.has(file)) continue;
    seen.add(file);
    if (!existsSync(file)) continue;
    for (const specifier of importsOf(readFileSync(file, "utf8"))) {
      const target = resolve(specifier, file);
      if (target) queue.push(target);
    }
  }
  return [...seen];
}

export const hasServerDirective = (source: string) => /^\s*(["'])use server\1/m.test(source);
export const importsNextImage = (source: string) => importsOf(source).some((specifier) => specifier === "next/image" || specifier.startsWith("next/image/"));
const inContentDir = (file: string) => CONTENT_DIRS.some((dir) => rel(file) === dir || rel(file).startsWith(`${dir}/`));

const routeFiles = walk(APP).filter((file) => ROUTE_FILE.test(path.basename(file)));
const apiRoutes = routeFiles.filter((file) => rel(file).startsWith("app/api/"));
const sources = walk(SRC).filter((file) => SOURCE.test(file));

describe("no user content through the server", () => {
  it("the detectors detect (so the checks below can fail)", () => {
    expect(importsOf(`import a from "./a";\nimport type { B } from '@/b';\nexport * from "../c";\nimport "server-only";\nconst d = await import("./d");\nconst e = require("./e");\nexport { f } from "./f";`)).toEqual(
      expect.arrayContaining(["./a", "@/b", "../c", "server-only", "./d", "./e", "./f"])
    );
    expect(importsOf(`import {\n  x,\n  y,\n} from "@/app/_lib/store/boards";`)).toEqual(["@/app/_lib/store/boards"]);
    expect(hasServerDirective(`"use server";\nexport async function save() {}`)).toBe(true);
    expect(hasServerDirective(`export async function save() {\n  'use server';\n}`)).toBe(true);
    expect(hasServerDirective(`// talks about "use server" only`)).toBe(false);
    expect(importsNextImage(`import Image from "next/image";`)).toBe(true);
    expect(importsNextImage(`import Link from "next/link";`)).toBe(false);
    expect(inContentDir(path.join(SRC, "app/_lib/store/supabase.ts"))).toBe(true);
    expect(inContentDir(path.join(SRC, "app/_components/Board.tsx"))).toBe(true);
    expect(inContentDir(path.join(SRC, "server/core.ts"))).toBe(false);
    expect(ROUTE_FILE.test("route.ts") && ROUTE_FILE.test("route.tsx") && !ROUTE_FILE.test("router.ts")).toBe(true);
  });

  it("(a) only the listed routes exist under src/app/api", () => {
    const found = apiRoutes.map((file) => posix(path.relative(API, path.dirname(file))));
    expect(found.filter((route) => !ALLOWED_API_ROUTES.includes(route))).toEqual([]);
    // The Stripe routes are this repository's own; they must be there for the check to mean anything.
    expect(found).toEqual(expect.arrayContaining(ALLOWED_API_ROUTES.filter((route) => route.startsWith("billing/stripe/") || route === "billing/renewal-reminders")));
    // No Pages Router API either.
    expect(existsSync(path.join(SRC, "pages"))).toBe(false);
    expect(existsSync(path.join(WEB, "pages"))).toBe(false);
  });

  it("(b) the only route handler outside src/app/api is the development-only sample-picture route", () => {
    const others = routeFiles.filter((file) => !rel(file).startsWith("app/api/")).map((file) => posix(path.relative(APP, file)));
    expect(others.filter((route) => route !== DEV_ROUTE)).toEqual([]);
    const dev = path.join(APP, DEV_ROUTE);
    if (existsSync(dev)) {
      const source = readFileSync(dev, "utf8");
      // The first statement of the handler turns every non-development request away.
      expect(source).toMatch(/export async function GET\([^)]*\)\s*\{\s*if \(process\.env\.NODE_ENV !== "development"\) return new Response\(null, \{ status: 404 \}\);/);
      expect(source.match(/export\s+(?:async\s+)?(?:function|const)\s+(GET|POST|PUT|PATCH|DELETE|HEAD|OPTIONS)\b/g)).toHaveLength(1);
    }
  });

  it("(c) no route can reach the code that reads, writes, encodes or draws boards", () => {
    for (const route of routeFiles) {
      const graph = reachable(route);
      expect(graph.filter(inContentDir).map(rel), `${rel(route)} reaches board code`).toEqual([]);
      expect(graph.filter((file) => file.endsWith("(unresolved)")).map(rel), `${rel(route)} has an import this check cannot follow`).toEqual([]);
    }
  });

  it("(d) no server action, no next/image, and nothing client-side touches the service-role key or server code", () => {
    const server = (file: string) => rel(file).startsWith("server/") || rel(file).startsWith("app/api/");
    const problems: string[] = [];
    for (const file of sources) {
      // This file quotes what it looks for.
      if (rel(file) === "server/no-content.test.ts") continue;
      const source = readFileSync(file, "utf8");
      if (hasServerDirective(source)) problems.push(`${rel(file)}: "use server"`);
      if (importsNextImage(source)) problems.push(`${rel(file)}: next/image`);
      if (server(file)) continue;
      if (source.includes("SUPABASE_SERVICE_ROLE_KEY")) problems.push(`${rel(file)}: names the service-role key`);
      for (const specifier of importsOf(source)) {
        const target = resolve(specifier, file);
        if (target && (rel(target) === "server" || rel(target).startsWith("server/"))) problems.push(`${rel(file)}: imports ${specifier}`);
      }
    }
    expect(problems).toEqual([]);
  });

  it("(e) there is no middleware or proxy file", () => {
    const names = ["middleware", "proxy"].flatMap((name) => [".ts", ".tsx", ".js", ".mjs"].map((ext) => name + ext));
    expect([SRC, WEB].flatMap((dir) => names.map((name) => path.join(dir, name))).filter((file) => existsSync(file))).toEqual([]);
  });
});
