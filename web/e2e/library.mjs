// SPDX-License-Identifier: AGPL-3.0-or-later

// Library checks: selecting several boards and folders, moving and deleting
// them together, Undo, and dragging many at once (rebuild-spec §17.2
// "Selecting several", §15 library keys). The iPad twins are in
// ios/CanvasUITests/LibrarySelectionTwinTests.swift.
import { BASE, launch, newUser, ready, sent, signedInContext, sleep } from "./lib.mjs";

const results = [];
const check = (name, ok, detail = "") => {
  results.push({ name, ok });
  console.log(`${ok ? "PASS" : "FAIL"} ${name}${detail ? " — " + detail : ""}`);
};

const browser = await launch();
const user = await newUser("library");
const context = await signedInContext(browser, user);
const page = await context.newPage();
const errors = [];
page.on("pageerror", (err) => errors.push(String(err)));
page.on("console", (m) => m.type() === "error" && errors.push(m.text()));

const until = async (fn, timeout = 5000) => {
  const end = Date.now() + timeout;
  for (;;) {
    const value = await fn().catch(() => false);
    if (value || Date.now() > end) return value;
    await sleep(100);
  }
};

await page.goto(BASE + "/app");
await ready(page);
// Folders Maths, Physics ⊃ Optics; boards B1…B4 at the top level.
const ids = await page.evaluate(() => {
  const library = window.__altu.account.library;
  const out = {};
  out.Maths = library.create("folder", "Maths", null);
  out.Physics = library.create("folder", "Physics", null);
  out.Optics = library.create("folder", "Optics", out.Physics);
  for (const name of ["B1", "B2", "B3", "B4"]) out[name] = library.create("canvas", name, null);
  return out;
});
await sent(page);
await page.goto(BASE + "/app");
await page.getByRole("link", { name: "B4", exact: true }).waitFor();

const card = (name) => page.locator("li[data-card-id]").filter({ has: page.getByRole("link", { name, exact: true }) });
const count = () => page.getByTestId("selection-count").innerText().catch(() => "");
const selectedNames = () =>
  page.locator("li[data-selected]").evaluateAll((cards) => cards.map((card) => card.querySelector("a").getAttribute("aria-label")));
const parentOf = (name) => page.evaluate((id) => window.__altu.account.library.get(id)?.parentId ?? null, ids[name]);
const server = async (name) => (await user.rest(`/rest/v1/library_nodes?id=eq.${ids[name]}&select=deleted,parent_id`)).json[0];
const isSelecting = async () => (await page.getByTestId("selection-bar").count()) === 1;
/** Select, once the page has settled (a click during a card animation can be lost). */
const startSelecting = async () => {
  await until(async () => {
    if (!(await isSelecting())) await page.getByTestId("select-button").click();
    return isSelecting();
  });
};

// ── Entering selection, tapping cards ──
await startSelecting();
check(
  "Select shows the selection bar with a count, and a check on every card",
  (await isSelecting()) && (await count()) === "0 selected" && (await page.getByTestId("select-check").count()) === 6,
  await count()
);
await card("B1").getByRole("link").click();
await card("B2").getByRole("link").click();
check("tapping cards selects them, and the count follows", (await count()) === "2 selected" && JSON.stringify(await selectedNames()) === '["B1","B2"]');
check("while selecting, tapping a board does not open it", new URL(page.url()).pathname === "/app");
await card("B1").getByRole("link").click();
check("tapping a selected card deselects it", (await count()) === "1 selected" && JSON.stringify(await selectedNames()) === '["B2"]');
await page.getByTestId("selection-all").click();
check("Select all selects everything on the page, and the button becomes Deselect all", (await count()) === "6 selected" && (await page.getByTestId("selection-all").innerText()) === "Deselect all");
await page.getByTestId("selection-all").click();
check("Deselect all clears the selection and stays in selection mode", (await count()) === "0 selected" && (await isSelecting()));
await page.getByTestId("selection-done").click();
check("Done ends selecting: no bar, no checks", !(await isSelecting()) && (await page.getByTestId("select-check").count()) === 0);

// ── Keys and the mouse ──
await card("B1").getByRole("link").click({ modifiers: ["ControlOrMeta"] });
check("⌘/Ctrl-click selects a card without opening it", (await isSelecting()) && (await count()) === "1 selected" && new URL(page.url()).pathname === "/app");
await card("B3").getByRole("link").click({ modifiers: ["Shift"] });
check("Shift-click selects the range from the last card clicked", JSON.stringify(await selectedNames()) === '["B1","B2","B3"]', JSON.stringify(await selectedNames()));
await page.keyboard.press("Escape");
check("Escape ends selecting", !(await isSelecting()));
await page.keyboard.press("ControlOrMeta+a");
check("⌘/Ctrl-A selects everything on the page", (await count()) === "6 selected");
await page.keyboard.press("Escape");
{
  const box = await card("B4").boundingBox();
  const main = await page.locator("main").boundingBox();
  await page.mouse.move(Math.min(box.x + box.width + 60, main.x + main.width - 10), box.y + box.height + 40);
  await page.mouse.down();
  await page.mouse.move(box.x + box.width / 2, box.y + box.height / 2, { steps: 8 });
  const drawn = await page.getByTestId("marquee").count();
  await page.mouse.up();
  check("a rubber band dragged on empty space selects the cards it touches", drawn === 1 && JSON.stringify(await selectedNames()) === '["B4"]', JSON.stringify(await selectedNames()));
}
await page.getByTestId("selection-done").click();

