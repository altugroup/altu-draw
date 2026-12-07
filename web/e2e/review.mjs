// SPDX-License-Identifier: AGPL-3.0-or-later

// The App Review demo sign-in (rebuild-spec §17.1 "App Review sign-in"):
// the review account signs in with its fixed code through the ordinary
// sign-in page, anything else is refused as a wrong code, and a server
// without the review settings has no such route.
//
// Needs the local stack and a dev server with the review settings:
//
//   REVIEW_EMAIL=review@e2e.test REVIEW_CODE=424242 NEXT_PUBLIC_REVIEW_SIGNIN=1 node server.mjs 3015
//   CANVAS_BASE=http://localhost:3015 OFF_BASE=http://localhost:3010 node review.mjs
//
// The review account is removed first, so the first sign-in also checks that
// the route creates it.
import { BASE, launch, ready, stackEnv } from "./lib.mjs";

const OFF_BASE = process.env.OFF_BASE ?? "http://localhost:3010";
const EMAIL = process.env.REVIEW_EMAIL ?? "review@e2e.test";
const CODE = process.env.REVIEW_CODE ?? "424242";
const env = stackEnv();
const results = [];
const check = (name, ok, detail = "") => {
  results.push({ name, ok });
  console.log(`${ok ? "PASS" : "FAIL"} ${name}${detail ? " — " + detail : ""}`);
};
const admin = async (path, method = "GET") => {
  const response = await fetch(env.API_URL + path, { headers: { apikey: env.SERVICE_ROLE_KEY, authorization: `Bearer ${env.SERVICE_ROLE_KEY}` }, method });
  return response.json().catch(() => null);
};
const route = (base, body, ip) =>
  fetch(`${base}/api/auth/review-code`, {
    body: JSON.stringify(body),
    headers: { "content-type": "application/json", ...(ip ? { "x-forwarded-for": ip } : {}) },
    method: "POST",
  });

/** The review account's id, or null. */
async function reviewUser() {
  const list = await admin("/auth/v1/admin/users?per_page=1000");
  return (list?.users ?? []).find((user) => user.email === EMAIL)?.id ?? null;
}

// Start from no review account.
const before = await reviewUser();
if (before) await admin(`/auth/v1/admin/users/${before}`, "DELETE");

const browser = await launch();
const errors = [];
try {
  // ── The route ──
  const off = await route(OFF_BASE, { code: CODE, email: EMAIL });
  check("a server without the review settings has no review route (404)", off.status === 404, String(off.status));
  const wrongCode = await route(BASE, { code: "000000", email: EMAIL }, "198.51.100.1");
  const wrongEmail = await route(BASE, { code: CODE, email: "someone@e2e.test" }, "198.51.100.1");
  const bodies = [await wrongCode.text(), await wrongEmail.text()];
  check("a wrong code and a wrong address get the same 401", wrongCode.status === 401 && wrongEmail.status === 401 && bodies[0] === bodies[1], bodies.join(" | "));
  check("…and no account was made", (await reviewUser()) === null);
  const right = await route(BASE, { code: CODE, email: ` ${EMAIL.toUpperCase()} ` }, "198.51.100.2");
  const session = await right.json().catch(() => ({}));
  check("the review address (any case) and code give a session", right.status === 200 && typeof session.access_token === "string" && typeof session.refresh_token === "string", String(right.status));
  const created = await reviewUser();
  check("…for the review account, created the first time and confirmed", created !== null && session.user?.id === created);
  let limited = 0;
  for (let i = 0; i < 11; i += 1) limited = (await route(BASE, { code: "000000", email: EMAIL }, "198.51.100.3")).status;
  check("the eleventh try from one address in 15 minutes is refused (429)", limited === 429, String(limited));

  // ── The sign-in page ──
  const context = await browser.newContext({ viewport: { height: 900, width: 1440 } });
  const page = await context.newPage();
  page.on("pageerror", (err) => errors.push(String(err)));
  await page.goto(BASE + "/app");
  await page.getByRole("heading", { name: "Sign in" }).waitFor({ timeout: 60_000 });
  check("the sign-in page shows nothing about review sign-in", !/review/i.test(await page.locator("body").innerText()));
  await page.getByLabel("Email").fill(EMAIL);
  await page.getByRole("button", { name: "Email me a code" }).click();
  await page.getByRole("heading", { name: "Enter the code" }).waitFor();
  check("asking for a code for the review address goes to the code step as always", true);
  const field = page.getByLabel("Code");
  await field.fill("111111");
  await page.getByRole("button", { name: "Sign in" }).click();
  const shown = page.getByText("That code is wrong or has expired. Check it, or ask for a new one.");
  await shown.waitFor({ timeout: 15_000 }).catch(() => {});
  check("a wrong code for the review address says the code is wrong", await shown.isVisible());
  await field.fill(CODE);
  await page.getByRole("button", { name: "Sign in" }).click();
  const signedIn = await ready(page).then(() => true, () => false);
  const user = signedIn ? await page.evaluate(() => window.__altu.auth?.getState?.().user ?? null) : null;
  check("the review code signs the review account in", signedIn && (user === null || user.id === created), JSON.stringify(user));
  await page.reload();
  const stays = await ready(page).then(() => true, () => false);
  check("…and the session stays after a reload", stays && (await page.getByRole("heading", { name: "Sign in" }).count()) === 0);
  await context.close();
} finally {
  await browser.close();
}

check("no page errors", errors.length === 0, errors.join("; "));
const passed = results.filter((result) => result.ok).length;
console.log(`\n${passed}/${results.length} passed`);
process.exit(passed === results.length ? 0 : 1);
