// SPDX-License-Identifier: AGPL-3.0-or-later

// What only Altu's own hosted service has: the landing page at “/” and the
// terms line on the sign-in page. Needs a server started with ALTU_HOSTED=1:
//
//   ALTU_HOSTED=1 node server.mjs 3012
//   CANVAS_BASE=http://localhost:3012 node hosted.mjs
import { BASE, launch } from "./lib.mjs";

const results = [];
const check = (name, ok, detail = "") => {
  results.push({ name, ok });
  console.log(`${ok ? "PASS" : "FAIL"} ${name}${detail ? " — " + detail : ""}`);
};

const browser = await launch();
const errors = [];
try {
  const context = await browser.newContext({ viewport: { height: 800, width: 1200 } });
  const page = await context.newPage();
  page.on("pageerror", (err) => errors.push(String(err)));

  const response = await page.goto(BASE + "/");
  check("with ALTU_HOSTED=1, “/” is the landing page, not a redirect to the app", response.status() === 200 && new URL(page.url()).pathname === "/" && (await page.getByRole("heading", { name: "Sign in" }).count()) === 0, page.url());
  // (Its link into the app shows only with ALTU_WEB_APP_LIVE=1, the landing page's own switch.)
  check("…and a heading of its own", (await page.locator("h1").count()) === 1, await page.locator("h1").first().innerText().catch(() => ""));

  await page.goto(BASE + "/app");
  await page.getByRole("heading", { name: "Sign in" }).waitFor();
  const line = page.getByTestId("sign-in-terms");
  check(
    "the sign-in page states the terms, the privacy policy and the age rule",
    (await line.innerText()) === "By continuing you accept the Terms of Service and confirm you have read the Privacy Policy. You must be 13 or older, or have a parent's or guardian's permission.",
    await line.innerText().catch(() => "")
  );
  const links = await line.locator("a").evaluateAll((all) => all.map((a) => a.getAttribute("href")));
  check("…linking to /terms and /privacy", links.join() === "/terms,/privacy", links.join());
  for (const href of ["/terms", "/privacy"]) {
    const got = await context.request.get(BASE + href);
    check(`${href} is there`, got.status() === 200, String(got.status()));
  }

  await page.evaluate(() => localStorage.setItem("altu-draw.lang", "sv"));
  await page.reload();
  await page.getByTestId("sign-in-terms").waitFor();
  const sv = await page.getByTestId("sign-in-terms").innerText();
  check(
    "in Swedish the same line, linking to the Swedish pages",
    sv === "Genom att fortsätta godkänner du användarvillkoren och bekräftar att du har läst integritetspolicyn. Du måste vara minst 13 år eller ha tillåtelse av en förälder eller vårdnadshavare." &&
      (await page.getByTestId("sign-in-terms").locator("a").evaluateAll((all) => all.map((a) => a.getAttribute("href")))).join() === "/sv/terms,/sv/privacy",
    sv
  );
  check("the old preview address is gone", (await context.request.get(BASE + "/landing-preview")).status() === 404);
  check("no page errors", errors.length === 0, errors.slice(0, 3).join(" | "));
} finally {
  await browser.close();
}

const failed = results.filter((r) => !r.ok);
console.log(`\n${results.length - failed.length}/${results.length} passed`);
process.exit(failed.length ? 1 : 0);
