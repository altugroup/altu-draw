// SPDX-License-Identifier: AGPL-3.0-or-later

// The sign-in page itself (rebuild-spec §17.1): what it says about the app,
// the layout, dark mode, and the code step's six boxes, paste, spam hint and
// resend wait. The sign-in round trip is in account.mjs, the Apple and
// Google buttons in social.mjs. Needs the local stack (codes go to Mailpit).
//
//   node signin.mjs     # against CANVAS_BASE (default http://localhost:3010)
import { BASE, latestMail, launch, sleep } from "./lib.mjs";

const results = [];
const check = (name, ok, detail = "") => {
  results.push({ name, ok });
  console.log(`${ok ? "PASS" : "FAIL"} ${name}${detail ? " — " + detail : ""}`);
};

/** Every email to an address in Mailpit. */
async function mails(to) {
  const base = process.env.MAILPIT_URL ?? "http://127.0.0.1:44324";
  const list = await (await fetch(`${base}/api/v1/search?query=${encodeURIComponent(`to:${to}`)}`)).json();
  return list.messages ?? [];
}

const browser = await launch();
const errors = [];
try {
  const context = await browser.newContext({ viewport: { height: 900, width: 1440 } });
  await context.grantPermissions(["clipboard-read", "clipboard-write"], { origin: BASE });
  const page = await context.newPage();
  page.on("pageerror", (err) => errors.push(String(err)));
  // A clock the test can move on, for the 60 s before a new code.
  await page.clock.install();
  await page.goto(BASE + "/app");
  await page.getByRole("heading", { name: "Sign in" }).waitFor({ timeout: 60_000 });

  // ── What the page says ──
  const headline = await page.getByRole("heading", { level: 1 }).innerText();
  const benefits = await page.getByTestId("sign-in-benefits").locator("li").allInnerTexts();
  check(
    "the sign-in page says what the app is: a headline and three benefits",
    headline === "Your infinite notebook for lectures and problem sets" &&
      benefits.join("|") === "Write by hand on lecture slides and PDFs|Keeps working offline|The same boards on your iPad and in the browser",
    `${headline} / ${benefits.join("|")}`
  );
  const trust = (await page.getByTestId("sign-in-trust").locator("li").allInnerTexts()).map((text) => text.replace(/\s+/g, " ").trim());
  check(
    "below the form: free to start, and open source with the Source code link",
    trust[0] === "Free to start" && trust.at(-1) === "Altu Draw is open source. Source code" && (await page.getByTestId("sign-in-trust").getByRole("link", { name: "Source code" }).count()) === 1,
    trust.join("|")
  );
  check(
    "a new account is said to be free",
    (await page.getByTestId("sign-text").innerText()) === "New here? Signing in creates your free account.",
    await page.getByTestId("sign-text").innerText()
  );

  // ── Layout ──
  const box = async (selector) => page.locator(selector).boundingBox();
  const wide = { pitch: await box("[aria-labelledby=sign-in-headline]"), form: await box("form") };
  check("wide and landscape: the product on the left, the form on the right", wide.pitch.x + wide.pitch.width <= wide.form.x && wide.form.y < wide.pitch.y + wide.pitch.height, JSON.stringify(wide));
  await page.setViewportSize({ height: 1194, width: 834 });
  const tall = { pitch: await box("[aria-labelledby=sign-in-headline]"), form: await box("form") };
  check("portrait: the product above the form", tall.pitch.y + tall.pitch.height <= tall.form.y, JSON.stringify(tall));
  await page.setViewportSize({ height: 900, width: 1440 });

  // ── Dark ──
  const sideColour = () => page.locator("main").evaluate((element) => getComputedStyle(element).backgroundColor);
  const light = await sideColour();
  await page.emulateMedia({ colorScheme: "dark" });
  const dark = await sideColour();
  check("in dark mode the form stands on the panels' near-black", light === "rgb(255, 255, 255)" && dark === "rgb(14, 16, 32)", `${light} → ${dark}`);
  await page.emulateMedia({ colorScheme: "light" });

  // ── The code step ──
  const email = `code-${Date.now()}@e2e.test`;
  await page.getByLabel("Email").fill(email);
  await page.getByRole("button", { name: "Email me a code" }).click();
  await page.getByRole("heading", { name: "Enter the code" }).waitFor();
  const field = page.getByLabel("Code");
  const boxes = page.getByTestId("sign-code-boxes");
  const cells = () => boxes.locator("span[data-filled]").allInnerTexts();
  const activeIndex = () => boxes.locator("span").evaluateAll((all) => all.findIndex((cell) => cell.hasAttribute("data-active")));

  check("the code is six boxes, the first one ready", (await boxes.locator("span").count()) === 6 && (await activeIndex()) === 0, String(await activeIndex()));
  await field.pressSequentially("12");
  check("each digit fills a box and moves on to the next", (await cells()).join("") === "12" && (await activeIndex()) === 2, `${(await cells()).join("")} @${await activeIndex()}`);
  await field.press("Backspace");
  check("Backspace takes the last digit back", (await cells()).join("") === "1" && (await activeIndex()) === 1);
  await field.pressSequentially("x");
  check("a letter is not taken", (await cells()).join("") === "1");

  // One digit is in the field ("1"): a pasted code replaces it.
  await page.evaluate(() => navigator.clipboard.writeText("Your code: 482 913."));
  await field.focus();
  await page.keyboard.press("ControlOrMeta+V");
  check("a pasted code keeps its six digits, spaces and words dropped, and replaces a half-typed one", (await cells()).join("") === "482913" && (await field.inputValue()) === "482913", (await cells()).join(""));
  check("…and Sign in can be pressed", await page.getByRole("button", { name: "Sign in" }).isEnabled());

  check("the code step says where else to look", (await page.getByTestId("sign-spam-hint").innerText()) === "Can't find it? Check your spam folder.");

  const resend = page.getByTestId("sign-resend");
  const firstWait = await resend.innerText();
  check("a new code can be asked for only after 60 s, counting down", (await resend.isDisabled()) && /^Send a new code in (59|60) s$/.test(firstWait), firstWait);
  await page.clock.fastForward(30_000);
  await sleep(400);
  const half = await resend.innerText();
  check("…the count goes down", /^Send a new code in (29|30) s$/.test(half), half);
  await page.clock.fastForward(31_000);
  await sleep(400);
  check("after the wait the button says Send a new code", (await resend.isEnabled()) && (await resend.innerText()) === "Send a new code", await resend.innerText());
  const before = (await mails(email)).length;
  await resend.click();
  await page.getByTestId("sign-resent").getByText("We sent a new code.").waitFor();
  let after = before;
  for (let i = 0; i < 20 && after === before; i += 1) {
    await sleep(250);
    after = (await mails(email)).length;
  }
  check("Send a new code emails another code", after === before + 1, `${before} → ${after}`);
  check("…clears the boxes and starts the wait again", (await cells()).length === 0 && (await resend.isDisabled()) && /in (59|60) s$/.test(await resend.innerText()), await resend.innerText());

  // The newest code signs in, typed into the boxes.
  const code = /\b(\d{6})\b/.exec((await latestMail(email))?.Subject ?? "")?.[1];
  await field.pressSequentially(code ?? "000000");
  await page.getByRole("button", { name: "Sign in" }).click();
  await page.getByText("No boards yet.").waitFor({ timeout: 30_000 });
  check("the newest code, typed into the boxes, signs in", true);

  // ── Swedish ──
  const sv = await browser.newContext({ viewport: { height: 900, width: 1440 } });
  const svPage = await sv.newPage();
  await svPage.goto(BASE + "/app?lang=sv");
  await svPage.getByRole("heading", { name: "Logga in" }).waitFor({ timeout: 60_000 });
  check(
    "in Swedish the page says the same",
    (await svPage.getByRole("heading", { level: 1 }).innerText()) === "Din oändliga anteckningsbok för föreläsningar och övningsuppgifter" &&
      (await svPage.getByTestId("sign-in-trust").locator("li").first().innerText()) === "Gratis att börja" &&
      (await svPage.getByRole("button", { name: "Mejla mig en kod" }).count()) === 1
  );
  await sv.close();
  check("no page errors", errors.length === 0, errors.slice(0, 3).join(" | "));
} finally {
  await browser.close();
}

const failed = results.filter((r) => !r.ok);
console.log(`\n${results.length - failed.length}/${results.length} passed`);
process.exit(failed.length ? 1 : 0);
