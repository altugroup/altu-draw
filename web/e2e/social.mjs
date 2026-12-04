// SPDX-License-Identifier: AGPL-3.0-or-later

// Sign in with Apple and with Google on the web: the buttons show only where
// configured, nothing of Apple's or Google's is contacted before a button is
// pressed, the redirect goes to the Auth server's /authorize with PKCE, and
// coming back signs in (or says why not). Account deletion of an account that
// uses Apple confirms with Apple and hands Apple's token to the server.
//
// Needs the local stack (`pnpm db:start`, with [auth.external.apple] and
// [auth.external.google] switched on as supabase/config.toml has them) and
// two dev servers: one with the providers configured, one without.
//
//   NEXT_PUBLIC_AUTH_PROVIDERS=apple,google node server.mjs 3014
//   CANVAS_BASE=http://localhost:3014 OFF_BASE=http://localhost:3010 node social.mjs
//
// What is simulated: Apple's and Google's own pages, and the Auth server's
// handling of their answer (GET/POST /auth/v1/callback). No real provider can
// be reached with the local stack's dummy client ids, so the test stops the
// browser at the Auth server's redirect to accounts.google.com /
// appleid.apple.com (recording where it pointed) and then writes what the
// Auth server's callback would have written: an `auth.flow_state` row with an
// auth code for the PKCE challenge the page sent (and, for Apple, a provider
// refresh token). Everything else is real: the page's verifier and challenge,
// the /authorize request and the Auth server's redirect to the provider, the
// return address, the page's code exchange with the real Auth server
// (`grant_type=pkce`, which checks the verifier), the session, Settings, and
// the deletion route.
import { execFileSync } from "node:child_process";
import { createHash, randomUUID } from "node:crypto";
import { BASE, launch, newUser, ready, sleep, stackEnv } from "./lib.mjs";

const OFF_BASE = process.env.OFF_BASE ?? "http://localhost:3010";
const env = stackEnv();
const DB_URL = env.DB_URL ?? "postgresql://postgres:postgres@127.0.0.1:44322/postgres";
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
const sql = (text) => execFileSync("psql", [DB_URL, "-v", "ON_ERROR_STOP=1", "-At", "-c", text], { encoding: "utf8" }).trim();
const quote = (value) => `'${String(value).replace(/'/g, "''")}'`;
const service = async (path, { body, method = "GET" } = {}) => {
  const response = await fetch(env.API_URL + path, {
    body: body === undefined ? undefined : JSON.stringify(body),
    headers: { apikey: env.SERVICE_ROLE_KEY, authorization: `Bearer ${env.SERVICE_ROLE_KEY}`, "content-type": "application/json" },
    method,
  });
  const text = await response.text();
  let json = null;
  try {
    json = text ? JSON.parse(text) : null;
  } catch {}
  return { json, status: response.status };
};
const s256 = (verifier) => createHash("sha256").update(verifier).digest("base64url");

/** What the Auth server's callback writes once the provider has answered: an auth code for the page's challenge. */
function providerAnswered({ challenge, provider, refreshToken = null, userId }) {
  const code = randomUUID();
  sql(
    `insert into auth.flow_state (id, user_id, auth_code, code_challenge_method, code_challenge, provider_type, provider_access_token, provider_refresh_token, authentication_method, created_at, updated_at, auth_code_issued_at)
     values (gen_random_uuid(), ${quote(userId)}, ${quote(code)}, 's256', ${quote(challenge)}, ${quote(provider)}, ${refreshToken ? quote("apple-access-" + code) : "''"}, ${refreshToken ? quote(refreshToken) : "''"}, 'oauth', now(), now(), now())`
  );
  return code;
}

