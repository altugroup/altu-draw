// SPDX-License-Identifier: AGPL-3.0-or-later

import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  // A self-contained server in .next/standalone, for a Docker image. Only `next build` uses it; `next dev` is unaffected.
  output: "standalone",
  // `next dev` otherwise writes an AGENTS.md into the project when it
  // detects a coding agent (the documented `agentRules` option, default on).
  agentRules: false,
  // No floating Next.js badge in dev: it sits where the notice cards go.
  devIndicators: false,
  // Let another device on the local network (an iPad signed in to this
  // laptop) open `next dev` by IP. Without it the dev server refuses the
  // page's dev-only connections and the canvas never comes alive.
  // Two server-side switches the browser code needs to know about, copied
  // into the bundle at build time so there is one variable for each:
  // ALTU_HOSTED=1 (Altu's own hosted service: landing page and legal links)
  // and STRIPE_MANAGED_PAYMENTS=1 (Link, not Altu, is the seller on the web).
  env: {
    NEXT_PUBLIC_ALTU_HOSTED: process.env.ALTU_HOSTED === "1" ? "1" : "",
    NEXT_PUBLIC_STRIPE_MANAGED: process.env.STRIPE_MANAGED_PAYMENTS === "1" ? "1" : "",
  },
  // A second dev server beside the usual one (web/e2e/server.mjs) keeps its
  // files apart with NEXT_DIST_DIR.
  distDir: process.env.NEXT_DIST_DIR || ".next",
  allowedDevOrigins: ["127.0.0.1", "10.*.*.*", "192.168.*.*", "172.*.*.*", "*.local"],
};

export default nextConfig;
