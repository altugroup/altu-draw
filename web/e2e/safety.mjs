// SPDX-License-Identifier: AGPL-3.0-or-later

// Reporting and blocking (spec/collaboration.md §13): Ann (owner) shares a
// board with Vic (editor) and pins a comment. Vic reports the board, the
// comment and Ann; reports are stored, limited to 20 a day; Vic blocks Ann
// and loses her board; her new invite does not reach him; he unblocks her
// in Settings. Then Ann blocks Vic on a second board and he is removed.
//
// Needs the LOCAL stack with Realtime running and a dev server:
//   node server.mjs 3348 & CANVAS_BASE=http://localhost:3348 node safety.mjs
// It turns `sharing_enabled` on and puts it back as it was when it ends,
// also on failure.
import { BASE, launch, newUser, ready, sent, signedInContext, sleep, stackEnv } from "./lib.mjs";

const results = [];
const check = (name, ok, detail = "") => {
  results.push({ name, ok });
  console.log(`${ok ? "PASS" : "FAIL"} ${name}${detail ? " — " + detail : ""}`);
};
const until = async (probe, timeout = 10_000, step = 100) => {
  const end = Date.now() + timeout;
  for (;;) {
    const value = await probe();
    if (value || Date.now() > end) return value;
    await sleep(step);
  }
};

const env = stackEnv();
if (!/^https?:\/\/(127\.0\.0\.1|localhost)[:/]/.test(env.API_URL)) throw new Error(`refusing: ${env.API_URL} is not a local stack`);
const admin = { apikey: env.SERVICE_ROLE_KEY, authorization: `Bearer ${env.SERVICE_ROLE_KEY}`, "content-type": "application/json" };
const rest = async (path, init = {}) => {
  const response = await fetch(`${env.API_URL}/rest/v1/${path}`, { headers: admin, ...init });
  if (!response.ok) throw new Error(`${path}: ${response.status} ${await response.text()}`);
  return response.status === 204 ? null : response.json();
};
const readConfig = async () => (await rest("app_config?select=sharing_enabled&limit=1"))[0];
const setConfig = (patch) => rest("app_config?id=eq.true", { body: JSON.stringify(patch), method: "PATCH" });

const REASONS = ["Spam", "Harassment or hate", "Sexual content", "Violence or threats", "Illegal content", "Something else"];
const SENT = "Thanks. We review reports within 24 hours and may remove content or accounts.";

const before = await readConfig();
const browser = await launch();
const errors = [];
const watch = (page, label) => {
  page.on("pageerror", (err) => errors.push(`${label}: ${err}`));
  page.on("console", (m) => {
    if (m.type() === "error" && !/Failed to load resource|Failed to fetch/.test(m.text())) errors.push(`${label}: ${m.text()}`);
  });
};
const device = async (user, label) => {
  const context = await signedInContext(browser, user);
  const page = await context.newPage();
  watch(page, label);
  return { context, page };
};
const profile = async (page, name) => {
  await page.waitForSelector('[data-testid="profile-name"]', { timeout: 15_000 });
  await page.fill('[data-testid="profile-name"]', name);
  await page.click('[data-testid="profile-continue"]');
};
const joined = (page) => until(() => page.evaluate(() => window.__altu.account.live.state === "joined"), 15_000);
const more = (page) => page.locator('[aria-label="More tools"]').click();
const sheet = (page) => page.locator('[data-testid="report-sheet"]');
const reportsOf = (userId) => rest(`abuse_reports?reporter_id=eq.${userId}&select=*&order=created_at.asc`);