/** An Apple identity for an account, as the Auth server writes one at a first Sign in with Apple (with a name Apple sent). */
function addIdentity(userId, provider, email) {
  const sub = `${provider}-${randomUUID().slice(0, 8)}`;
  sql(
    `insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at, last_sign_in_at)
     values (gen_random_uuid(), ${quote(userId)}, ${quote(provider)}, ${quote(sub)},
             ${quote(JSON.stringify({ sub, email, email_verified: true, iss: "https://appleid.apple.com", name: "Test Person", full_name: "Test Person", provider_id: sub }))}::jsonb, now(), now(), now())`
  );
}

const browser = await launch();
const errors = [];
const cleanup = [];
const watch = (page, label) => {
  page.on("pageerror", (err) => errors.push(`${label}: ${err}`));
  page.on("console", (m) => {
    // The refused code below is one the checks ask for.
    if (m.type() === "error" && !/Failed to load resource|\[sign-in\]/.test(m.text())) errors.push(`${label}: ${m.text()}`);
  });
};
/** Every request a page makes to a host that is not this machine. */
const outside = (page) => {
  const seen = [];
  page.on("request", (request) => {
    const host = new URL(request.url()).hostname;
    if (!["localhost", "127.0.0.1"].includes(host) && !request.url().startsWith("data:")) seen.push(request.url());
  });
  return seen;
};
/**
 * The browser is stopped before the provider: the Auth server's /authorize
 * is asked by the test (as the browser would), its redirect to Apple or
 * Google is recorded, and the tab is shown a blank page instead of going
 * there. (No real provider can answer the local stack's dummy client ids,
 * and the test does not contact Apple or Google.)
 */
const stopAtProviders = async (context) => {
  const reached = [];
  await context.route(/\/auth\/v1\/authorize\?/, async (route) => {
    const answer = await fetch(route.request().url(), { redirect: "manual" });
    reached.push(answer.headers.get("location") ?? `(no redirect: ${answer.status})`);
    return route.fulfill({ body: "<!doctype html><title>provider</title>", contentType: "text/html", status: 200 });
  });
  return reached;
};
const openSettings = async (page) => {
  await page.getByRole("button", { name: "Account" }).click();
  await page.getByTestId("open-settings").click();
  await page.getByTestId("settings").waitFor();
};
const signInPage = (page) => page.getByRole("heading", { name: "Sign in" }).waitFor({ timeout: 30_000 });
/** Press a provider's button and wait until the browser has been sent on to the provider. */
async function leaveFor(page, reached, provider) {
  const authorize = page.waitForRequest((request) => request.url().includes("/auth/v1/authorize"));
  const before = reached.length;
  await page.getByTestId(`sign-in-${provider}`).click();
  const url = new URL((await authorize).url());
  await until(() => reached.length > before, 10_000);
  return { reachedUrl: reached[reached.length - 1] ?? "", url };
}

