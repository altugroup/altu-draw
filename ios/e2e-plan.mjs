// SPDX-License-Identifier: AGPL-3.0-or-later

// The iPad's plan tests (docs/PLAN.md §7, phase 7b): the paywall, Settings,
// export, a subscription and its lapse, purchases through a StoreKit test
// session, and account deletion — CanvasUITests/PlanTwinTests and
// PurchaseTests.
//
//   node ios/e2e-plan.mjs            the plan and purchase tests
//   node ios/e2e-plan.mjs --all      every XCUITest, the plan tests included
//   node ios/e2e-plan.mjs <xcodebuild -only-testing: value> …
//
// Needs the local Supabase stack (`pnpm db:start`), a booted iPad simulator
// (IOS_SIMULATOR), the Xcode project (`pnpm ios:generate`), and the web
// server with the local stack's keys, which also accepts StoreKit-test
// purchases (never a production build):
//
//   APPLE_BUNDLE_ID=se.altu.draw APPLE_ENVIRONMENT=Xcode node web/e2e/server.mjs      (port 3011)
//
// The tests switch `app_config.billing_enabled` on for the whole local stack
// while they run, so do not run another suite at the same time.
//
// The local stack's service-role key is read from `supabase status` and
// handed to the test runner in its environment. It is never written to a
// file, and it is the key of the local development stack only.

import { spawnSync } from "node:child_process";
import { dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { stackEnv } from "../web/e2e/lib.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const SIMULATOR = process.env.IOS_SIMULATOR ?? "iPad Pro 13-inch (M5)";
const WEB = process.env.PLAN_WEB_URL ?? "http://127.0.0.1:3011";
const env = stackEnv();
if (!/^https?:\/\/(127\.0\.0\.1|localhost)[:/]/.test(env.API_URL)) {
  console.error(`The plan tests only run against the local stack; this one is at ${env.API_URL}.`);
  process.exit(1);
}

const args = process.argv.slice(2);
const all = args.includes("--all");
const only = args.filter((arg) => !arg.startsWith("--"));
const picked = all ? [] : (only.length ? only : ["CanvasUITests/PlanTwinTests", "CanvasUITests/PurchaseTests"]).map((name) => `-only-testing:${name}`);

const web = await fetch(`${WEB}/api/account/delete`, { body: "{}", headers: { "content-type": "application/json" }, method: "POST" }).then((r) => r.status, () => 0);
if (web !== 401) console.warn(`The web server at ${WEB} did not answer as expected (${web}): the purchase and account-deletion tests will fail or be skipped.`);

const run = spawnSync(
  "xcodebuild",
  ["-project", "Canvas.xcodeproj", "-scheme", "Canvas", "-destination", `platform=iOS Simulator,name=${SIMULATOR}`,
    ...(process.env.IOS_DERIVED_DATA ? ["-derivedDataPath", process.env.IOS_DERIVED_DATA] : []),
    process.env.IOS_TEST_ACTION ?? "test", ...picked],
  {
    cwd: here,
    env: { ...process.env, TEST_RUNNER_PLAN_WEB_URL: WEB, TEST_RUNNER_SERVICE_KEY: env.SERVICE_ROLE_KEY },
    stdio: "inherit",
  }
);
process.exit(run.status ?? 1);
