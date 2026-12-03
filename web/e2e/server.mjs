// SPDX-License-Identifier: AGPL-3.0-or-later

// A dev server for the checks that need the web server's own routes
// (plan.mjs: account deletion, the purge). It runs beside the usual one, on
// port 3011, with the LOCAL Supabase stack's service-role key and a cron
// secret in its environment. The key is read from `supabase status` when the
// server starts and is never written to a file.
//
//   node server.mjs            # then: CANVAS_BASE=http://localhost:3011 node plan.mjs
//   ALTU_HOSTED=1 node server.mjs 3012   # a copy that behaves as Altu's hosted service
import { spawn } from "node:child_process";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { stackEnv } from "./lib.mjs";

const port = process.argv[2] ?? "3011";
const stack = stackEnv();
if (!/^https?:\/\/(127\.0\.0\.1|localhost)[:/]/.test(stack.API_URL)) {
  console.error(`refusing: ${stack.API_URL} is not a local stack`);
  process.exit(1);
}
const child = spawn("pnpm", ["exec", "next", "dev", "--webpack", "-p", port], {
  cwd: resolve(dirname(fileURLToPath(import.meta.url)), ".."),
  env: {
    ...process.env,
    CRON_SECRET: process.env.CRON_SECRET ?? "local-cron-secret",
    NEXT_DIST_DIR: `.next-e2e/${port}`,
    SUPABASE_SERVICE_ROLE_KEY: stack.SERVICE_ROLE_KEY,
    SUPABASE_URL: stack.API_URL,
  },
  stdio: "inherit",
});
for (const signal of ["SIGINT", "SIGTERM"]) process.on(signal, () => child.kill(signal));
child.on("exit", (code) => process.exit(code ?? 0));