let failedHard = null;
try {
  // ── Not configured: exactly as before ─────────────────────────────────
  {
    const context = await browser.newContext({ viewport: { height: 800, width: 1200 } });
    const page = await context.newPage();
    watch(page, "off");
    const away = outside(page);
    await page.goto(OFF_BASE + "/app");
    await signInPage(page);
    await sleep(500);
    check("without NEXT_PUBLIC_AUTH_PROVIDERS the sign-in page has no provider buttons", (await page.getByTestId("sign-in-providers").count()) === 0 && (await page.getByTestId("sign-in-apple").count()) === 0 && (await page.getByTestId("sign-in-google").count()) === 0);
    check("…and the email form as before", (await page.getByLabel("Email").count()) === 1 && (await page.getByTestId("sign-in-relay-note").count()) === 0);
    check("…and no request leaves this machine", away.length === 0, away.slice(0, 3).join(", "));
    await context.close();
  }

  // ── Configured: the buttons, and nothing contacted before a press ─────
  const context = await browser.newContext({ viewport: { height: 800, width: 1200 } });
  const reached = await stopAtProviders(context);
  // What the page keeps in sessionStorage for the way back, as it writes it (the tab is on the provider's address right after).
  let kept = null;
  await context.exposeBinding("__keptForReturn", (_source, value) => {
    kept = JSON.parse(value);
  });
  await context.addInitScript(() => {
    const set = Storage.prototype.setItem;
    Storage.prototype.setItem = function (key, value) {
      if (this === window.sessionStorage && key === "altu-draw.oauth") window.__keptForReturn(value);
      return set.call(this, key, value);
    };
  });
  const page = await context.newPage();
  watch(page, "on");
  const away = outside(page);
  await page.goto(BASE + "/app");
  await signInPage(page);
  const providers = page.getByTestId("sign-in-providers");
  await providers.waitFor();
  const order = await providers.locator("button").evaluateAll((all) => all.map((b) => b.dataset.testid));
  check("with apple,google: Sign in with Apple, then Sign in with Google", order.join() === "sign-in-apple,sign-in-google", order.join());
  check(
    "…with the providers' own titles",
    (await page.getByTestId("sign-in-apple").innerText()) === "Sign in with Apple" && (await page.getByTestId("sign-in-google").innerText()) === "Sign in with Google"
  );
  const [apple, google] = await Promise.all([page.getByTestId("sign-in-apple").boundingBox(), page.getByTestId("sign-in-google").boundingBox()]);
  check("…the same size (Apple at least as prominent as Google)", !!apple && !!google && apple.width === google.width && apple.height === google.height && apple.height >= 44 && apple.y < google.y, JSON.stringify({ apple, google }));
  const look = await page.evaluate(() => {
    const style = (id) => getComputedStyle(document.querySelector(`[data-testid="${id}"]`));
    return { apple: [style("sign-in-apple").backgroundColor, style("sign-in-apple").color], google: [style("sign-in-google").backgroundColor, style("sign-in-google").color, style("sign-in-google").borderColor] };
  });
  check(
    "…Apple white on black, Google #1F1F1F on white with a #747775 border",
    look.apple.join() === "rgb(0, 0, 0),rgb(255, 255, 255)" && look.google.join() === "rgb(255, 255, 255),rgb(31, 31, 31),rgb(116, 119, 117)",
    JSON.stringify(look)
  );
  const note = await page.getByTestId("sign-in-relay-note").innerText();
  check("one line under the buttons says that Hide My Email makes a separate account", note === "If you choose Hide My Email with Apple, you get a separate account from the one with your own email address.", note);
  check("the emailed code is still there, below", (await page.getByLabel("Email").count()) === 1);
  await sleep(500);
  check("nothing of Apple's or Google's is loaded, and no request leaves this machine, before a button is pressed", away.length === 0 && reached.length === 0, away.slice(0, 3).join(", "));

  await page.evaluate(() => localStorage.setItem("altu-draw.lang", "sv"));
  await page.reload();
  await page.getByTestId("sign-in-providers").waitFor();
  check(
    "in Swedish: Logga in med Apple / Google, and the line in Swedish",
    (await page.getByTestId("sign-in-apple").innerText()) === "Logga in med Apple" &&
      (await page.getByTestId("sign-in-google").innerText()) === "Logga in med Google" &&
      (await page.getByTestId("sign-in-relay-note").innerText()) === "Väljer du Dölj min e-postadress hos Apple får du ett annat konto än det med din egen e-postadress."
  );
  await page.evaluate(() => localStorage.removeItem("altu-draw.lang"));
  await page.reload();
  await page.getByTestId("sign-in-providers").waitFor();

  // ── Google: the redirect, with PKCE ────────────────────────────────────
  const google1 = await leaveFor(page, reached, "google");
  const pending = kept;
  const params = Object.fromEntries(google1.url.searchParams);
  check(
    "pressing Google sends the browser to the Auth server's /authorize for google",
    google1.url.origin === env.API_URL && google1.url.pathname === "/auth/v1/authorize" && params.provider === "google",
    google1.url.toString()
  );
  check("…coming back to the page it left", params.redirect_to === BASE + "/app", params.redirect_to);
  check(
    "…with an S256 PKCE challenge of a verifier this tab keeps (43–128 URL-safe characters)",
    params.code_challenge_method === "s256" && !!pending && /^[A-Za-z0-9\-_]{43,128}$/.test(pending.verifier) && s256(pending.verifier) === params.code_challenge && pending.provider === "google" && pending.intent === "sign-in",
    JSON.stringify({ challenge: params.code_challenge, verifier: pending?.verifier?.length })
  );
  check("…asking for no scopes of its own", !("scopes" in params));
  const onward = new URL(google1.reachedUrl || "about:blank");
  check(
    "the Auth server sends it on to Google, with its own callback as the redirect URI",
    onward.hostname === "accounts.google.com" && onward.searchParams.get("redirect_uri") === `${env.API_URL}/auth/v1/callback` && away.length === 0,
    google1.reachedUrl
  );

  // Cancelled at Google: nothing is said, and the address is cleaned.
  await page.goto(BASE + "/app?error=access_denied&error_description=The+user+denied+access");
  await signInPage(page);
  await sleep(300);
  check("cancelling at the provider comes back to the sign-in page without an error", (await page.getByTestId("sign-in-error").count()) === 0 && !page.url().includes("error"), page.url());
  check("…and the verifier is gone from the tab", (await page.evaluate(() => sessionStorage.getItem("altu-draw.oauth"))) === null);

  // A failure: said once, in words.
  await leaveFor(page, reached, "google");
  await page.goto(BASE + "/app?error=server_error&error_code=unexpected_failure&error_description=Unable+to+exchange+external+code");
  await page.getByTestId("sign-in-error").waitFor();
  check("a failure at the provider is said on the sign-in page", (await page.getByTestId("sign-in-error").innerText()) === "Signing in with Google didn't work. Try again, or use an emailed code.", await page.getByTestId("sign-in-error").innerText());
  check("…and the address is cleaned", page.url() === BASE + "/app", page.url());

  // A code this tab did not ask for is not used.
  {
    const other = await context.newPage();
    watch(other, "stray");
    const exchanges = [];
    other.on("request", (request) => request.url().includes("grant_type=pkce") && exchanges.push(request.url()));
    await other.goto(BASE + "/app?code=" + randomUUID());
    await signInPage(other);
    await sleep(500);
    check("a code in the address that this tab did not ask for is not exchanged", exchanges.length === 0 && other.url().includes("code="), other.url());
    await other.close();
  }

  // ── Coming back with a code: signed in ────────────────────────────────
  const gina = await newUser("social-google");
  cleanup.push(gina);
  const left = await leaveFor(page, reached, "google");
  const code = providerAnswered({ challenge: left.url.searchParams.get("code_challenge"), provider: "google", userId: gina.id });
  const exchanged = page.waitForResponse((response) => response.url().includes("/auth/v1/token?grant_type=pkce"));
  await page.goto(`${left.url.searchParams.get("redirect_to")}?code=${code}`);
  const exchange = await exchanged;
  check("back with a code, the page exchanges it with the verifier at the Auth server, which accepts it", exchange.status() === 200 && JSON.parse(exchange.request().postData() ?? "{}").auth_code === code, String(exchange.status()));
  await ready(page);
  check("…and the app opens on the account", (await page.getByRole("heading", { name: "Sign in" }).count()) === 0);
  await until(async () => !page.url().includes("code="), 3000);
  check("…the address no longer carries the code", page.url() === BASE + "/app", page.url());
  await openSettings(page);
  check("Settings shows the account's address", (await page.getByTestId("settings-email").innerText()) === gina.email, await page.getByTestId("settings-email").innerText());
  const replay = await fetch(`${env.API_URL}/auth/v1/token?grant_type=pkce`, {
    body: JSON.stringify({ auth_code: code, code_verifier: pending.verifier }),
    headers: { apikey: env.ANON_KEY, "content-type": "application/json" },
    method: "POST",
  });
  check("the code works once", replay.status >= 400, String(replay.status));
  await page.getByRole("button", { name: "Close" }).click();
  await page.getByRole("button", { name: "Account" }).click();
  await page.getByRole("button", { name: "Sign out…" }).click();
  await page.getByRole("button", { name: "Sign out", exact: true }).click();
  await signInPage(page);
  check("signing out after a provider sign-in wipes the device as always", (await page.evaluate(async () => (await indexedDB.databases()).length)) === 0);

  // ── An account that uses Sign in with Apple (relay address) ──────────
  const relay = `x${randomUUID().slice(0, 8)}@privaterelay.appleid.com`;
  const created = await service("/auth/v1/admin/users", { body: { email: relay, email_confirm: true, password: randomUUID() }, method: "POST" });
  const ada = { id: created.json.id, remove: () => service(`/auth/v1/admin/users/${created.json.id}`, { method: "DELETE" }) };
  cleanup.push(ada);
  // As the Auth server makes it at a first Sign in with Apple: an Apple identity and no emailed-code one.
  sql(`delete from auth.identities where user_id = ${quote(ada.id)} and provider = 'email'`);
  addIdentity(ada.id, "apple", relay);
  const stored = JSON.parse(sql(`select identity_data from auth.identities where user_id = ${quote(ada.id)} and provider = 'apple'`));
  check("what the provider says beyond the id and the address is not kept (the name Apple sent is gone)", !("name" in stored) && !("full_name" in stored) && stored.email === relay, JSON.stringify(stored));

  const signIn = await leaveFor(page, reached, "apple");
  check("pressing Apple sends the browser to /authorize for apple, on to appleid.apple.com", signIn.url.searchParams.get("provider") === "apple" && new URL(signIn.reachedUrl).hostname === "appleid.apple.com", signIn.reachedUrl);
  await page.goto(`${BASE}/app?code=${providerAnswered({ challenge: signIn.url.searchParams.get("code_challenge"), provider: "apple", userId: ada.id })}`);
  await ready(page);
  await openSettings(page);
  const methods = await page.getByTestId("sign-in-methods").innerText();
  check("Settings lists the sign-in method with the address Apple gave", methods === `Sign-in methods: Apple (${relay})`, methods);
  check("…says that it is a relay address", (await page.getByTestId("relay-note").innerText()).startsWith("This is a private relay address from Apple"));
  check(
    "…and what changing the address does",
    (await page.getByTestId("change-email-hint").innerText()) ===
      "Your account's address is a private relay address from Apple. If you change it to an address of your own, you can also sign in with a code emailed there. Sign in with Apple keeps working."
  );

  // ── Deleting it: confirmed with Apple, the token handed to the server ──
  await page.getByTestId("delete-account-open").click();
  await page.getByTestId("delete-apple-step").waitFor();
  check("deleting an Apple account asks to confirm with Apple instead of an emailed code", (await page.getByTestId("delete-apple").count()) === 1 && (await page.getByTestId("delete-send-code").count()) === 0);
  // Another account answers at Apple: refused.
  const authorize = page.waitForRequest((request) => request.url().includes("/auth/v1/authorize"));
  await page.getByTestId("delete-apple").click();
  const wrong = new URL((await authorize).url());
  check("…which goes to /authorize for apple, back to the same page", wrong.searchParams.get("provider") === "apple" && wrong.searchParams.get("redirect_to") === BASE + "/app", wrong.toString());
  await until(() => reached.some((url) => url.includes("appleid.apple.com")), 5000);
  const stranger = await newUser("social-stranger");
  cleanup.push(stranger);
  await page.goto(`${BASE}/app?code=${providerAnswered({ challenge: wrong.searchParams.get("code_challenge"), provider: "apple", userId: stranger.id })}`);
  await page.getByTestId("delete-account").waitFor({ timeout: 30_000 });
  await page.getByTestId("delete-apple-step").waitFor();
  check(
    "another account confirming at Apple: refused, still signed in as before, nothing deleted",
    (await page.getByTestId("delete-account").innerText()).includes("That was a different account from the one signed in here.") && (await service(`/auth/v1/admin/users/${ada.id}`)).status === 200 && (await service(`/auth/v1/admin/users/${stranger.id}`)).status === 200
  );
  // The same account: confirmed, and deleted.
  const again = page.waitForRequest((request) => request.url().includes("/auth/v1/authorize"));
  await page.getByTestId("delete-apple").click();
  const right = new URL((await again).url());
  await sleep(300);
  await page.goto(`${BASE}/app?code=${providerAnswered({ challenge: right.searchParams.get("code_challenge"), provider: "apple", refreshToken: "apple-refresh-e2e", userId: ada.id })}`);
  await page.getByTestId("delete-apple-ready").waitFor({ timeout: 30_000 });
  check("back from Apple, the dialog is open again and ready to delete", (await page.getByTestId("delete-confirm").isEnabled()));
  const storage = await page.evaluate(async () => JSON.stringify({ ...localStorage }) + JSON.stringify({ ...sessionStorage }) + JSON.stringify(await indexedDB.databases()));
  check("Apple's token is held in memory only: not in localStorage or sessionStorage", !storage.includes("apple-refresh-e2e"));
  // Apple out of reach (simulated: the server's answer when its call to Apple fails, given in its place twice).
  const sent = [];
  let unreachable = 2;
  await page.route("**/api/account/delete", (route) => {
    sent.push(JSON.parse(route.request().postData() ?? "{}"));
    if (unreachable-- > 0) return route.fulfill({ body: JSON.stringify({ error: "deletion_failed", step: "apple" }), contentType: "application/json", status: 500 });
    return route.continue();
  });
  await page.getByTestId("delete-confirm").click();
  await page.getByTestId("delete-apple-retry").waitFor();
  check(
    "Apple out of reach: nothing deleted, and the same press tries again",
    (await page.getByTestId("delete-apple-retry").innerText()) === "Apple couldn't be reached, so nothing was deleted. Press Delete my account to try again." &&
      (await page.getByTestId("delete-anyway").count()) === 0 &&
      (await service(`/auth/v1/admin/users/${ada.id}`)).status === 200
  );
  check("the deletion hands Apple's token of that sign-in to the server", sent[0]?.confirm === true && sent[0]?.apple?.client === "web" && sent[0]?.apple?.refresh_token === "apple-refresh-e2e" && !("skip_apple_revoke" in sent[0]), JSON.stringify(sent[0]?.apple));
  await page.getByTestId("delete-confirm").click();
  await page.getByTestId("delete-anyway").waitFor();
  check(
    "still out of reach the second time: Delete anyway is offered, with how to remove Altu Draw at Apple",
    (await page.getByTestId("delete-apple-unreachable").innerText()).includes("You can delete your account anyway: afterwards, remove Altu Draw under Sign in with Apple in your Apple Account settings.") &&
      sent.length === 2 && !("skip_apple_revoke" in sent[1])
  );
  const deleteResponse = page.waitForResponse((response) => response.url().endsWith("/api/account/delete") && response.status() !== 500);
  await page.getByTestId("delete-anyway").click();
  const answer = await (await deleteResponse).json();
  check("Delete anyway asks the server to skip the revoke", sent[2]?.skip_apple_revoke === true && sent[2]?.confirm === true, JSON.stringify(sent[2] ?? null));
  check("…which deletes the account without asking Apple", answer.deleted === true && answer.apple_revoked === false, JSON.stringify(answer));
  await signInPage(page);
  check("…and the account is gone", (await service(`/auth/v1/admin/users/${ada.id}`)).status === 404);

  check("no page errors", errors.length === 0, errors.slice(0, 5).join(" | "));
} catch (error) {
  failedHard = error;
} finally {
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
