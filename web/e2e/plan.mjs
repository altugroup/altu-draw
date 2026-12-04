// SPDX-License-Identifier: AGPL-3.0-or-later

// Plans and the paywall, Settings (EN and SV), export, change of email, the
// Trash and the server's purge, sign-out leaving nothing behind, and account
// deletion end to end.
//
// Needs the local Supabase stack (`pnpm db:start`) and a dev server that has
// the stack's service-role key and a cron secret, because the account
// deletion and purge routes run on the web server:
//
//   SUPABASE_SERVICE_ROLE_KEY=… CRON_SECRET=local-cron-secret pnpm dev -p 3010
//
// The suite switches `app_config.billing_enabled` on and off for the whole
// local stack, so do not run it at the same time as another suite.
import { createHash, randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";
import { inflateRawSync } from "node:zlib";
import { BASE, latestMail, launch, newUser, ready, sent, signedInContext, sleep, stackEnv, syncNow } from "./lib.mjs";

const CRON_SECRET = process.env.CRON_SECRET ?? "local-cron-secret";
const env = stackEnv();
const results = [];
const check = (name, ok, detail = "") => {
  results.push({ name, ok });
  console.log(`${ok ? "PASS" : "FAIL"} ${name}${detail ? " — " + detail : ""}`);
};
const until = async (probe, timeout = 10_000, step = 150) => {
  const end = Date.now() + timeout;
  for (;;) {
    const value = await probe();
    if (value || Date.now() > end) return value;
    await sleep(step);
  }
};

const browser = await launch();
const errors = [];
const watch = (page, label) => {
  page.on("pageerror", (err) => errors.push(`${label}: ${err}`));
  page.on("console", (m) => {
    // 402 (a plan limit), 404 (a route that is not configured) and 409 are answers the checks ask for.
    if (m.type() === "error" && !/Failed to load resource|the server refused a change/.test(m.text())) errors.push(`${label}: ${m.text()}`);
  });
};

/** REST with the service role (tests only). */
const service = async (path, { body, method = "GET", prefer } = {}) => {
  const response = await fetch(env.API_URL + path, {
    body: body === undefined ? undefined : JSON.stringify(body),
    headers: {
      apikey: env.SERVICE_ROLE_KEY,
      authorization: `Bearer ${env.SERVICE_ROLE_KEY}`,
      "content-type": "application/json",
      ...(prefer ? { prefer } : {}),
    },
    method,
  });
  const text = await response.text();
  let json = null;
  try {
    json = text ? JSON.parse(text) : null;
  } catch {}
  return { json, status: response.status };
};
const setBilling = (on) => service("/rest/v1/app_config?id=eq.true", { body: { billing_enabled: on, free_max_canvases: 3 }, method: "PATCH" });
const subscribe = (user, row) =>
  service("/rest/v1/subscriptions?on_conflict=source,external_id", {
    body: { environment: "test", external_id: `e2e-${user.id}`, product_id: "se.altu.draw.plus.yearly", source: "manual", status: "active", user_id: user.id, will_renew: true, current_period_end: new Date(Date.now() + 30 * 86400e3).toISOString(), ...row },
    method: "POST",
    prefer: "resolution=merge-duplicates",
  });
const addCanvas = async (user, name, extra = {}) => {
  const id = randomUUID();
  const made = await user.rest("/rest/v1/library_nodes", { body: { id, kind: "canvas", name, ...extra }, method: "POST" });
  return { id, status: made.status, json: made.json };
};
/** Put a picture in Storage as the user and record it for a board. */
const PNG = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==", "base64");
const addFile = async (user, boardId, bytes) => {
  const hash = createHash("sha256").update(bytes).digest("hex");
  const session = await user.session();
  const path = `${user.id}/${hash}.png`;
  const uploaded = await fetch(`${env.API_URL}/storage/v1/object/files/${path}`, {
    body: bytes,
    headers: { apikey: env.ANON_KEY, authorization: `Bearer ${session.access_token}`, "content-type": "image/png", "x-upsert": "false" },
    method: "POST",
  });
  if (!uploaded.ok && uploaded.status !== 409 && uploaded.status !== 400) throw new Error(`upload failed: ${uploaded.status}`);
  await user.rest("/rest/v1/board_files?on_conflict=board_id,hash", { body: { board_id: boardId, byte_size: bytes.length, ext: "png", hash }, method: "POST" });
  return { hash, path };
};
const objects = async (user) =>
  ((await service("/storage/v1/object/list/files", { body: { limit: 1000, prefix: user.id }, method: "POST" })).json ?? []).map((entry) => entry.name).sort();
const codeFor = async (address, subject) => {
  const mail = await until(async () => {
    const found = await latestMail(address);
    return found && subject.test(found.Subject ?? "") ? found : null;
  }, 15_000);
  return /\b(\d{6})\b/.exec(mail?.Subject ?? "")?.[1] ?? null;
};
const openSettings = async (page) => {
  await page.getByRole("button", { name: "Account" }).click();
  await page.getByTestId("open-settings").click();
  await page.getByTestId("settings").waitFor();
};
const texts = (page, selector) => page.locator(selector).allInnerTexts();
/** The entries of a zip file. */
const unzip = (bytes) => {
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const end = bytes.length - 22;
  const count = view.getUint16(end + 10, true);
  let at = view.getUint32(end + 16, true);
  const out = new Map();
  for (let n = 0; n < count; n += 1) {
    const method = view.getUint16(at + 10, true);
    const packed = view.getUint32(at + 20, true);
    const nameLength = view.getUint16(at + 28, true);
    const local = view.getUint32(at + 42, true);
    const name = new TextDecoder().decode(bytes.subarray(at + 46, at + 46 + nameLength));
    const dataAt = local + 30 + view.getUint16(local + 26, true) + view.getUint16(local + 28, true);
    const raw = bytes.subarray(dataAt, dataAt + packed);
    out.set(name, method === 8 ? new Uint8Array(inflateRawSync(raw)) : raw.slice());
    at += 46 + nameLength + view.getUint16(at + 30, true) + view.getUint16(at + 32, true);
  }
  return out;
};

const ann = await newUser("plan");
const cleanup = [ann];
let failedHard = null;

try {
  await setBilling(false);

  // ── "/" and the sign-in page on a copy that is not Altu's hosted service ──
  const anon = await browser.newContext({ viewport: { height: 800, width: 1200 } });
  const anonPage = await anon.newPage();
  watch(anonPage, "anon");
  await anonPage.goto(BASE + "/");
  await anonPage.getByRole("heading", { name: "Sign in" }).waitFor();
  check("without ALTU_HOSTED, “/” leads to the app at /app", new URL(anonPage.url()).pathname === "/app", anonPage.url());
  check("…and the sign-in page shows no terms line (there are no terms of this operator's to link)", (await anonPage.getByTestId("sign-in-terms").count()) === 0);
  await anon.close();

  // ── Billing off: nothing is limited and nothing about buying shows ────
  const context = await signedInContext(browser, ann, { acceptDownloads: true });
  const page = await context.newPage();
  watch(page, "A");
  const canvases = [];
  for (const name of ["One", "Two", "Three", "Four"]) canvases.push(await addCanvas(ann, name));
  check("billing off: a fourth canvas is accepted by the server", canvases.every((canvas) => canvas.status === 201), canvases.map((canvas) => canvas.status).join());
  await page.goto(BASE + "/app");
  await ready(page);
  await page.getByRole("link", { name: "Four" }).waitFor();
  await page.getByRole("button", { name: "New board" }).first().click();
  await page.waitForURL(/\/c\//);
  check("billing off: a fifth canvas is made in the app, no paywall", (await page.getByTestId("paywall").count()) === 0);
  const fifth = decodeURIComponent(page.url().split("/c/")[1]);
  await page.waitForSelector("canvas");
  await sleep(500);
  await page.mouse.move(300, 300);
  await page.mouse.down();
  await page.mouse.move(420, 340, { steps: 4 });
  await page.mouse.up();
  await sent(page);
  await page.goto(BASE + "/app");
  await ready(page);
  await openSettings(page);
  const offSections = await texts(page, "[data-testid=settings] h3");
  check("billing off: Settings has Account, Export, Imports, Colours and About, and no Subscription", offSections.join("|") === "Account|Export|Imports|Colours|About", offSections.join("|"));
  check("Settings → Account shows the address and Change email / Delete account", (await page.getByTestId("settings-email").innerText()) === ann.email && (await page.getByRole("button", { name: "Change email" }).count()) === 1 && (await page.getByRole("button", { name: "Delete account" }).count()) === 1);
  check("Settings → Export has “Export everything”", (await page.getByRole("button", { name: "Export everything" }).count()) === 1);

  // ── Export: assembled in the browser, read back through the codec ─────
  const { hash: pictureHash } = await addFile(ann, fifth, PNG);
  const requests = [];
  page.on("request", (request) => requests.push(`${request.method()} ${request.url()}`));
  const [download] = await Promise.all([page.waitForEvent("download"), page.getByTestId("export-run").click()]);
  await page.getByTestId("export-done").waitFor();
  const zip = unzip(new Uint8Array(readFileSync(await download.path())));
  const names = [...zip.keys()];
  check("the export is a zip named altu-draw-export-<date>.zip", /^altu-draw-export-\d{4}-\d{2}-\d{2}\.zip$/.test(download.suggestedFilename()), download.suggestedFilename());
  check(
    "it holds a README, the library, and every canvas as .acb and .json",
    names.includes("README.txt") && names.includes("library.json") && names.includes("stickers.json") && names.filter((name) => /^boards\/.+\.acb$/.test(name)).length === 5 && names.filter((name) => /^boards\/.+\.json$/.test(name)).length === 5,
    names.join(", ")
  );
  const library = JSON.parse(new TextDecoder().decode(zip.get("library.json")));
  const entry = library.nodes.find((node) => node.id === fifth);
  const roundTrip = await page.evaluate(
    ({ acb }) => {
      const bytes = Uint8Array.from(acb);
      const set = window.__altuCodec.decodeSnapshot(bytes);
      const again = window.__altuCodec.encodeSnapshot(set);
      const board = window.__altuCodec.boardOfRecords(set);
      return { same: again.length === bytes.length && again.every((byte, index) => byte === bytes[index]), strokes: board.strokes.length };
    },
    { acb: [...zip.get(entry.acb)] }
  );
  check("an exported .acb decodes with the codec and encodes back byte for byte", roundTrip.same && roundTrip.strokes === 1, JSON.stringify(roundTrip));
  const exportedJson = JSON.parse(new TextDecoder().decode(zip.get(entry.json)));
  check("the JSON form holds the same canvas", exportedJson.format === "altu-draw-board" && exportedJson.id === fifth && exportedJson.board.strokes.length === 1);
  check("the library tree lists every canvas with its files", library.format === "altu-draw-export" && library.nodes.filter((node) => node.kind === "canvas" && node.acb && node.json).length === 5);
  check("no request of the export went to the web server", requests.every((line) => !line.includes(new URL(BASE).host) || /\/_next\/|__nextjs|\.hot-update\./.test(line)), requests.filter((line) => line.includes(new URL(BASE).host)).slice(0, 3).join(" | "));
  await page.getByRole("button", { name: "Close" }).click();

  // ── Billing on: the free plan's limit and the paywall ─────────────────
  await setBilling(true);
  const bob = await newUser("free");
  cleanup.push(bob);
  const bobContext = await signedInContext(browser, bob, { acceptDownloads: true });
  const bobPage = await bobContext.newPage();
  watch(bobPage, "B");
  const three = [];
  for (const name of ["One", "Two", "Three"]) three.push(await addCanvas(bob, name));
  const fourth = await addCanvas(bob, "Four");
  check("billing on: the server refuses a fourth canvas with 402 / PT402 / plan_limit_canvases", fourth.status === 402 && fourth.json?.code === "PT402" && fourth.json?.message === "plan_limit_canvases", `${fourth.status} ${JSON.stringify(fourth.json)}`);
  const folder = await bob.rest("/rest/v1/library_nodes", { body: { id: randomUUID(), kind: "folder", name: "Folder" }, method: "POST" });
  check("…but a folder is never refused", folder.status === 201, String(folder.status));
  await bobPage.goto(BASE + "/app");
  await ready(bobPage);
  await bobPage.getByRole("link", { name: "Three" }).waitFor();
  await until(() => bobPage.evaluate(() => window.__altu.getState().billing?.billing_enabled === true));
  await bobPage.getByRole("button", { name: "New board" }).first().click();
  await bobPage.getByTestId("paywall").waitFor();
  check("at the limit, New board opens the paywall and makes nothing", new URL(bobPage.url()).pathname === "/app" && (await bobPage.evaluate(() => window.__altu.account.library.liveCanvases())) === 3);
  const paywall = await bobPage.getByTestId("paywall").innerText();
  check("the paywall has the yearly plan selected", await bobPage.locator("[data-testid=paywall] input[value=yearly]").isChecked());
  check("…shows the yearly price with its monthly equivalent, and the monthly price", paywall.includes("349 kr per year (about 29 kr/month)") && paywall.includes("49 kr per month"), paywall.replace(/\n/g, " / "));
  check("…the trial, and the price after it, on the order button", paywall.includes("7 days free, then 349 kr per year.") && (await bobPage.getByTestId("paywall-buy").innerText()) === "Start 7-day free trial – then 349 kr/year");
  check("…that it renews, where to cancel, and that VAT is included", paywall.includes("Renews automatically until you cancel. Cancel anytime in Settings → Subscription. Price incl. VAT."));
  check(
    "…and says before the purchase what happens after cancelling: nothing deleted, 3 stay editable, the rest read-only, no new ones over the limit",
    (await bobPage.getByTestId("paywall-after-cancel").innerText()) ===
      "If you cancel, nothing is deleted. You keep editing your 3 most recently edited boards; the rest become read-only (you can still open, export and delete them). While you have more than 3 boards, you can't add new ones.",
    await bobPage.getByTestId("paywall-after-cancel").innerText()
  );
  check(
    "…opened at the limit it starts by saying what the free plan allows, and the server's refusal uses the same word",
    paywall.includes("On the free plan you can edit up to 3 boards. You can always open, export and delete all your boards. With Plus you can make as many boards as you like and edit all of them.") && fourth.json?.details === "The free plan allows 3 boards.",
    `${fourth.json?.details} / ${paywall.replace(/\n/g, " / ")}`
  );
  check("…and nothing on it speaks of a limit on pictures (none is set)", !/picture/i.test(paywall), paywall.replace(/\n/g, " / "));
  check("…and points to the Terms and the Privacy Policy", paywall.includes("Terms of Service") && paywall.includes("Privacy Policy"));
  const priceSizes = await bobPage.evaluate(() => {
    const size = (selector) => Math.max(...[...document.querySelectorAll(`[data-testid=paywall] ${selector}`)].map((el) => parseFloat(getComputedStyle(el).fontSize)));
    return { price: size("label > span:nth-of-type(2)"), rest: size("p, label > span:nth-of-type(1), label > span:nth-of-type(3)") };
  });
  check("the price charged is the most prominent text on the sheet", priceSizes.price > priceSizes.rest, JSON.stringify(priceSizes));
  const consent = bobPage.getByTestId("immediate-start");
  check("selling directly: the start-at-once request is a box that is not ticked, and the order button waits for it", (await consent.count()) === 1 && !(await consent.isChecked()) && (await bobPage.getByTestId("paywall-buy").isDisabled()));
  await bobPage.locator("[data-testid=paywall] input[value=monthly]").check();
  check("the monthly order button states the price", (await bobPage.getByTestId("paywall-buy").innerText()) === "Subscribe – 49 kr/month");
  await bobPage.getByRole("button", { name: "Not now" }).last().click();
  await bobPage.getByTestId("paywall").waitFor({ state: "detached" });
  check("the paywall can be dismissed, and the library is as it was", (await bobPage.getByRole("link", { name: "Three" }).count()) === 1);

  // Settings on the free plan, in English and in Swedish.
  await openSettings(bobPage);
  const onSections = await texts(bobPage, "[data-testid=settings] h3");
  check("billing on: Settings has Account, Export, Imports, Colours, Subscription and About", onSections.join("|") === "Account|Export|Imports|Colours|Subscription|About", onSections.join("|"));
  check("Settings → Subscription on the free plan: the plan, the count, and a way to the paywall", (await bobPage.getByTestId("plan-name").innerText()) === "Free" && (await bobPage.getByTestId("settings").innerText()).includes("3 of 3 boards used on the free plan.") && (await bobPage.getByTestId("upgrade").count()) === 1);
  await bobPage.getByTestId("upgrade").click();
  await bobPage.getByTestId("paywall").waitFor();
  check("the paywall opens from Settings too", true);
  await bobPage.getByRole("button", { name: "Not now" }).last().click();
  await bobPage.getByRole("button", { name: "Close" }).click();
  await bobPage.evaluate(() => localStorage.setItem("altu-draw.lang", "sv"));
  await bobPage.reload();
  await ready(bobPage);
  await openSettings(bobPage);
  const svSections = await texts(bobPage, "[data-testid=settings] h3");
  check("in Swedish: Inställningar with Konto, Exportera, Import, Färger, Prenumeration and Om", (await bobPage.getByRole("heading", { name: "Inställningar" }).count()) === 1 && svSections.join("|") === "Konto|Exportera|Import|Färger|Prenumeration|Om", svSections.join("|"));
  check("…Byt e-postadress, Radera konto, Exportera allt", (await bobPage.getByRole("button", { name: "Byt e-postadress" }).count()) === 1 && (await bobPage.getByRole("button", { name: "Radera konto" }).count()) === 1 && (await bobPage.getByRole("button", { name: "Exportera allt" }).count()) === 1);
  await bobPage.getByTestId("upgrade").click();
  const svPaywall = await bobPage.getByTestId("paywall").innerText();
  check(
    "the Swedish paywall carries the required wording",
    svPaywall.includes("349 kr per år (cirka 29 kr/mån)") && svPaywall.includes("Förnyas automatiskt tills du säger upp. Säg upp när som helst under Inställningar → Prenumeration. Pris inkl. moms.") && svPaywall.includes("Starta 7 dagars gratis provperiod – sedan 349 kr/år") && svPaywall.includes("Jag vill att prenumerationen börjar direkt. Om jag ångrar mig inom 14 dagar betalar jag för de dagar jag har använt.") && svPaywall.includes("Om du säger upp raderas ingenting. Du kan fortsätta redigera dina 3 senast redigerade tavlor; resten blir skrivskyddade (du kan fortfarande öppna, exportera och radera dem). Så länge du har fler än 3 tavlor kan du inte lägga till nya."),
    svPaywall.replace(/\n/g, " / ")
  );
  await bobPage.getByRole("button", { name: "Inte nu" }).last().click();
  await bobPage.getByRole("button", { name: "Radera konto" }).click();
  const svDelete = await bobPage.getByTestId("delete-account").innerText();
  check("the Swedish delete dialog carries the required wording", (await bobPage.getByRole("heading", { name: "Radera ditt konto?" }).count()) === 1 && svDelete.includes("Kontot och alla dina anteckningar, bilder och stickers raderas från vår server. Det går inte att ångra. Exportera först om du vill spara något."), svDelete.replace(/\n/g, " / "));
  await bobPage.evaluate(() => localStorage.setItem("altu-draw.lang", "en"));
  await bobPage.reload();
  await ready(bobPage);

  // ── A subscription unlocks ────────────────────────────────────────────
  await subscribe(bob, {});
  await syncNow(bobPage);
  await until(() => bobPage.evaluate(() => window.__altu.getState().billing?.entitled === true));
  await bobPage.getByRole("button", { name: "New board" }).first().click();
  await bobPage.waitForURL(/\/c\//);
  await bobPage.waitForSelector("canvas");
  await sleep(500);
  await sent(bobPage);
  const subscribedCount = (await bob.rest("/rest/v1/library_nodes?kind=eq.canvas&select=id")).json.length;
  check("with a subscription, a fourth canvas is made and saved, no paywall", subscribedCount === 4 && (await bobPage.getByTestId("paywall").count()) === 0, String(subscribedCount));
  const fourthId = decodeURIComponent(bobPage.url().split("/c/")[1]);
  await bobPage.goto(BASE + "/app");
  await ready(bobPage);
  await openSettings(bobPage);
  check("Settings → Subscription shows the plan and its date", (await bobPage.getByTestId("plan-name").innerText()) === "Altu Draw Plus" && (await bobPage.getByTestId("plan-date").count()) === 1, await bobPage.getByTestId("plan-name").innerText());
  // The same subscription as bought through Apple, and through Stripe.
  await service(`/rest/v1/subscriptions?user_id=eq.${bob.id}`, { method: "DELETE" });
  await subscribe(bob, { external_id: `apple-${bob.id}`, source: "apple" });
  await bobPage.getByRole("button", { name: "Close" }).click();
  await syncNow(bobPage);
  await until(() => bobPage.evaluate(() => window.__altu.getState().billing?.source === "apple"));
  await openSettings(bobPage);
  await bobPage.getByTestId("plan-seller").waitFor();
  const appleText = await bobPage.getByTestId("settings").innerText();
  check(
    "bought through Apple: seller Apple, Apple's helper text, Manage → Apple subscriptions, Withdraw → reportaproblem.apple.com",
    (await bobPage.getByTestId("plan-seller").innerText()) === "Apple" && appleText.includes("You bought this through Apple. Apple handles cancellations and refunds.") && (await bobPage.getByTestId("manage-subscription").innerText()) === "Manage subscription" && (await bobPage.getByTestId("manage-subscription").getAttribute("href")) === "https://apps.apple.com/account/subscriptions" && (await bobPage.getByTestId("withdraw").innerText()) === "Withdraw from contract" && (await bobPage.getByTestId("withdraw").getAttribute("href")) === "https://reportaproblem.apple.com",
    appleText.replace(/\n/g, " / ")
  );
  await bobPage.getByTestId("delete-account-open").click();
  check(
    "Delete account warns that Apple keeps billing",
    (await bobPage.getByTestId("delete-apple-warning").innerText()) === "You have an App Store subscription: deleting your account does not stop Apple's billing — cancel it in your Apple subscriptions first.",
    await bobPage.getByTestId("delete-account").innerText()
  );
  await bobPage.getByRole("button", { name: "Cancel" }).click();
  await service(`/rest/v1/subscriptions?user_id=eq.${bob.id}`, { method: "DELETE" });
  await subscribe(bob, { external_id: `sub_${bob.id}`, product_id: "se.altu.draw.plus.monthly", source: "stripe" });
  await bobPage.getByRole("button", { name: "Close" }).click();
  await syncNow(bobPage);
  await until(() => bobPage.evaluate(() => window.__altu.getState().billing?.source === "stripe"));
  await openSettings(bobPage);
  await bobPage.getByTestId("plan-seller").waitFor();
  check(
    "bought on the web from the operator: plan, seller, Manage subscription and “Withdraw from contract here”",
    (await bobPage.getByTestId("plan-name").innerText()) === "Altu Draw Plus, monthly" && (await bobPage.getByTestId("plan-seller").innerText()) === "Altu Group AB" && (await bobPage.getByTestId("manage-subscription").innerText()) === "Manage subscription" && (await bobPage.getByTestId("withdraw").innerText()) === "Withdraw from contract here",
    await bobPage.getByTestId("settings").innerText()
  );
  await bobPage.getByRole("button", { name: "Close" }).click();

  // ── Lapsed with four boards: the three edited (or made) last stay editable ──
  await service(`/rest/v1/subscriptions?user_id=eq.${bob.id}`, { body: { current_period_end: new Date(Date.now() - 5 * 86400e3).toISOString(), status: "expired", will_renew: false }, method: "PATCH" });
  await syncNow(bobPage);
  await until(() => bobPage.evaluate(() => window.__altu.getState().billing?.entitled === false));
  await bobPage.goto(`${BASE}/c/${fourthId}`);
  await bobPage.waitForSelector("canvas");
  await ready(bobPage);
  await sleep(700);
  await bobPage.mouse.move(300, 300);
  await bobPage.mouse.down();
  await bobPage.mouse.move(440, 330, { steps: 4 });
  await bobPage.mouse.up();
  await sent(bobPage);
  const lapsedPatches = (await bob.rest(`/rest/v1/board_patches?board_id=eq.${fourthId}&select=seq`)).json.length;
  check("lapsed: a board among the three most recent still opens, is drawn on and saved", lapsedPatches >= 1 && (await bobPage.getByTestId("paywall").count()) === 0, String(lapsedPatches));
  await bobPage.goto(BASE + "/app");
  await ready(bobPage);
  await openSettings(bobPage);
  check(
    "lapsed: Settings says the subscription ended, that every board is still there, and that the 3 edited last stay editable",
    (await bobPage.getByTestId("status-ended").innerText()) === "Your subscription has ended. All your boards are still here to open, export and delete. You can keep editing the 3 you edited most recently.",
    await bobPage.getByTestId("status-ended").innerText()
  );
  const bobBadges = await bobPage.locator("li[data-read-only]").count();
  check("lapsed with four boards: exactly one is marked read-only in the library", bobBadges === 1, String(bobBadges));
  const [lapsedDownload] = await Promise.all([bobPage.waitForEvent("download"), bobPage.getByTestId("export-run").click()]);
  await bobPage.getByTestId("export-done").waitFor();
  const lapsedZip = unzip(new Uint8Array(readFileSync(await lapsedDownload.path())));
  check("lapsed: export still gives every canvas", [...lapsedZip.keys()].filter((name) => /^boards\/.+\.acb$/.test(name)).length === 4);
  await bobPage.getByRole("button", { name: "Close" }).click();
  await bobPage.getByRole("button", { name: "New board" }).first().click();
  await bobPage.getByTestId("paywall").waitFor();
  check("lapsed: only making another canvas is refused", (await bobPage.evaluate(() => window.__altu.account.library.liveCanvases())) === 4);
  await bobPage.getByRole("button", { name: "Not now" }).last().click();

  const cardMenu = async (target, name) => {
    await target.locator("li", { has: target.getByRole("link", { name, exact: true }) }).getByRole("button", { name: "More actions" }).click();
  };

  // ── Read-only boards: five boards, Plus ends ──────────────────────────
  {
    const dave = await newUser("lock");
    cleanup.push(dave);
    await subscribe(dave, {});
    const five = [];
    for (const name of ["A", "B", "C", "D", "E"]) five.push({ name, ...(await addCanvas(dave, name)) });
    const idOf = (name) => five.find((entry) => entry.name === name).id;
    // E was edited last, A first (the server's own record of the last edit).
    const editedAt = (name, minutesAgo) =>
      service(`/rest/v1/boards?id=eq.${idOf(name)}`, { body: { edited_at: new Date(Date.now() - minutesAgo * 60e3).toISOString() }, method: "PATCH" });
    for (const [index, name] of ["E", "D", "C", "B", "A"].entries()) await editedAt(name, 60 + index * 10);
    const serverReadOnly = async () =>
      (await dave.rest("/rest/v1/boards?select=id,read_only&read_only=is.true")).json.map((row) => five.find((entry) => entry.id === row.id)?.name).sort().join("");
    const lapse = () => service(`/rest/v1/subscriptions?user_id=eq.${dave.id}`, { body: { current_period_end: new Date(Date.now() - 3600e3).toISOString(), status: "expired", will_renew: false }, method: "PATCH" });
    const daveContext = await signedInContext(browser, dave, { acceptDownloads: true });
    const davePage = await daveContext.newPage();
    watch(davePage, "D");
    const patchCalls = [];
    davePage.on("request", (request) => {
      if (/\/rpc\/(append_patch|compact_board)/.test(request.url())) patchCalls.push(request.url());
    });
    const knows = (count) => until(() => davePage.evaluate((n) => (window.__altu.getState().billing?.read_only_canvases ?? []).length === n && window.__altu.getState().billing?.billing_enabled === true, count));
    const badges = async () => (await davePage.locator("li[data-read-only]").evaluateAll((items) => items.map((li) => li.querySelector("a")?.getAttribute("aria-label")))).sort().join("");
    const openBoard = async (name) => {
      await davePage.goto(`${BASE}/c/${idOf(name)}`);
      await davePage.waitForSelector("canvas");
      await ready(davePage);
      await sleep(700);
    };
    const drawOn = async (target, y = 320) => {
      await target.mouse.move(300, y);
      await target.mouse.down();
      await target.mouse.move(460, y + 30, { steps: 5 });
      await target.mouse.up();
    };
    const strokes = (target) => target.evaluate(() => window.__altu.account.boards.liveBoard().strokes.length);
    const serverPatches = async (user, id) => (await user.rest(`/rest/v1/board_patches?board_id=eq.${id}&select=seq`)).json.length;
    const toLibrary = async () => {
      await davePage.goto(BASE + "/app");
      await ready(davePage);
      await davePage.getByRole("link", { name: "A", exact: true }).waitFor();
    };

    await toLibrary();
    await until(() => davePage.evaluate(() => window.__altu.getState().billing?.entitled === true));
    check("subscribed with five boards: none is read-only", (await serverReadOnly()) === "" && (await badges()) === "");
    await lapse();
    check("Plus ends: the server makes exactly the two least recently edited read-only, with no client asking", (await serverReadOnly()) === "AB", await serverReadOnly());
    await syncNow(davePage);
    await knows(2);
    check("the library marks exactly those two as read-only", (await badges()) === "AB", await badges());
    await cardMenu(davePage, "A");
    check("Rename is disabled for a read-only board", await davePage.getByRole("menu").getByRole("button", { name: "Rename" }).isDisabled());
    await davePage.keyboard.press("Escape");
    await cardMenu(davePage, "E");
    check("…and enabled for an editable one", await davePage.getByRole("menu").getByRole("button", { name: "Rename" }).isEnabled());
    await davePage.keyboard.press("Escape");
    const renameA = await dave.rest(`/rest/v1/library_nodes?id=eq.${idOf("A")}`, { body: { name: "Hacked" }, method: "PATCH" });
    check("the server refuses a rename of a read-only board: 403 / PT403 / board_read_only", renameA.status === 403 && renameA.json?.code === "PT403" && renameA.json?.message === "board_read_only", `${renameA.status} ${JSON.stringify(renameA.json)}`);
    const moveA = await dave.rest(`/rest/v1/library_nodes?id=eq.${idOf("A")}`, { body: { sort_order: 42 }, method: "PATCH" });
    check("…but lets it be moved or reordered", moveA.status === 204, String(moveA.status));
    const directPatch = await dave.rest("/rest/v1/rpc/append_patch_b64", { body: { p_board_id: idOf("A"), p_body: "AQ==", p_patch_id: randomUUID() }, method: "POST" });
    check("the server refuses a patch to a read-only board: 403 / PT403 / board_read_only", directPatch.status === 403 && directPatch.json?.code === "PT403" && directPatch.json?.message === "board_read_only", `${directPatch.status} ${JSON.stringify(directPatch.json)}`);

    // On the read-only board itself.
    await openBoard("A");
    const banner = davePage.getByTestId("read-only-banner");
    check(
      "a read-only board shows the notice, in the lawyer's words",
      (await banner.locator("p").first().innerText()) === "This board is read-only on the free plan. Subscribe to Plus to edit it again, or delete boards to get within the free limit.",
      await banner.innerText()
    );
    check("…with Subscribe and Export, and the tools give way to “Read-only”", (await davePage.getByTestId("read-only-subscribe").count()) === 1 && (await davePage.getByTestId("read-only-export").count()) === 1 && (await davePage.getByTestId("read-only-chip").innerText()) === "Read-only" && (await davePage.getByRole("button", { name: "Pen" }).count()) === 0);
    patchCalls.length = 0;
    await drawOn(davePage);
    await davePage.keyboard.press("t");
    await davePage.keyboard.type("hello");
    await davePage.evaluate((png) => {
      const data = new DataTransfer();
      data.items.add(new File([Uint8Array.from(png)], "pasted.png", { type: "image/png" }));
      document.dispatchEvent(new ClipboardEvent("paste", { bubbles: true, cancelable: true, clipboardData: data }));
    }, [...PNG]);
    await davePage.keyboard.press("ControlOrMeta+z");
    await sleep(2200);
    const untouched = await davePage.evaluate(() => {
      const board = window.__altu.account.boards.liveBoard();
      const account = window.__altu.account;
      return { failed: account.outbox.state.failed, images: board.images.length, pending: account.outbox.state.pending, strokes: board.strokes.length, texts: board.texts.length, unsaved: account.boards.unsaved };
    });
    check("drawing, typing, pasting and undo change nothing on a read-only board", untouched.strokes === 0 && untouched.texts === 0 && untouched.images === 0, JSON.stringify(untouched));
    check("…and nothing is queued or sent", patchCalls.length === 0 && untouched.pending === 0 && untouched.failed === 0 && !untouched.unsaved && (await serverPatches(dave, idOf("A"))) === 0, `${patchCalls.length} ${JSON.stringify(untouched)}`);
    const before = await davePage.evaluate(() => window.__altu.account.boards.liveBoard());
    await davePage.mouse.wheel(0, 120);
    check("it can still be looked around (the board itself is untouched)", JSON.stringify(before) === JSON.stringify(await davePage.evaluate(() => window.__altu.account.boards.liveBoard())));
    await davePage.getByTestId("read-only-subscribe").click();
    await davePage.getByTestId("paywall").waitFor();
    check("Subscribe on the notice opens the paywall", (await davePage.getByTestId("paywall-after-cancel").count()) === 1);
    await davePage.getByRole("button", { name: "Not now" }).last().click();
    await davePage.getByTestId("read-only-export").click();
    await davePage.getByTestId("settings").waitFor();
    const [lockedDownload] = await Promise.all([davePage.waitForEvent("download"), davePage.getByTestId("export-run").click()]);
    await davePage.getByTestId("export-done").waitFor();
    const lockedZip = unzip(new Uint8Array(readFileSync(await lockedDownload.path())));
    check("Export on the notice exports everything, read-only boards included", [...lockedZip.keys()].filter((name) => /^boards\/.+\.acb$/.test(name)).length === 5, [...lockedZip.keys()].join(", "));
    await davePage.getByRole("button", { name: "Close" }).click();

    // An editable one.
    await openBoard("E");
    check("an editable board shows no notice and has its tools", (await davePage.getByTestId("read-only-banner").count()) === 0 && (await davePage.getByRole("button", { name: "Pen" }).count()) === 1);
    await drawOn(davePage);
    await sent(davePage);
    check("…and is drawn on and saved as before", (await strokes(davePage)) === 1 && (await serverPatches(dave, idOf("E"))) === 1);
    await syncNow(davePage);
    check("editing does not change which boards are read-only (the set is frozen)", (await serverReadOnly()) === "AB");

    // Subscribing again, and the next lapse.
    await subscribe(dave, {});
    check("subscribing again: the server makes every board editable at once", (await serverReadOnly()) === "");
    await syncNow(davePage);
    await knows(0);
    await openBoard("A");
    check("…and the notice is gone", (await davePage.getByTestId("read-only-banner").count()) === 0);
    await drawOn(davePage);
    await sent(davePage);
    check("…and board A is drawn on and saved", (await serverPatches(dave, idOf("A"))) === 1);
    await lapse();
    check("the next lapse chooses afresh: A and E were edited last, then D", (await serverReadOnly()) === "BC", await serverReadOnly());
    await syncNow(davePage);
    await knows(2);
    await until(() => davePage.getByTestId("read-only-banner").count().then((count) => count === 0));
    check("the open board A is editable now: no notice", (await davePage.getByTestId("read-only-banner").count()) === 0);

    // Deleting.
    await toLibrary();
    check("the library marks B and C", (await badges()) === "BC", await badges());
    await cardMenu(davePage, "E");
    await davePage.getByRole("menu").getByRole("button", { name: "Delete" }).click();
    await davePage.getByRole("dialog").getByRole("button", { name: "Delete" }).click();
    await sent(davePage);
    await syncNow(davePage);
    check("deleting an editable board does not make a read-only one editable: still two", (await serverReadOnly()) === "BC" && (await badges()) === "BC", `${await serverReadOnly()} ${await badges()}`);
    await davePage.getByTestId("open-trash").click();
    await davePage.getByTestId("trash").waitFor();
    await davePage.locator("[data-testid=trash] li", { hasText: "E" }).getByRole("button", { name: "Restore" }).click();
    await davePage.getByTestId("paywall").waitFor();
    check("while over the limit nothing can be restored: the paywall opens", (await dave.rest(`/rest/v1/library_nodes?id=eq.${idOf("E")}&select=deleted`)).json[0].deleted === true);
    await davePage.getByRole("button", { name: "Not now" }).last().click();
    await davePage.getByRole("link", { name: "Boards" }).click();
    await cardMenu(davePage, "B");
    await davePage.getByRole("menu").getByRole("button", { name: "Delete" }).click();
    await davePage.getByRole("dialog").getByRole("button", { name: "Delete" }).click();
    await sent(davePage);
    check("a read-only board can be deleted; with three left the server makes all editable", (await serverReadOnly()) === "", await serverReadOnly());
    await syncNow(davePage);
    await knows(0);
    check("…and the library marks none", (await badges()) === "");
    await openBoard("C");
    await drawOn(davePage);
    await sent(davePage);
    check("board C, read-only a moment ago, is drawn on and saved", (await davePage.getByTestId("read-only-banner").count()) === 0 && (await serverPatches(dave, idOf("C"))) === 1);
    await daveContext.close();

    // ── An edit made offline, then Plus ends before it is sent ───────────
    const erin = await newUser("offline");
    cleanup.push(erin);
    await subscribe(erin, {});
    const four = [];
    for (const name of ["W", "X", "Y", "Z"]) four.push({ name, ...(await addCanvas(erin, name)) });
    for (const [index, entry] of [...four].reverse().entries()) {
      await service(`/rest/v1/boards?id=eq.${entry.id}`, { body: { edited_at: new Date(Date.now() - (60 + index * 10) * 60e3).toISOString() }, method: "PATCH" });
    }
    const w = four[0].id;
    const erinContext = await signedInContext(browser, erin, { acceptDownloads: true });
    const erinPage = await erinContext.newPage();
    watch(erinPage, "E");
    await erinPage.goto(`${BASE}/c/${w}`);
    await erinPage.waitForSelector("canvas");
    await ready(erinPage);
    await until(() => erinPage.evaluate(() => window.__altu.getState().billing?.entitled === true));
    await sleep(700);
    await erinContext.setOffline(true);
    await drawOn(erinPage);
    await sleep(2500);
    check("offline: the stroke is on the device and waits to be sent", (await strokes(erinPage)) === 1 && (await erinPage.evaluate(() => window.__altu.account.outbox.state.pending)) >= 1);
    await service(`/rest/v1/subscriptions?user_id=eq.${erin.id}`, { body: { current_period_end: new Date(Date.now() - 3600e3).toISOString(), status: "expired", will_renew: false }, method: "PATCH" });
    await erinContext.setOffline(false);
    await syncNow(erinPage);
    await until(() => erinPage.evaluate(() => window.__altu.account.outbox.state.failed === 1 && window.__altu.account.outbox.state.pending === 0));
    await erinPage.getByTestId("read-only-unsynced").waitFor();
    const held = await erinPage.evaluate(() => ({ ...window.__altu.account.outbox.state, codes: window.__altu.account.outbox.failedEntries().map((entry) => entry.code) }));
    check("back online after Plus ended: the server refuses the edit (PT403), and it is set aside without holding the queue up", held.failed === 1 && held.pending === 0 && held.codes.join() === "PT403" && (await serverPatches(erin, w)) === 0, JSON.stringify(held));
    check("…the stroke is still on the board on this device", (await strokes(erinPage)) === 1);
    check(
      "…and the board says why: read-only, and that the change is on this device only",
      (await erinPage.getByTestId("read-only-banner").locator("p").first().innerText()).startsWith("This board is read-only on the free plan.") &&
        (await erinPage.getByTestId("read-only-unsynced").innerText()) === "This board is read-only on the free plan, so changes you make here are saved on this device only. Export the board to keep them, or subscribe to Plus to sync them. They are lost if you sign out.",
      await erinPage.getByTestId("read-only-banner").innerText()
    );
    await drawOn(erinPage, 420);
    check("…and no more can be drawn on it", (await strokes(erinPage)) === 1);
    await erinPage.reload();
    await erinPage.waitForSelector("canvas");
    await ready(erinPage);
    await erinPage.getByTestId("read-only-unsynced").waitFor();
    check("after a reload the change and the notice are still there", (await until(() => strokes(erinPage).then((count) => count === 1))) === true);
    await erinPage.getByTestId("read-only-export").click();
    const [heldDownload] = await Promise.all([erinPage.waitForEvent("download"), erinPage.getByTestId("export-run").click()]);
    await erinPage.getByTestId("export-done").waitFor();
    const heldZip = unzip(new Uint8Array(readFileSync(await heldDownload.path())));
    const heldStrokes = await erinPage.evaluate(({ acb }) => window.__altuCodec.boardOfRecords(window.__altuCodec.decodeSnapshot(Uint8Array.from(acb))).strokes.length, { acb: [...heldZip.get("boards/W.acb")] });
    check("this device's export holds the change the server refused", heldStrokes === 1, String(heldStrokes));
    await erinPage.getByRole("button", { name: "Close" }).click();

    // Signing out with changes the account does not have: a warning first.
    await erinPage.getByRole("button", { name: "Account" }).click();
    await erinPage.getByRole("button", { name: "Sign out…" }).click();
    await erinPage.getByTestId("sign-out-unsaved").waitFor();
    const warning = {
      buttons: [await erinPage.getByTestId("sign-out-export").innerText(), await erinPage.getByTestId("sign-out-anyway").innerText()],
      text: await erinPage.getByTestId("sign-out-unsaved").innerText(),
    };
    check(
      "signing out with changes that are on this device only warns first, with Export and Sign out anyway",
      warning.text === "You have changes on this device that haven't been saved to your account. If you sign out, they're lost. Export first?" && warning.buttons.join("|") === "Export|Sign out anyway",
      JSON.stringify(warning)
    );
    await erinPage.getByTestId("sign-out-export").click();
    await erinPage.getByTestId("export-run").waitFor();
    check("…Export opens Settings → Export, and nobody was signed out", (await erinPage.evaluate(() => window.__altu.getState().user !== null && window.__altu.account.outbox.state.failed)) === 1);
    await erinPage.getByRole("button", { name: "Close" }).click();
    await erinPage.goto(`${BASE}/c/${w}?lang=sv`);
    await erinPage.waitForSelector("canvas");
    await ready(erinPage);
    await erinPage.getByTestId("read-only-unsynced").waitFor();
    const unsyncedSv = await erinPage.getByTestId("read-only-unsynced").innerText();
    await erinPage.getByRole("button", { name: "Konto" }).click();
    await erinPage.getByRole("button", { name: "Logga ut…" }).click();
    await erinPage.getByTestId("sign-out-unsaved").waitFor();
    const warningSv = [await erinPage.getByTestId("sign-out-unsaved").innerText(), await erinPage.getByTestId("sign-out-export").innerText(), await erinPage.getByTestId("sign-out-anyway").innerText()];
    check(
      "…in Swedish too, and the board's notice",
      warningSv.join("|") === "Du har ändringar på den här enheten som inte sparats i ditt konto. Om du loggar ut försvinner de. Exportera först?|Exportera|Logga ut ändå" &&
        unsyncedSv === "Tavlan är skrivskyddad i gratisplanen, så ändringar du gör här sparas bara på den här enheten. Exportera tavlan för att behålla dem, eller prenumerera på Plus för att synka dem. De försvinner om du loggar ut.",
      JSON.stringify([warningSv, unsyncedSv])
    );
    await erinPage.goto(`${BASE}/c/${w}?lang=en`);
    await erinPage.waitForSelector("canvas");
    await ready(erinPage);

    await subscribe(erin, {});
    await syncNow(erinPage);
    await until(() => serverPatches(erin, w).then((count) => count === 1));
    check("subscribing again sends it", (await serverPatches(erin, w)) === 1 && (await erinPage.evaluate(() => window.__altu.account.outbox.state.failed)) === 0);
    await until(() => erinPage.getByTestId("read-only-banner").count().then((count) => count === 0));
    check("…and the notice goes away", (await erinPage.getByTestId("read-only-banner").count()) === 0);
    await erinPage.getByRole("button", { name: "Account" }).click();
    await erinPage.getByRole("button", { name: "Sign out…" }).click();
    await erinPage.getByRole("button", { name: "Sign out", exact: true }).waitFor();
    check("with everything saved, signing out asks as before, without the warning", (await erinPage.getByTestId("sign-out-unsaved").count()) === 0);
    await erinContext.close();

    // ── Old boards from before accounts, beyond the free plan's limit ─────
    const fay = await newUser("legacy");
    cleanup.push(fay);
    // The account has had its one import window (another device used it), and holds two boards.
    await fay.rest("/rest/v1/rpc/legacy_import_begin", { body: {}, method: "POST" });
    await fay.rest("/rest/v1/rpc/legacy_import_end", { body: {}, method: "POST" });
    await addCanvas(fay, "Mine 1");
    await addCanvas(fay, "Mine 2");
    const fayCanvases = async () => (await fay.rest("/rest/v1/library_nodes?kind=eq.canvas&deleted=is.false&select=name&order=name")).json.map((row) => row.name);
    const fayContext = await browser.newContext({ viewport: { height: 800, width: 1200 } });
    const fayPage = await fayContext.newPage();
    watch(fayPage, "F");
    await fayPage.goto(BASE + "/app");
    await fayPage.getByRole("heading", { name: "Sign in" }).waitFor();
    await fayPage.evaluate(async () => {
      const db = await new Promise((res, rej) => {
        const open = indexedDB.open("altu-canvas", 1);
        open.onupgradeneeded = () => {
          for (const name of ["kv", "boardMeta", "boardSnapshot"]) open.result.createObjectStore(name);
        };
        open.onsuccess = () => res(open.result);
        open.onerror = () => rej(open.error);
      });
      const tx = db.transaction(["kv"], "readwrite");
      tx.objectStore("kv").put({ clock: 3, records: [1, 2, 3].map((n) => ({ c: n, d: { createdAt: n * 1000, name: `Old ${n}`, parentId: null }, id: `old-canvas-${n}`, k: "canvas", p: "dev" })) }, "library");
      await new Promise((res) => (tx.oncomplete = res));
      db.close();
    });
    const faySignIn = async () => {
      await fayPage.evaluate((value) => localStorage.setItem("altu-draw-auth", value), JSON.stringify(await fay.session()));
      await fayPage.reload();
      await ready(fayPage);
      await until(() => fayPage.evaluate(() => localStorage.getItem("altu-draw.legacy-imported") !== null), 15_000);
    };
    await faySignIn();
    await fayPage.getByTestId("legacy-not-imported").waitFor();
    const notice = await fayPage.getByTestId("legacy-not-imported").locator("p").innerText();
    check(
      "old boards beyond the free limit: the library says how many were not imported, and why",
      notice === "2 boards weren't imported because the free plan allows 3. They are still in this browser; subscribe to Plus to import them." && (await fayCanvases()).join() === "Mine 1,Mine 2,Old 1",
      JSON.stringify([notice, await fayCanvases()])
    );
    await fayPage.goto(BASE + "/app?lang=sv");
    await ready(fayPage);
    await fayPage.getByTestId("legacy-not-imported").waitFor();
    const noticeSv = await fayPage.getByTestId("legacy-not-imported").locator("p").innerText();
    check("…in Swedish too", noticeSv === "2 tavlor importerades inte eftersom gratisplanen tillåter 3. De finns kvar i den här webbläsaren; prenumerera på Plus för att importera dem.", noticeSv);
    await fayPage.goto(BASE + "/app?lang=en");
    await ready(fayPage);
    await fayPage.getByRole("button", { name: "Account" }).click();
    await fayPage.getByRole("button", { name: "Sign out…" }).click();
    await fayPage.getByTestId("sign-out-unsaved").waitFor();
    await Promise.all([fayPage.waitForEvent("load"), fayPage.getByTestId("sign-out-anyway").click()]);
    await fayPage.getByRole("heading", { name: "Sign in" }).waitFor();
    await sleep(300);
    const afterFay = await fayPage.evaluate(async () => ({
      databases: (await indexedDB.databases()).map((db) => db.name),
      flag: localStorage.getItem("altu-draw.legacy-imported"),
      pending: localStorage.getItem("altu-draw.legacy-pending"),
    }));
    check(
      "signing out with old boards held back keeps the old data in the browser and forgets that it was imported",
      afterFay.flag === null && afterFay.pending === null && afterFay.databases.includes("altu-canvas") && !afterFay.databases.some((name) => name.startsWith("altu-draw:")),
      JSON.stringify(afterFay)
    );
    await subscribe(fay, {});
    await faySignIn();
    await sent(fayPage);
    await until(() => fayCanvases().then((names) => names.length === 5));
    check(
      "after subscribing, signing in again imports the rest; no notice, nothing doubled",
      (await fayCanvases()).join() === "Mine 1,Mine 2,Old 1,Old 2,Old 3" && (await fayPage.getByTestId("legacy-not-imported").count()) === 0 && (await fayPage.evaluate(() => window.__altu.account.outbox.state.failed)) === 0,
      JSON.stringify(await fayCanvases())
    );
    await fayContext.close();
  }

  // ── The Trash ─────────────────────────────────────────────────────────
  await cardMenu(bobPage, "One");
  await bobPage.getByRole("menu").getByRole("button", { name: "Delete" }).click();
  const deleteText = await bobPage.getByTestId("delete-text").innerText();
  check("the delete dialog says where it goes and for how long, not “can't be undone”", deleteText === "The board moves to Recently deleted on all your devices and is deleted for good after 30 days." && !/can.t be undone/.test(await bobPage.getByRole("dialog").last().innerText()), deleteText);
  await bobPage.getByRole("dialog").getByRole("button", { name: "Delete" }).click();
  await cardMenu(bobPage, "Two");
  await bobPage.getByRole("menu").getByRole("button", { name: "Delete" }).click();
  await bobPage.getByRole("dialog").getByRole("button", { name: "Delete" }).click();
  await sent(bobPage);
  await bobPage.getByTestId("open-trash").click();
  await bobPage.getByTestId("trash").waitFor();
  const trashText = await bobPage.getByTestId("trash").innerText();
  check("Recently deleted lists what was deleted, with the days left", trashText.includes("One") && trashText.includes("Two") && trashText.includes("Deleted for good in 30 days"), trashText.replace(/\n/g, " / "));
  await bobPage.locator("[data-testid=trash] li", { hasText: "One" }).getByRole("button", { name: "Restore" }).click();
  await sent(bobPage);
  const restored = (await bob.rest(`/rest/v1/library_nodes?id=eq.${three[0].id}&select=deleted,deleted_at`)).json[0];
  check("Restore puts a canvas back (also on a lapsed plan, while there is room)", restored.deleted === false && restored.deleted_at === null && !(await bobPage.getByTestId("trash").innerText()).includes("One"), JSON.stringify(restored));
  await bobPage.locator("[data-testid=trash] li", { hasText: "Two" }).getByRole("button", { name: "Delete now" }).click();
  await bobPage.getByTestId("purge-confirm").click();
  await sent(bobPage);
  check("Delete now removes it from the server for good", (await bob.rest(`/rest/v1/library_nodes?id=eq.${three[1].id}&select=id`)).json.length === 0 && (await bob.rest(`/rest/v1/boards?id=eq.${three[1].id}&select=id`)).json.length === 0);
  await bobPage.getByRole("link", { name: "Boards" }).click();
  await cardMenu(bobPage, "Three");
  await bobPage.getByRole("menu").getByRole("button", { name: "Delete" }).click();
  await bobPage.getByRole("dialog").getByRole("button", { name: "Delete" }).click();
  await sent(bobPage);
  await bobPage.getByTestId("open-trash").click();
  await bobPage.getByTestId("empty-trash").click();
  await bobPage.getByTestId("purge-confirm").click();
  await sent(bobPage);
  check("Empty Trash removes the rest", (await bob.rest(`/rest/v1/library_nodes?id=eq.${three[2].id}&select=id`)).json.length === 0 && (await bobPage.getByTestId("trash").innerText()).includes("Nothing here."));

  // ── The server's purge of a Trash nobody comes back to ────────────────
  const carol = await newUser("purge");
  cleanup.push(carol);
  const old = await addCanvas(carol, "Old");
  const kept = await addCanvas(carol, "Kept");
  const fresh = await addCanvas(carol, "Fresh");
  const lonely = await addFile(carol, old.id, PNG);
  const shared = await addFile(carol, old.id, Buffer.concat([PNG, Buffer.from([1])]));
  await addFile(carol, kept.id, Buffer.concat([PNG, Buffer.from([1])]));
  await carol.rest(`/rest/v1/library_nodes?id=in.(${old.id},${fresh.id})`, { body: { deleted: true }, method: "PATCH" });
  const longAgo = new Date(Date.now() - 31 * 86400e3).toISOString();
  await service(`/rest/v1/library_nodes?id=eq.${old.id}`, { body: { deleted_at: longAgo }, method: "PATCH" });
  await service(`/rest/v1/board_files?owner_id=eq.${carol.id}`, { body: { created_at: longAgo }, method: "PATCH" });
  const noSecret = await fetch(`${BASE}/api/maintenance/purge`, { method: "POST" });
  const wrongSecret = await fetch(`${BASE}/api/maintenance/purge`, { headers: { authorization: "Bearer nope" }, method: "POST" });
  check("the purge route refuses a call without the cron secret", noSecret.status === 401 && wrongSecret.status === 401, `${noSecret.status} ${wrongSecret.status}`);
  const purged = await fetch(`${BASE}/api/maintenance/purge`, { headers: { authorization: `Bearer ${CRON_SECRET}` }, method: "POST" });
  const purgeBody = await purged.json().catch(() => null);
  const afterNodes = (await carol.rest("/rest/v1/library_nodes?select=id")).json.map((row) => row.id);
  check("after the purge a canvas 31 days in the Trash is gone", purged.status === 200 && !afterNodes.includes(old.id), `${purged.status} ${JSON.stringify(purgeBody)}`);
  check("…a canvas deleted today and a live one are untouched", afterNodes.includes(fresh.id) && afterNodes.includes(kept.id));
  const left = await objects(carol);
  check("…its picture that nothing else used is gone from Storage, the shared one stays", !left.includes(`${lonely.hash}.png`) && left.includes(`${shared.hash}.png`), left.join(", "));
  const cronGet = await fetch(`${BASE}/api/maintenance/purge`, { headers: { authorization: `Bearer ${CRON_SECRET}` } });
  check("the purge route also answers GET, which is how Vercel Cron calls it", cronGet.status === 200, String(cronGet.status));

  // ── Server routes that are not configured answer 404; the rest need a caller ──
  const post = (path, init = {}) => fetch(BASE + path, { body: "{}", headers: { "content-type": "application/json" }, method: "POST", ...init });
  const unconfigured = [];
  for (const path of ["/api/billing/stripe/checkout", "/api/billing/stripe/portal", "/api/billing/stripe/webhook", "/api/billing/stripe/withdraw", "/api/billing/apple/notifications", "/api/billing/apple/sync"]) {
    unconfigured.push(`${path} ${(await post(path)).status}`);
  }
  check("billing routes without their keys answer 404", unconfigured.every((line) => line.endsWith(" 404")), unconfigured.join(", "));
  check("account deletion without a session answers 401", (await post("/api/account/delete")).status === 401);
  await bobPage.getByRole("link", { name: "Boards" }).click();
  await openSettings(bobPage);
  await bobPage.getByTestId("upgrade").click();
  await bobPage.getByTestId("paywall").waitFor();
  await bobPage.getByTestId("immediate-start").check();
  await bobPage.getByTestId("paywall-buy").click();
  await bobPage.locator("[data-testid=paywall] [role=alert]").waitFor();
  check("with no payment provider set up, ordering says it isn't available and nothing breaks", (await bobPage.locator("[data-testid=paywall] [role=alert]").innerText()) === "This isn't available here right now. Try again later.");
  await bobPage.getByRole("button", { name: "Not now" }).last().click();
  await bobPage.getByRole("button", { name: "Close" }).click();
  await setBilling(false);
  await syncNow(bobPage);
  await until(() => bobPage.evaluate(() => window.__altu.getState().billing?.billing_enabled === false));
  await openSettings(bobPage);
  check("billing switched off again: Subscription is gone from Settings", (await texts(bobPage, "[data-testid=settings] h3")).join("|") === "Account|Export|Imports|Colours|About");
  await bobPage.getByRole("button", { name: "Close" }).click();

  // ── Change email ──────────────────────────────────────────────────────
  await openSettings(page);
  const newEmail = `moved-${randomUUID().slice(0, 8)}@e2e.test`;
  await page.getByTestId("change-email-open").click();
  await page.getByLabel("New email address").fill(newEmail);
  await page.getByRole("button", { name: "Email me a code" }).click();
  const changeCode = await codeFor(newEmail, /code/i);
  check("changing email sends a 6-digit code to the new address", !!changeCode, String(changeCode));
  await page.getByLabel("Code").fill(changeCode ?? "000000");
  await page.getByRole("button", { name: "Confirm" }).click();
  await page.getByText("Your email address was changed.").waitFor();
  ann.email = newEmail;
  const changed = (await service(`/auth/v1/admin/users/${ann.id}`)).json;
  check("…and the code confirms it: the account has the new address, shown in Settings", changed?.email === newEmail && (await page.getByTestId("settings-email").innerText()) === newEmail, changed?.email);
  await page.getByRole("button", { name: "Close" }).click();

  // ── Sign-out leaves nothing of the account on the device ──────────────
  const dave = await newUser("out");
  cleanup.push(dave);
  const daveContext = await signedInContext(browser, dave);
  const davePage = await daveContext.newPage();
  watch(davePage, "D");
  await davePage.goto(BASE + "/app");
  await ready(davePage);
  const before = await davePage.evaluate(async () => {
    const account = window.__altu.account;
    // A cached picture, something on the board clipboard, and what earlier versions left behind.
    await account.files.put(new Blob([new Uint8Array([1, 2, 3])]), "png", 1, 1);
    localStorage.setItem("altu-canvas-clipboard", "{}");
    localStorage.setItem("altu-draw.devices", '["00000000000000aa"]');
    localStorage.setItem("canvas.sync.device", "old");
    localStorage.setItem("canvas.pencilOnly", '{"enabled":true,"penSeen":true,"userChose":true}');
    sessionStorage.setItem("x", "y");
    await caches.open("stray").then((cache) => cache.put("/x", new Response("x")));
    return { databases: (await indexedDB.databases()).map((db) => db.name), device: account.device, files: (await account.db.keys("files")).length };
  });
  check("signed in, the device keeps the account's database with its cached pictures", before.databases.includes(`altu-draw:${dave.id}`) && before.files === 1, JSON.stringify(before));
  await davePage.getByRole("button", { name: "Account" }).click();
  await davePage.getByRole("button", { name: "Sign out…" }).click();
  // Signing out wipes the device and then loads the page afresh.
  await Promise.all([davePage.waitForEvent("load"), davePage.getByRole("button", { name: "Sign out", exact: true }).click()]);
  await davePage.getByRole("heading", { name: "Sign in" }).waitFor();
  await sleep(300);
  const after = await davePage.evaluate(async () => ({
    caches: await caches.keys(),
    databases: (await indexedDB.databases()).map((db) => db.name),
    local: Object.keys(localStorage).sort(),
    session: Object.keys(sessionStorage),
  }));
  check("after sign-out no IndexedDB database is left (library, boards, cached picture bytes, outbox)", after.databases.length === 0, after.databases.join(", "));
  check("…no Cache Storage and no sessionStorage", after.caches.length === 0 && after.session.length === 0, JSON.stringify({ caches: after.caches, session: after.session }));
  check("…and localStorage holds only the Pencil-only setting (no session, no user, no clipboard, no device id)", after.local.join("|") === "canvas.pencilOnly", after.local.join("|"));
  // The next person on the same browser.
  const erin = await newUser("next");
  cleanup.push(erin);
  const erinSession = await erin.session();
  await davePage.evaluate((session) => localStorage.setItem("altu-draw-auth", JSON.stringify(session)), erinSession);
  await davePage.goto(BASE + "/app");
  await ready(davePage);
  const erinDevice = await davePage.evaluate(() => window.__altu.account.device);
  check("a second account on the same browser stamps its changes with another device id", /^[0-9a-f]{16}$/.test(erinDevice) && erinDevice !== before.device && erinDevice !== "00000000000000aa", `${before.device} → ${erinDevice}`);
  check("…kept in that account's own database, not in localStorage", (await davePage.evaluate(async () => (await window.__altu.account.db.get("meta", "devices")).length === 1 && localStorage.getItem("altu-draw.devices") === null)));
  await daveContext.close();

  // ── Delete account, end to end ────────────────────────────────────────
  const annObjects = await objects(ann);
  check("before deletion the account has rows and a file on the server", annObjects.length === 1 && (await ann.rest("/rest/v1/library_nodes?select=id")).json.length === 5, annObjects.join(", "));
  await openSettings(page);
  await page.getByTestId("delete-account-open").click();
  const dialogText = await page.getByTestId("delete-account").innerText();
  check(
    "the delete dialog carries the required wording",
    (await page.getByRole("heading", { name: "Delete your account?" }).count()) === 1 && dialogText.includes("This erases your account and all your notes, images and stickers from our server. It can't be undone. Export first if you want to keep anything.") && (await page.getByTestId("delete-apple-warning").count()) === 0 && (await page.getByTestId("delete-export-first").count()) === 1,
    dialogText.replace(/\n/g, " / ")
  );
  const stale = await fetch(`${BASE}/api/account/delete`, { body: JSON.stringify({}), headers: { authorization: `Bearer ${(await ann.session().catch(() => ({}))).access_token ?? ""}`, "content-type": "application/json" }, method: "POST" });
  check("the deletion route does nothing without an explicit confirmation", stale.status >= 400 && (await service(`/auth/v1/admin/users/${ann.id}`)).status === 200, String(stale.status));
  await page.getByTestId("delete-send-code").click();
  const deleteCode = await codeFor(newEmail, /sign-in code/i);
  check("deleting asks for a code sent to the account's address", !!deleteCode && (await page.getByTestId("delete-confirm").isDisabled()), String(deleteCode));
  await page.getByLabel("Code").fill(deleteCode ?? "000000");
  await page.getByTestId("delete-confirm").click();
  await page.getByRole("heading", { name: "Sign in" }).waitFor({ timeout: 30_000 });
  check("after deleting, the app is signed out", true);
  const gone = {
    deletions: (await service(`/rest/v1/account_deletions?user_id=eq.${ann.id}&select=user_id,deleted_at`)).json,
    files: (await service(`/rest/v1/board_files?owner_id=eq.${ann.id}&select=hash`)).json.length,
    nodes: (await service(`/rest/v1/library_nodes?owner_id=eq.${ann.id}&select=id`)).json.length,
    objects: await objects(ann),
    patches: (await service(`/rest/v1/board_patches?owner_id=eq.${ann.id}&select=seq`)).json.length,
    user: (await service(`/auth/v1/admin/users/${ann.id}`)).status,
  };
  check("…every row of the account is gone", gone.nodes === 0 && gone.files === 0 && gone.patches === 0, JSON.stringify(gone));
  check("…its files are gone from Storage", gone.objects.length === 0, gone.objects.join(", "));
  check("…the account itself is gone", gone.user === 404, String(gone.user));
  check("…and the deletion log has the id and the time, nothing else", gone.deletions.length === 1 && Object.keys(gone.deletions[0]).sort().join() === "deleted_at,user_id" && !Number.isNaN(Date.parse(gone.deletions[0].deleted_at)), JSON.stringify(gone.deletions));
  const wiped = await page.evaluate(async () => ({ databases: (await indexedDB.databases()).map((db) => db.name), local: Object.keys(localStorage) }));
  check("…and nothing of it is left on the device", wiped.databases.length === 0 && wiped.local.every((key) => ["canvas.pencilOnly", "altu-draw.lang", "altu-draw.legacy-imported"].includes(key)), JSON.stringify(wiped));

  check("no page errors", errors.length === 0, errors.slice(0, 5).join(" | "));
} catch (error) {
  failedHard = error;
} finally {
  await setBilling(false);
  for (const user of cleanup) await user.remove().catch(() => {});
  await browser.close();
}

if (failedHard) {
  console.log(`FAIL the suite stopped: ${failedHard?.stack ?? failedHard}`);
  results.push({ name: "the suite ran to the end", ok: false });
}
const failed = results.filter((r) => !r.ok);
console.log(`\n${results.length - failed.length}/${results.length} passed`);
process.exit(failed.length ? 1 : 0);