const [ann, vic] = [await newUser("ann"), await newUser("vic")];
const boards = [];
try {
  await setConfig({ sharing_enabled: true });

  // ── Ann makes a board and shares it with Vic as an editor ──
  const a = await device(ann, "ann");
  await a.page.goto(`${BASE}/app`);
  await ready(a.page);
  await until(() => a.page.evaluate(() => window.__altu.account.sharing.refresh().then(() => window.__altu.account.sharing.enabled)), 10_000, 500);
  const canvas = await a.page.evaluate(() => window.__altu.account.library.create("canvas", "Lecture", null));
  boards.push(canvas);
  await sent(a.page);
  await a.page.evaluate(async ([id, email]) => {
    const sharing = window.__altu.account.sharing;
    await sharing.saveProfile({ colour: 3, displayName: "Ann Lind" });
    await sharing.api.inviteToNode(id, email, "editor");
    await sharing.refresh();
  }, [canvas, vic.email]);

  const v = await device(vic, "vic");
  await v.page.goto(`${BASE}/app`);
  await ready(v.page);
  await until(() => v.page.evaluate(() => window.__altu.account.sharing.refresh().then(() => window.__altu.account.sharing.getEntries().length > 0)), 10_000, 500);

  await a.page.goto(`${BASE}/c/${canvas}`);
  await a.page.waitForSelector("canvas");
  await v.page.goto(`${BASE}/c/${canvas}`);
  await profile(v.page, "Vic Viewer");
  await v.page.waitForSelector("canvas", { timeout: 15_000 });
  await joined(a.page);
  await joined(v.page);

  // ── Report board… (§13.1) ──
  await more(v.page);
  check("Report board… is in the More menu of a board shared with you", (await v.page.locator('[data-testid="report-board"]').innerText().catch(() => "")).trim() === "Report board…");
  await more(a.page);
  check("Report board… is not on your own board", (await a.page.locator('[data-testid="report-board"]').count()) === 0);
  await a.page.keyboard.press("Escape");

  await v.page.locator('[data-testid="report-board"]').click();
  await sheet(v.page).waitFor();
  const reasons = (await v.page.locator('[data-testid^="report-reason-"]').allInnerTexts()).map((text) => text.trim());
  check("the sheet lists the six reasons in order", reasons.join("|") === REASONS.join("|"), reasons.join("|"));
  const disabledFirst = await v.page.locator('[data-testid="report-send"]').isDisabled();
  await v.page.locator('[data-testid="report-reason-harassment"]').click();
  check("Send is disabled until a reason is chosen", disabledFirst && !(await v.page.locator('[data-testid="report-send"]').isDisabled()));
  await v.page.locator('[data-testid="report-details"]').fill("x".repeat(1100));
  const length = (await v.page.locator('[data-testid="report-details"]').inputValue()).length;
  check("the details field stops at 1000 characters", length === 1000, String(length));
  await v.page.locator('[data-testid="report-details"]').fill("  A rude drawing  ");
  await v.page.locator('[data-testid="report-send"]').click();
  const sentText = await until(() => v.page.locator('[data-testid="report-sent"]').innerText().catch(() => ""), 10_000);
  check("sent: “Thanks. We review reports within 24 hours and may remove content or accounts.”", sentText === SENT, sentText);
  await v.page.locator('[data-testid="report-done"]').click();
  const boardReports = await reportsOf(vic.id);
  const first = boardReports[0];
  check(
    "the board report is stored with its reason and details, by the reporter",
    boardReports.length === 1 && first.board_id === canvas && first.reason === "harassment" && first.details === "A rude drawing" && first.item_id === null && first.reported_user_id === null && first.status === "open",
    JSON.stringify(first)
  );

  // ── Report comment… ──
  await more(a.page);
  await a.page.getByRole("button", { name: "Comment", exact: true }).click();
  await a.page.mouse.click(500, 500);
  await a.page.locator('[data-testid="comment-composer-field"]').fill("You are all wrong");
  await a.page.locator('[data-testid="comment-composer-submit"]').click();
  await until(async () => (await a.page.locator('[data-testid="comment-pin"]').count()) === 1, 5000);
  await sent(a.page);
  await a.page.locator('[data-testid="comment-pin"]').click();
  await a.page.locator('[data-testid="comment-thread"]').waitFor();
  const ownReport = await a.page.locator('[data-testid="comment-report"]').count();
  await a.page.locator('[data-testid="comment-close"]').click();
  await v.page.evaluate(() => window.__altuEngine.setCamera({ x: 0, y: 0, zoom: 1 }));
  await a.page.evaluate(() => window.__altuEngine.setCamera({ x: 0, y: 0, zoom: 1 }));
  const pin = v.page.locator('[data-testid="comment-pin"]');
  await until(async () => (await pin.count()) === 1, 15_000, 250);
  const threadId = await pin.getAttribute("data-thread-id");
  await pin.click();
  await v.page.locator('[data-testid="comment-thread"]').waitFor();
  // The author resolves once comment_authors has Ann's token.
  await until(async () => (await v.page.locator('[data-testid="comment-author"]').innerText().catch(() => "")) === "Ann Lind", 10_000, 250);
  const otherReport = await v.page.locator('[data-testid="comment-report"]').innerText().catch(() => "");
  check("Report comment… is on someone else's comment, not on your own", ownReport === 0 && otherReport.trim() === "Report comment…", `${ownReport} ${otherReport}`);
  await v.page.locator('[data-testid="comment-report"]').click();
  await sheet(v.page).waitFor();
  const commentTitle = await sheet(v.page).locator("h2").innerText();
  await v.page.locator('[data-testid="report-reason-spam"]').click();
  await v.page.locator('[data-testid="report-send"]').click();
  await v.page.locator('[data-testid="report-sent"]').waitFor();
  await v.page.locator('[data-testid="report-done"]').click();
  const commentReport = (await reportsOf(vic.id))[1];
  check(
    "the comment report names the comment and its author",
    commentTitle === "Report comment" && commentReport?.item_id === threadId && commentReport?.reported_user_id === ann.id && commentReport?.reason === "spam" && commentReport?.details === null,
    `${commentTitle} ${JSON.stringify(commentReport)}`
  );
  if (await v.page.locator('[data-testid="comment-close"]').count()) await v.page.locator('[data-testid="comment-close"]').click();

  // ── Swedish ──
  await v.page.evaluate(() => localStorage.setItem("altu-draw.lang", "sv"));
  await v.page.reload();
  await v.page.waitForSelector("canvas", { timeout: 15_000 });
  await more(v.page);
  await v.page.locator('[data-testid="report-board"]').click();
  await sheet(v.page).waitFor();
  const svTitle = await sheet(v.page).locator("h2").innerText();
  const svSend = await v.page.locator('[data-testid="report-send"]').innerText();
  check("in Swedish the sheet is “Rapportera tavlan” with “Skicka”", svTitle === "Rapportera tavlan" && svSend === "Skicka", `${svTitle} / ${svSend}`);
  await v.page.locator('[data-testid="report-cancel"]').click();
  await v.page.evaluate(() => localStorage.setItem("altu-draw.lang", "en"));
  await v.page.reload();
  await v.page.waitForSelector("canvas", { timeout: 15_000 });
  await joined(v.page);

  // ── At most 20 a day ──
  await v.page.evaluate(async (board) => {
    for (let i = 0; i < 18; i += 1) await window.__altu.account.sharing.report({ board_id: board, details: null, item_id: null, reason: "other", reported_user_id: null });
  }, canvas);
  await more(v.page);
  await v.page.locator('[data-testid="report-board"]').click();
  await sheet(v.page).waitFor();
  await v.page.locator('[data-testid="report-reason-spam"]').click();
  await v.page.locator('[data-testid="report-send"]').click();
  const limited = await until(() => v.page.locator('[data-testid="report-error"]').innerText().catch(() => ""), 10_000);
  check("the 21st report in 24 hours shows “You've sent many reports today. Try again tomorrow.”", limited === "You've sent many reports today. Try again tomorrow." && (await reportsOf(vic.id)).length === 20, limited);
  await v.page.locator('[data-testid="report-cancel"]').click();
  // A day later (the stored times are moved back).
  await rest(`abuse_reports?reporter_id=eq.${vic.id}`, { body: JSON.stringify({ created_at: new Date(Date.now() - 25 * 3600_000).toISOString() }), method: "PATCH" });

  // ── Report user… and Block user in the presence menu ──
  await until(async () => (await v.page.locator('[data-testid="presence-avatar"]').count()) === 1, 15_000);
  await v.page.locator('[data-testid="presence-avatars"]').click();
  const person = v.page.locator('[data-testid="presence-person"]');
  const personText = await person.innerText().catch(() => "");
  check(
    "the presence menu has Report user… and Block user beside each person",
    (await person.count()) === 1 && (await person.locator('[data-testid="presence-report"]').count()) === 1 && (await person.locator('[data-testid="presence-block"]').count()) === 1 && /Ann Lind/.test(personText),
    personText.replace(/\n/g, " ")
  );
  await person.locator('[data-testid="presence-report"]').click();
  await sheet(v.page).waitFor();
  const userTitle = await sheet(v.page).locator("h2").innerText();
  await v.page.locator('[data-testid="report-reason-other"]').click();
  await v.page.locator('[data-testid="report-send"]').click();
  const alsoBlock = await until(() => v.page.locator('[data-testid="report-also-block"]').innerText().catch(() => ""), 10_000);
  check("after Report user, “Also block Ann Lind” is offered", userTitle === "Report Ann Lind" && alsoBlock === "Also block Ann Lind", `${userTitle} / ${alsoBlock}`);

  // ── Blocking (§13.2) ──
  await v.page.locator('[data-testid="report-also-block"]').click();
  const lost = await until(() => v.page.locator('[data-testid="share-lost"]').innerText().catch(() => ""), 15_000, 250);
  const entries = await v.page.evaluate(() => window.__altu.account.sharing.getEntries().map((entry) => entry.nodeId));
  check("Also block: the owner's board closes and leaves Shared with me", /You no longer have access to this board/.test(lost) && !entries.includes(canvas), `${lost.replace(/\n/g, " ")} ${JSON.stringify(entries)}`);
  const blocks = await rest(`user_blocks?blocker_id=eq.${vic.id}&select=blocked_id`);
  const memberships = await rest(`node_members?node_id=eq.${canvas}&user_id=eq.${vic.id}&select=role`);
  const userReport = (await reportsOf(vic.id)).find((row) => row.reported_user_id === ann.id && row.item_id === null);
  check("the block is stored and the membership is gone", blocks.length === 1 && blocks[0].blocked_id === ann.id && memberships.length === 0 && userReport?.reason === "other", JSON.stringify({ blocks, memberships }));

  await a.page.evaluate(async ([id, email]) => window.__altu.account.sharing.api.inviteToNode(id, email, "editor"), [canvas, vic.email]);
  const redeemed = await v.page.evaluate(() => window.__altu.account.sharing.redeemInvites());
  const again = await rest(`node_members?node_id=eq.${canvas}&user_id=eq.${vic.id}&select=role`);
  check("an invite from the blocked owner does not make a member", again.length === 0 && redeemed === 0, `${again.length} ${redeemed}`);

  // ── Settings → Blocked users ──
  await v.page.goto(`${BASE}/app`);
  await ready(v.page);
  await v.page.getByRole("button", { name: "Account" }).click();
  await v.page.getByTestId("open-settings").click();
  await v.page.getByTestId("settings").waitFor();
  const blockedRow = await until(() => v.page.locator('[data-testid="blocked-user"]').innerText().catch(() => ""), 10_000);
  check("Settings lists Ann Lind under Blocked users", /Ann Lind/.test(blockedRow) && /Unblock/.test(blockedRow), blockedRow.replace(/\n/g, " "));
  await v.page.locator('[data-testid="blocked-unblock"]').click();
  const empty = await until(() => v.page.locator('[data-testid="blocked-empty"]').innerText().catch(() => ""), 10_000);
  const left = await rest(`user_blocks?blocker_id=eq.${vic.id}&select=blocked_id`);
  check("Unblock empties the list", empty === "You haven't blocked anyone." && left.length === 0, empty);
  await v.page.keyboard.press("Escape");

  // ── The owner blocks a member ──
  const second = await a.page.evaluate(() => window.__altu.account.library.create("canvas", "Second", null));
  boards.push(second);
  await sent(a.page);
  await a.page.evaluate(async ([id, email]) => window.__altu.account.sharing.api.inviteToNode(id, email, "editor"), [second, vic.email]);
  await v.page.evaluate(() => window.__altu.account.sharing.refresh());
  await v.page.goto(`${BASE}/c/${second}`);
  await v.page.waitForSelector("canvas", { timeout: 15_000 });
  await until(async () => (await rest(`node_members?node_id=eq.${second}&user_id=eq.${vic.id}&opened_at=not.is.null&select=role`)).length === 1, 10_000, 250);
  await a.page.goto(`${BASE}/c/${second}`);
  await a.page.waitForSelector("canvas");
  await a.page.locator('[data-testid="share-button"]').click();
  await a.page.locator('[data-testid="share-dialog"]').waitFor();
  const vicRow = a.page.locator('[data-testid="share-person"]', { hasText: "Vic Viewer" });
  await until(async () => (await vicRow.count()) === 1, 10_000);
  await vicRow.locator('[data-testid="people-block"]').click();
  const confirmBox = a.page.locator('[data-testid="block-confirm"]');
  await confirmBox.waitFor();
  const confirmTitle = await confirmBox.locator("h2").innerText();
  const confirmText = await confirmBox.innerText();
  check(
    "Block asks first: “Block Vic Viewer?”",
    confirmTitle === "Block Vic Viewer?" && confirmText.includes("You won't get their invitations, boards they own leave your Shared with me, and they are removed from boards you own. They aren't told."),
    confirmTitle
  );
  await a.page.locator('[data-testid="block-confirm-button"]').click();
  const removed = await until(async () => (await rest(`node_members?node_id=eq.${second}&user_id=eq.${vic.id}&select=role`)).length === 0, 10_000, 250);
  const listGone = await until(async () => (await vicRow.count()) === 0, 10_000);
  check("an owner blocking a member removes them from the board", Boolean(removed) && Boolean(listGone));

  check("no page errors", errors.length === 0, errors.slice(0, 5).join(" / "));
} finally {
  await browser.close().catch(() => {});
  await setConfig({ sharing_enabled: before.sharing_enabled }).catch((error) => console.error("could not restore app_config", error));
  for (const user of [ann, vic]) await user.remove().catch(() => {});
  // The test's reports go too (they outlive the accounts by design).
  if (boards.length) await rest(`abuse_reports?board_id=in.(${boards.join(",")})`, { method: "DELETE" }).catch(() => {});
}

const failed = results.filter((result) => !result.ok);
console.log(`\n${results.length - failed.length}/${results.length} passed`);
process.exit(failed.length ? 1 : 0);