// ── Move to… ──
await startSelecting();
await card("B1").getByRole("link").click();
await card("B2").getByRole("link").click();
await page.getByTestId("selection-move").click();
const dialog = page.getByRole("dialog");
check("Move to… names how many items move", (await dialog.getByRole("heading").innerText()) === "Move 2 items");
const targets = await dialog.getByTestId("move-target").allInnerTexts();
check(
  "the folder picker offers the top level (here already: disabled), every folder, and New folder…",
  JSON.stringify(targets.map((text) => text.trim())) === '["Boards (top level)","Maths","Physics","Physics / Optics"]' &&
    (await dialog.getByTestId("move-target").first().isDisabled()) &&
    (await dialog.getByTestId("move-new-folder").count()) === 1,
  JSON.stringify(targets)
);
await dialog.getByRole("button", { name: "Physics", exact: true }).click();
await until(async () => (await parentOf("B1")) === ids.Physics && (await parentOf("B2")) === ids.Physics);
check("the selected boards move into the folder together", (await parentOf("B1")) === ids.Physics && (await parentOf("B2")) === ids.Physics);
check("…selecting ends, and the folder's count shows what is in it now", !(await isSelecting()) && (await card("Physics").getByTestId("folder-count").innerText()) === "3");
await sent(page);
check("…and the move reaches the server", (await server("B1")).parent_id === ids.Physics && (await server("B2")).parent_id === ids.Physics);

await startSelecting();
await card("Physics").getByRole("link").click();
await page.getByTestId("selection-move").click();
const folderTargets = (await dialog.getByTestId("move-target").allInnerTexts()).map((text) => text.trim());
check("a folder is never offered as a place for itself or a folder inside it", !folderTargets.includes("Physics") && !folderTargets.includes("Physics / Optics") && folderTargets.includes("Maths"), JSON.stringify(folderTargets));
await dialog.getByRole("button", { name: "Cancel" }).click();
// Still selecting, with Physics: add B3.
await card("B3").getByRole("link").click();
await page.getByTestId("selection-move").click();
await dialog.getByTestId("move-new-folder").click();
await page.getByLabel("Name").fill("Lab");
await page.keyboard.press("Enter");
await card("Lab").waitFor();
var lab = await page.evaluate(() => window.__altu.account.library.getItems().find((item) => item.name === "Lab")?.id);
check("New folder… makes a folder here, moves the items into it and names it", (await parentOf("B3")) === lab && (await parentOf("Physics")) === lab);

// ── Delete, Undo ──
await startSelecting();
await card("Maths").getByRole("link").click();
await card("B4").getByRole("link").click();
await page.getByTestId("selection-delete").click();
check("Delete asks once for the whole selection", (await dialog.getByRole("heading").innerText()) === "Move 2 items to Recently deleted?");
await page.getByTestId("delete-many-confirm").click();
await until(async () => (await card("B4").count()) === 0);
check("…and they move to Recently deleted together", (await card("Maths").count()) === 0 && (await card("B4").count()) === 0 && (await page.locator('[data-testid="open-trash"]').innerText()).includes("2"));
check("an Undo toast says what was deleted", (await page.getByTestId("undo-toast").innerText()).includes("2 items moved to Recently deleted"));
await sent(page);
check("the delete reaches the server", (await server("Maths")).deleted === true && (await server("B4")).deleted === true);
await page.getByTestId("undo-button").click();
await until(async () => (await card("B4").count()) === 1 && (await card("Maths").count()) === 1);
check("Undo brings back exactly what was deleted", (await card("Maths").count()) === 1 && (await card("B4").count()) === 1 && (await page.locator('[data-testid="open-trash"]').innerText()).trim() === "Recently deleted");
await sent(page);
check("…on the server too", (await server("Maths")).deleted === false && (await server("B4")).deleted === false);

// ── Dragging many ──
await startSelecting();
await card("B4").getByRole("link").click();
await card("Lab").getByRole("link").click();
await card("B4").dragTo(card("Maths"));
await until(async () => (await parentOf("B4")) === ids.Maths);
check("dragging one selected card carries the whole selection into the folder", (await parentOf("B4")) === ids.Maths && (await page.evaluate((id) => window.__altu.account.library.get(id)?.parentId, lab)) === ids.Maths, `${await parentOf("B4")} ${await parentOf("Lab")} ${ids.Maths}`);
check("…and selecting ends", !(await isSelecting()));

await page.getByRole("link", { name: "Maths", exact: true }).click();
await card("Lab").waitFor();
await card("Lab").dragTo(card("Lab"), { targetPosition: { x: 30, y: 30 } });
await sleep(100);
const refused = await page.getByTestId("undo-toast").innerText().catch(() => "");
check("a folder dropped on itself is refused with a gentle shake, and nothing moves", refused === "A folder can't go into itself." && (await page.evaluate((id) => window.__altu.account.library.get(id)?.parentId, lab)) === ids.Maths, refused);

// A pile held over a folder opens it; it can then be dropped in a folder inside.
await page.getByRole("link", { name: "Lab", exact: true }).click();
await card("B3").waitFor();
await card("B3").dragTo(page.getByRole("navigation", { name: "Folders" }).getByRole("link", { name: "Boards", exact: true }));
await until(async () => (await parentOf("B3")) === null);
check("dropping on a breadcrumb moves there", (await parentOf("B3")) === null);
await page.getByRole("link", { name: "Boards", exact: true }).click();
await card("B3").waitFor();
{
  const from = await card("B3").boundingBox();
  await page.mouse.move(from.x + from.width / 2, from.y + 40);
  await page.mouse.down();
  const maths = await card("Maths").boundingBox();
  await page.mouse.move(maths.x + maths.width / 2, maths.y + 40, { steps: 10 });
  await sleep(1100);
  const opened = new URL(page.url()).searchParams.get("folder");
  const inner = await card("Lab").boundingBox().catch(() => null);
  if (inner) {
    await page.mouse.move(inner.x + inner.width / 2, inner.y + 40, { steps: 10 });
    await sleep(150);
  }
  await page.mouse.up();
  await until(async () => (await parentOf("B3")) === lab);
  check("a dragged card held over a folder opens it, to drop into a folder inside", opened === ids.Maths && (await parentOf("B3")) === lab, `${opened} ${await parentOf("B3")}`);
}

await page.getByRole("link", { name: "Boards", exact: true }).first().click();
await card("Maths").waitFor();
await card("Maths").dragTo(page.getByTestId("open-trash"));
await until(async () => (await card("Maths").count()) === 0);
check("dropping on Recently deleted deletes, with Undo", (await card("Maths").count()) === 0 && (await page.getByTestId("undo-button").count()) === 1);
await page.getByTestId("undo-button").click();
await until(async () => (await card("Maths").count()) === 1);
check("…and Undo brings the folder back with what was in it", (await card("Maths").count()) === 1 && (await parentOf("B4")) === ids.Maths);

// ── Swedish ──
await page.evaluate(() => localStorage.setItem("altu-draw.lang", "sv"));
await page.goto(BASE + "/app");
await card("Maths").waitFor();
// The header and the account panel, whose Sign out… asks first (Avbryt keeps you signed in).
const header =
  (await page.getByRole("button", { name: "Ny mapp", exact: true }).count()) === 1 &&
  (await page.getByRole("button", { name: "Ny tavla", exact: true }).count()) === 1;
await page.getByRole("button", { name: "Konto", exact: true }).click();
await page.getByRole("button", { name: "Logga ut…", exact: true }).click();
const asked = await until(async () => (await page.getByRole("button", { name: "Logga ut", exact: true }).count()) === 1);
const cancel = page.getByRole("button", { name: "Avbryt", exact: true });
const accountPanel = asked && (await cancel.count()) === 1;
if (accountPanel) await cancel.click();
await page.keyboard.press("Escape");
await startSelecting();
await page.getByTestId("selection-all").click();
const onPage = await page.locator("li[data-card-id]").count();
check(
  "in Swedish: Välj, the count, Avmarkera alla, Flytta till…, Radera, Klar, Ny mapp, and Logga ut… / Avbryt in the account panel",
  header &&
    accountPanel &&
    (await page.getByTestId("select-button").count()) === 0 &&
    (await count()) === `${onPage} markerade` &&
    (await page.getByTestId("selection-all").innerText()) === "Avmarkera alla" &&
    (await page.getByTestId("selection-move").innerText()) === "Flytta till…" &&
    (await page.getByTestId("selection-delete").innerText()) === "Radera" &&
    (await page.getByTestId("selection-done").innerText()) === "Klar",
  await count()
);
await page.evaluate(() => localStorage.removeItem("altu-draw.lang"));

check("no console errors", errors.length === 0, errors.slice(0, 3).join(" | "));

await browser.close();
await user.remove();
const failed = results.filter((result) => !result.ok);
console.log(`\n${results.length - failed.length}/${results.length} passed`);
process.exit(failed.length ? 1 : 0);
