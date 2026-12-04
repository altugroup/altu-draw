// SPDX-License-Identifier: AGPL-3.0-or-later

// Stage 3 checks: toolbar order, names, icons and tooltips; visual tokens;
// shortcut hints; the ⋯ menu; clear-board confirmation; notices; Escape
// with a menu open; palm guard on sliders; outside pointerdown; viewport
// clamping; page metadata; defaults; keyboard; LaTeX shown size; leaving
// the canvas saves at once.
import { BASE, launch, newUser, ready, signedInContext, sleep } from "./lib.mjs";

const results = [];
const check = (name, ok, detail = "") => {
  results.push({ name, ok });
  console.log(`${ok ? "PASS" : "FAIL"} ${name}${detail ? " — " + detail : ""}`);
};

const browser = await launch();
const user = await newUser("stage3");
const context = await signedInContext(browser, user);
const page = await context.newPage();
const errors = [];
page.on("pageerror", (err) => errors.push(String(err)));
page.on("console", (m) => m.type() === "error" && errors.push(m.text()));
const cdp = await context.newCDPSession(page);

await page.goto(BASE + "/app");
await page.getByRole("button", { name: "New board" }).first().click();
await page.waitForURL(/\/c\//);
await page.waitForSelector("canvas");
await sleep(600);
const canvasId = decodeURIComponent(page.url().split("/c/")[1]);

const readBoard = async (id = canvasId) => {
  await sleep(700);
  return page.evaluate(async (id) => (await window.__altu.account.boards.stored(id)) ?? { images: [], strokes: [], texts: [] }, id);
};
async function drag(points) {
  const [first, ...rest] = points;
  await page.mouse.move(first[0], first[1]);
  await page.mouse.down();
  for (const [x, y] of rest) await page.mouse.move(x, y, { steps: 3 });
  await page.mouse.up();
}
const css = (selector, props) =>
  page.evaluate(
    ({ selector, props }) => {
      const el = typeof selector === "string" ? document.querySelector(selector) : null;
      if (!el) return null;
      const s = getComputedStyle(el);
      const r = el.getBoundingClientRect();
      return { ...Object.fromEntries(props.map((p) => [p, s.getPropertyValue(p)])), h: r.height, w: r.width, x: r.x, y: r.y };
    },
    { selector, props }
  );
const pressed = (name) => page.getByRole("button", { name, exact: true }).getAttribute("aria-pressed");

// ── §1 page metadata ──
const meta = await page.evaluate(() => ({
  colorScheme: document.querySelector('meta[name="color-scheme"]')?.content,
  description: document.querySelector('meta[name="description"]')?.content,
  robots: document.querySelector('meta[name="robots"]')?.content,
  viewport: document.querySelector('meta[name="viewport"]')?.content,
  rootScheme: getComputedStyle(document.documentElement).colorScheme,
  font: getComputedStyle(document.body).fontFamily,
  smoothing: getComputedStyle(document.body).webkitFontSmoothing,
}));
check("description “An infinite whiteboard.”", meta.description === "An infinite whiteboard.", meta.description);
check("robots noindex, nofollow", /noindex/.test(meta.robots) && /nofollow/.test(meta.robots), meta.robots);
check("viewport-fit=cover without user-scalable/maximum-scale", /viewport-fit=cover/.test(meta.viewport) && !/user-scalable|maximum-scale/.test(meta.viewport), meta.viewport);
check("light colour scheme declared", meta.colorScheme === "light" && meta.rootScheme === "light", `${meta.colorScheme}/${meta.rootScheme}`);
check("Hanken Grotesk, then system-ui, sans-serif; antialiased", /Hanken/.test(meta.font) && /system-ui, sans-serif$/.test(meta.font) && meta.smoothing === "antialiased", meta.font);
check("tab title is “{name} · Canvas”", / · Altu Draw$/.test(await page.title()), await page.title());
const rootBg = await page.evaluate(() => getComputedStyle(document.querySelector("canvas").parentElement.parentElement).backgroundColor);
check("board background black", rootBg === "rgb(0, 0, 0)", rootBg);

// ── §20 defaults ──
check("default tool Draw with Pen", (await pressed("Pen")) === "true" && (await pressed("Select")) === "false");
check("default shape Freehand", (await page.getByRole("button", { name: "Shape" }).getAttribute("title")) === "Shape: Freehand");
check("default colour white", (await pressed("Use #ffffff")) === "true");
check("hints off by default", (await page.locator("kbd").count()) === 0);
await page.getByRole("button", { name: "More tools" }).click();
check("default size 1.5", (await page.getByRole("slider", { name: "Brush size" }).inputValue()) === "1.5");
check("default opacity 100%", (await page.getByRole("slider", { name: "Brush opacity" }).inputValue()) === "100");
check("default zoom 100%", (await page.getByRole("dialog", { name: "More tools" }).innerText()).includes("100%"));
check("grid and LaTeX on by default", (await pressed("Grid")) === "true" && (await pressed("LaTeX")) === "true");
check("Pencil only off by default", (await pressed("Pencil only")) === "false");
await page.keyboard.press("Escape");

// ── §14.2 order, names, icons, tooltips ──
const order = await page.evaluate(() => {
  const bar = document.querySelector('[role="toolbar"]');
  const out = [];
  for (const el of bar.children) {
    if (el.getAttribute("aria-hidden") === "true") out.push("|");
    else if (el.getAttribute("role") === "group") {
      out.push(`[${el.getAttribute("aria-label")}: ${[...el.children].map((c) => c.getAttribute("aria-label")).join(", ")}]`);
    } else out.push(el.getAttribute("aria-label"));
  }
  return out.join(" ");
});
const expectedOrder =
  "All boards | Undo Redo | [Tools: Select, Pen, Highlighter, Stroke eraser, Fill, Text] Shape " +
  "[Quick colours: Use #ffffff, Use #333B61, Use #e4572e, Use #2563eb, Use #2e7d32, Use #f5c542] " +
  "More colours Stickers Account More tools";
check("toolbar controls in spec order", order === expectedOrder, order);
check("All boards is a link", (await page.getByRole("link", { name: "All boards" }).count()) === 1);
const icons = await page.evaluate(() => {
  const icon = (name) => {
    const el = document.querySelector(`[role="toolbar"] [aria-label="${name}"] svg`);
    return el ? `${[...el.classList].find((c) => c.startsWith("lucide-")) ?? "custom"}@${el.getAttribute("width")}/${el.getAttribute("stroke-width")}` : null;
  };
  return Object.fromEntries(
    ["All boards", "Undo", "Redo", "Select", "Pen", "Highlighter", "Stroke eraser", "Fill", "Text", "More colours", "Stickers", "Account", "More tools"].map((n) => [n, icon(n)])
  );
});
const expectIcons = {
  "All boards": "lucide-layout-grid@18/2.6",
  Undo: "lucide-undo@18/2.6",
  Redo: "lucide-redo@18/2.6",
  Select: "lucide-mouse-pointer-2@14/2.6",
  Pen: "lucide-pen@14/2.6",
  Highlighter: "lucide-highlighter@14/2.6",
  "Stroke eraser": "lucide-eraser@14/2.6",
  Fill: "lucide-paint-bucket@14/2.6",
  Text: "lucide-type@14/2.6",
  "More colours": "lucide-palette@18/2.6",
  Stickers: "lucide-sticker@18/2.6",
  Account: "lucide-circle-user@18/2.6",
  "More tools": "lucide-ellipsis@18/2.6",
};
const badIcons = Object.entries(expectIcons).filter(([n, v]) => icons[n] !== v);
check("toolbar icons, sizes and stroke widths", badIcons.length === 0, JSON.stringify(badIcons.map(([n]) => [n, icons[n]])));
const titles = await page.evaluate(() =>
  Object.fromEntries(["All boards", "Undo", "Redo", "Select", "Fill"].map((n) => [n, document.querySelector(`[role="toolbar"] [aria-label="${n}"]`).title]))
);
check("tooltips: All boards, Undo, Redo", titles["All boards"] === "All boards" && titles.Undo === "Undo" && titles.Redo === "Redo");
check("Select tooltip", titles.Select === "Select — drag an area, then move or resize it");
check("Fill tooltip", titles.Fill === "Fill — tap inside a closed shape to colour it in");
check("Undo and Redo disabled with nothing to undo", (await page.getByRole("button", { name: "Undo" }).isDisabled()) && (await page.getByRole("button", { name: "Redo" }).isDisabled()));
check("Delete hidden with nothing active", (await page.getByRole("button", { name: "Delete", exact: true }).count()) === 0);
check("the shape trigger shows a chevron (12 px, stroke 3)", await page.evaluate(() => {
  const c = document.querySelector('[aria-label="Shape"] .lucide-chevron-down');
  return c && c.getAttribute("width") === "12" && c.getAttribute("stroke-width") === "3";
}));

// ── §14.1 / §14.3 visual tokens ──
const bar = await css('[role="toolbar"]', ["background-color", "border-top-color", "border-top-width", "border-top-left-radius", "padding-top", "column-gap", "box-shadow", "flex-wrap", "overflow-x", "color"]);
check("toolbar look (#0e1020, 1 px #2a2f45, 12 px radius, 5 px padding, 2 px gap)",
  bar["background-color"] === "rgb(14, 16, 32)" && bar["border-top-color"] === "rgb(42, 47, 69)" && bar["border-top-width"] === "1px" &&
  bar["border-top-left-radius"] === "12px" && bar["padding-top"] === "5px" && bar["column-gap"] === "2px" && bar.color === "rgb(195, 200, 218)",
  JSON.stringify(bar));
check("toolbar shadow 0 12 32 black 60%", bar["box-shadow"] === "rgba(0, 0, 0, 0.6) 0px 12px 32px 0px", bar["box-shadow"]);
check("toolbar never wraps and scrolls sideways", bar["flex-wrap"] === "nowrap" && bar["overflow-x"] === "auto");
check("toolbar centred, 12 px from the top", Math.abs(bar.x + bar.w / 2 - 600) < 1 && Math.abs(bar.y - 12) < 1, `${bar.x}, ${bar.y}`);
const iconBtn = await css('[aria-label="Undo"]', ["border-top-left-radius", "opacity", "cursor"]);
check("icon button 34 × 34, 8 px radius; disabled 38% + not-allowed", iconBtn.w === 34 && iconBtn.h === 34 && iconBtn["border-top-left-radius"] === "8px" && iconBtn.opacity === "0.38" && iconBtn.cursor === "not-allowed", JSON.stringify(iconBtn));
const toolBtn = await css('[aria-label="Pen"]', ["background-color", "color", "padding-left", "font-weight", "min-height"]);
check("active tool #2b44b7 with white, 11 px padding, weight 600, 34 px", toolBtn["background-color"] === "rgb(43, 68, 183)" && toolBtn.color === "rgb(255, 255, 255)" && toolBtn["padding-left"] === "11px" && toolBtn["font-weight"] === "600" && toolBtn.h === 34, JSON.stringify(toolBtn));
const divider = await css('[role="toolbar"] > [aria-hidden="true"]', ["background-color", "margin-left", "margin-right"]);
check("divider 1 × 22, #2a2f45, 4 px margins", divider.w === 1 && divider.h === 22 && divider["background-color"] === "rgb(42, 47, 69)" && divider["margin-left"] === "4px", JSON.stringify(divider));
const sw = await css('[aria-label="Use #ffffff"]', ["border-top-width", "border-top-color", "box-shadow"]);
check("quick swatch 20 px, 2 px #0e1020 border, active ring + halo", sw.w === 20 && sw["border-top-width"] === "2px" && sw["border-top-color"] === "rgb(14, 16, 32)" && /rgb\(43, 68, 183\) 0px 0px 0px 2px/.test(sw["box-shadow"]) && /rgba\(43, 68, 183, 0.35\) 0px 0px 0px 4px/.test(sw["box-shadow"]), JSON.stringify(sw));
const sw2 = await css('[aria-label="Use #333B61"]', ["box-shadow"]);
check("inactive swatch has a 1 px #2a2f45 ring", sw2["box-shadow"] === "rgb(42, 47, 69) 0px 0px 0px 1px", sw2["box-shadow"]);
const trig = await css('[aria-label="Shape"]', ["padding-left", "column-gap", "font-size", "font-weight", "border-top-left-radius"]);
check("dropdown trigger: 34 px, 9 px padding, 4 px gap, 0.82 rem, weight 600", trig.h >= 34 && trig["padding-left"] === "9px" && trig["column-gap"] === "4px" && trig["font-size"] === "13.12px" && trig["font-weight"] === "600", JSON.stringify(trig));
const trans = await css('[aria-label="Undo"]', ["transition-duration", "transition-property"]);
check("180 ms transitions on background, colour, transform, shadow", /background-color/.test(trans["transition-property"]) && /transform/.test(trans["transition-property"]) && /box-shadow/.test(trans["transition-property"]) && trans["transition-duration"].split(", ").every((d) => d === "0.18s"), JSON.stringify(trans));

// Hover: colours and 1 px lift (fine pointer).
await page.getByRole("button", { name: "Stickers" }).hover();
await sleep(300);
const hov = await css('[aria-label="Stickers"]', ["background-color", "color", "transform"]);
check("hover #1a1f3a / #eceef7 and 1 px lift", hov["background-color"] === "rgb(26, 31, 58)" && hov.color === "rgb(236, 238, 247)" && hov.transform === "matrix(1, 0, 0, 1, 0, -1)", JSON.stringify(hov));
await page.mouse.move(600, 600);

// Focus ring.
await page.getByRole("button", { name: "Stickers" }).focus();
await page.keyboard.press("Shift+Tab");
await page.keyboard.press("Tab");
const ring = await page.evaluate(() => {
  const s = getComputedStyle(document.activeElement);
  return `${document.activeElement.getAttribute("aria-label")} ${s.outlineStyle} ${s.outlineWidth} ${s.outlineColor} ${s.outlineOffset}`;
});
check("keyboard focus ring 2 px #7f92e8, 1 px offset", ring === "Stickers solid 2px rgb(127, 146, 232) 1px", ring);
await page.evaluate(() => document.activeElement.blur());

// Reduced motion.
await page.emulateMedia({ reducedMotion: "reduce" });
const rm = await css('[aria-label="Undo"]', ["transition-duration"]);
check("no transitions with reduced motion", rm["transition-duration"].split(", ").every((d) => d === "0s"), rm["transition-duration"]);
await page.emulateMedia({ reducedMotion: "no-preference" });

// ── §14.7 shortcut hints ──
await page.keyboard.press("?");
const caps = await page.evaluate(() =>
  [...document.querySelectorAll('[role="group"][aria-label="Tools"] button')].map((b) => b.querySelector("kbd")?.textContent).join("")
);
check("? shows a key cap after each tool", caps === "VPHXKT", caps);
check("shape trigger shows its key instead of the chevron", await page.evaluate(() => {
  const t = document.querySelector('[aria-label="Shape"]');
  return t.querySelector("kbd")?.textContent === "F" && !t.querySelector(".lucide-chevron-down");
}));
const capLook = await css('[role="group"][aria-label="Tools"] [aria-label="Select"] kbd', ["min-width", "padding-top", "padding-left", "border-top-color", "border-top-left-radius", "background-color", "font-weight", "font-size", "text-transform"]);
check("key cap look", capLook["min-width"] === "20px" && capLook["padding-top"] === "2px" && capLook["padding-left"] === "5px" && capLook["border-top-color"] === "rgb(42, 47, 69)" && capLook["border-top-left-radius"] === "4px" && capLook["background-color"] === "rgb(26, 31, 58)" && capLook["font-weight"] === "800" && capLook["font-size"] === "10.88px" && capLook["text-transform"] === "uppercase", JSON.stringify(capLook));
const activeCap = await css('[aria-label="Pen"] kbd', ["border-top-color", "background-color"]);
check("key cap on the active tool: white border 26%, white 16%", activeCap["border-top-color"] === "rgba(255, 255, 255, 0.26)" && activeCap["background-color"] === "rgba(255, 255, 255, 0.16)", JSON.stringify(activeCap));
await page.getByRole("button", { name: "Shape" }).click();
const optionKeys = await page.evaluate(() => [...document.querySelectorAll('[role="option"]')].map((o) => o.innerText.replace(/\s+/g, " ").trim()));
check("shape options in order with their keys", optionKeys.join(" | ") === "Freehand F | Line L | Square S | Circle C | Triangle G | Right Triangle R", optionKeys.join(" | "));
const listbox = await page.evaluate(() => {
  const lb = document.querySelector('[role="listbox"]');
  const trigger = document.querySelector('[aria-label="Shape"]');
  const tr = trigger.getBoundingClientRect();
  const r = lb.getBoundingClientRect();
  const sel = lb.querySelector('[aria-selected="true"]');
  const opt = getComputedStyle(lb.querySelector('[role="option"]:not([aria-selected="true"])'));
  const s = getComputedStyle(lb);
  return {
    below: r.top - tr.bottom,
    labelled: lb.getAttribute("aria-labelledby") === trigger.id,
    expanded: trigger.getAttribute("aria-expanded"),
    selected: sel?.innerText.split("\n")[0],
    selectedBg: getComputedStyle(sel).backgroundColor,
    selectedWeight: getComputedStyle(sel).fontWeight,
    optPadding: `${opt.paddingTop} ${opt.paddingLeft}`,
    optRadius: opt.borderTopLeftRadius,
    optWeight: opt.fontWeight,
    optGap: opt.columnGap,
    optTransition: opt.transitionDuration,
    panel: `${s.backgroundColor} ${s.borderTopColor} ${s.borderTopLeftRadius} ${s.paddingTop} ${s.minWidth} ${s.rowGap} ${s.position}`,
    inBody: lb.parentElement === document.body,
  };
});
check("dropdown is a listbox labelled by its trigger, marked expanded", listbox.labelled && listbox.expanded === "true");
check("dropdown sits 6 px below the trigger, portalled to body, fixed", Math.abs(listbox.below - 6) < 0.6 && listbox.inBody && /fixed$/.test(listbox.panel), String(listbox.below));
check("current option selected, #2b44b7, weight 600", listbox.selected === "Freehand" && listbox.selectedBg === "rgb(43, 68, 183)" && listbox.selectedWeight === "600");
check("option rows 8 × 12 padding, 6 px radius, 500, 8 px gap, 120 ms", listbox.optPadding === "8px 12px" && listbox.optRadius === "6px" && listbox.optWeight === "500" && listbox.optGap === "8px" && listbox.optTransition.startsWith("0.12s"), JSON.stringify(listbox));
check("panel look (#0e1020, #2a2f45, 12 px, 6 px padding, min 160, 2 px gap)", listbox.panel === "rgb(14, 16, 32) rgb(42, 47, 69) 12px 6px 160px 2px fixed", listbox.panel);
await page.getByRole("option", { name: /Line/ }).click();
check("choosing an option closes it and focuses the trigger", (await page.getByRole("listbox").count()) === 0 && (await page.evaluate(() => document.activeElement?.getAttribute("aria-label"))) === "Shape");
check("choosing a shape switches to Draw", (await pressed("Pen")) === "true" && (await page.getByRole("button", { name: "Shape" }).getAttribute("title")) === "Shape: Line");
await page.keyboard.press("f");

// ── §14.4 the ⋯ menu ──
await page.getByRole("button", { name: "More tools" }).click();
const dialog = page.getByRole("dialog", { name: "More tools" });
check("⋯ opens a dialog named after the trigger", (await dialog.count()) === 1);
const tiles = await page.evaluate(() =>
  [...document.querySelectorAll('[role="dialog"] button')].map((b) => `${b.innerText.replace(/\s+/g, " ").trim()}:${[...b.querySelector("svg").classList].filter((c) => c.startsWith("lucide-")).join("+")}`)
);
const tileIcons = ["locate-fixed", "grid-3x3", "wallpaper", "sigma", "pencil-line", "keyboard", "trash-2"];
check("tiles in order with their icons", tiles.map((t) => t.split(":")[0]).join(" | ") === "Back to start O | Grid | Background | LaTeX | Pencil only | Shortcuts | Clear board" && tiles.every((t, i) => t.split(":")[1].split("+").includes("lucide-" + tileIcons[i])), tiles.join(" | "));
check("Size row shows the ⌥ scroll hint", (await dialog.textContent()).includes("⌥ scroll"));
const sliders = await page.evaluate(() => [...document.querySelectorAll('[role="dialog"] input[type="range"]')].map((i) => i.getAttribute("aria-label")).join(", "));
check("sliders Size, Opacity, Zoom named Brush size / Brush opacity / Board zoom", sliders === "Brush size, Brush opacity, Board zoom", sliders);
const panelLook = await css('[role="dialog"]', ["padding-top", "row-gap"]);
check("menu panel 300 px wide, 8 px padding, 4 px gap", panelLook.w === 300 && panelLook["padding-top"] === "8px" && panelLook["row-gap"] === "4px", JSON.stringify(panelLook));
const row = await css('[role="dialog"] label', ["border-top-color", "border-top-left-radius", "padding-top", "padding-left", "font-size", "font-weight", "color"]);
check("slider row look", row["border-top-color"] === "rgb(42, 47, 69)" && row["border-top-left-radius"] === "8px" && row.h >= 32 && row["padding-top"] === "2px" && row["padding-left"] === "10px" && row["font-size"] === "11.84px" && row["font-weight"] === "600" && row.color === "rgb(236, 238, 247)", JSON.stringify(row));
const rowParts = await page.evaluate(() => {
  const l = document.querySelector('[role="dialog"] label');
  const [label, , value] = l.children;
  const range = l.querySelector("input");
  return { labelOpacity: getComputedStyle(label).opacity, labelW: getComputedStyle(label).width, valueW: getComputedStyle(value).width, valueAlign: getComputedStyle(value).textAlign, nums: getComputedStyle(value).fontVariantNumeric, accent: getComputedStyle(range).accentColor };
});
check("label 4.4 em at 70%, value 44 px centred tabular, accent #2b44b7", rowParts.labelOpacity === "0.7" && Math.abs(parseFloat(rowParts.labelW) - 4.4 * 11.84) < 0.1 && rowParts.valueW === "44px" && rowParts.valueAlign === "center" && rowParts.nums === "tabular-nums" && rowParts.accent === "rgb(43, 68, 183)", JSON.stringify(rowParts));
const tileLook = await css('[role="dialog"] button', ["background-color", "padding-top", "padding-left", "border-top-left-radius", "font-size", "font-weight"]);
check("tile look (60 px, 8 × 4, 8 px, #151a30, 0.72 rem, 600)", tileLook.h >= 60 && tileLook["background-color"] === "rgb(21, 26, 48)" && tileLook["padding-top"] === "8px" && tileLook["padding-left"] === "4px" && tileLook["border-top-left-radius"] === "8px" && tileLook["font-size"] === "11.52px" && tileLook["font-weight"] === "600", JSON.stringify(tileLook));
check("tiles: 3 columns, 4 px gap", await page.evaluate(() => {
  const g = getComputedStyle(document.querySelector('[role="dialog"] button').parentElement);
  return g.gridTemplateColumns.split(" ").length === 3 && g.columnGap === "4px" && g.rowGap === "4px";
}));
check("LaTeX tooltip", (await page.getByRole("button", { name: "LaTeX" }).getAttribute("title")) === "Show LaTeX as formulas");
check("Pencil only tooltip", (await page.getByRole("button", { name: "Pencil only" }).getAttribute("title")) === "Only an Apple Pencil draws — one finger pans the board, two fingers zoom");
const toggledOn = await css('[aria-label="Grid"], [role="dialog"] button[aria-pressed="true"]', ["background-color", "color"]);
check("toggle-on tile #2b44b7 / white", toggledOn["background-color"] === "rgb(43, 68, 183)" && toggledOn.color === "rgb(255, 255, 255)", JSON.stringify(toggledOn));
await page.getByRole("button", { name: "Clear board" }).hover();
await sleep(300);
const danger = await page.evaluate(() => {
  const b = [...document.querySelectorAll('[role="dialog"] button')].find((x) => x.innerText.includes("Clear board"));
  const s = getComputedStyle(b);
  return `${s.backgroundColor} ${s.color}`;
});
check("Clear board hover: rgba(224,82,82,0.16) / #f3a6a6", danger === "rgba(224, 82, 82, 0.16) rgb(243, 166, 166)", danger);
await page.getByRole("slider", { name: "Board zoom" }).focus();
for (let i = 0; i < 30; i++) await page.keyboard.press("ArrowRight");
await page.getByRole("button", { name: "Back to start O" }).click();
check("Back to start resets the zoom and keeps the menu open", (await dialog.count()) === 1 && (await dialog.innerText()).includes("100%"));
await page.getByRole("button", { name: "Grid" }).click();
check("Grid tile toggles the grid", (await pressed("Grid")) === "false");
await page.getByRole("button", { name: "Grid" }).click();
await page.getByRole("button", { name: "Shortcuts" }).click();
check("Shortcuts closes the menu and toggles hints off", (await dialog.count()) === 0 && (await page.locator("kbd").count()) === 0);

// ── Clear board confirmation ──
await drag([[300, 400], [400, 450]]);
await page.getByRole("button", { name: "More tools" }).click();
await page.getByRole("button", { name: "Clear board" }).click();
check("Clear board closes the menu and asks inline", (await dialog.count()) === 0 && (await page.getByText("Clear the whole board?").count()) === 1);
check("…with Clear and Cancel", (await page.getByRole("button", { name: "Clear", exact: true }).count()) === 1 && (await page.getByRole("button", { name: "Cancel" }).count()) === 1);
await page.getByRole("button", { name: "Cancel" }).click();
let b = await readBoard();
check("Cancel keeps the board", b.strokes.length === 1 && (await page.getByText("Clear the whole board?").count()) === 0);

// ── Escape with a menu open only closes the menu ──
await page.keyboard.press("v");
await drag([[280, 380], [420, 470]]);
check("marquee selected the stroke (Delete shows)", (await page.getByRole("button", { name: "Delete", exact: true }).count()) === 1);
await page.getByRole("button", { name: "More colours" }).click();
await page.keyboard.press("Escape");
check("Escape with a popover open closes it…", (await page.getByRole("dialog").count()) === 0);
check("…and keeps the selection", (await page.locator("[data-selection-frame]").count()) === 1);
check("…and returns focus to the trigger", (await page.evaluate(() => document.activeElement?.getAttribute("aria-label"))) === "More colours");
await page.getByRole("button", { name: "Shape" }).click();
await page.keyboard.press("Escape");
check("Escape with the dropdown open keeps the selection", (await page.locator("[data-selection-frame]").count()) === 1);
await page.keyboard.press("Escape");
check("a second Escape clears the selection", (await page.locator("[data-selection-frame]").count()) === 0);

// Escape while editing a text box with a menu open.
await page.mouse.move(600, 300);
await page.keyboard.press("t");
await page.keyboard.type("keep editing");
await page.getByRole("button", { name: "More colours" }).click();
await page.keyboard.press("Escape");
check("Escape with a menu open does not stop text editing", (await page.locator("textarea").count()) === 1);
await page.keyboard.press("Escape");
check("the next Escape stops editing", (await page.locator("textarea").count()) === 0);

// ── More colours palette ──
await page.getByRole("button", { name: "More colours" }).click();
const pal = await page.evaluate(() => [...document.querySelectorAll('[role="dialog"] [role="group"][aria-label="Colours"] button')].map((b) => b.getAttribute("aria-label").slice(4)).join(" "));
check("palette: 15 colours in order", pal === "#ffffff #333B61 #FFDE59 #F7B5A6 #00a6a6 #66bfbf #e4572e #ff8a4c #f5c542 #2e7d32 #7ac943 #7b2cbf #d946ef #2563eb #64748b", pal);
await page.getByRole("button", { name: "Use #7b2cbf" }).click();
check("picking a colour keeps the popover open", (await page.getByRole("dialog", { name: "More colours" }).count()) === 1 && (await pressed("Use #7b2cbf")) === "true");
const palLook = await page.evaluate(() => {
  const d = document.querySelector('[role="dialog"]');
  const sw = d.querySelector("button");
  const wrap = sw.parentElement;
  return `${getComputedStyle(d).paddingTop} ${sw.getBoundingClientRect().width} ${getComputedStyle(sw).borderTopWidth} ${getComputedStyle(wrap).columnGap} ${getComputedStyle(wrap).maxWidth} ${getComputedStyle(wrap).flexWrap}`;
});
check("palette look: 12 px padding, 24 px swatches, 3 px border, 5 px gap, 244 px wrap", palLook === "12px 24 3px 5px 244px wrap", palLook);

// Outside pointerdown closes a popover (mouse on the canvas).
await page.mouse.move(700, 600);
await page.mouse.down();
check("outside pointerdown closes the popover at once", (await page.getByRole("dialog").count()) === 0);
await page.mouse.up();
await page.getByRole("button", { name: "Use #ffffff" }).click();

// ── §14.5 sticker drawer ──
await page.getByRole("button", { name: "Stickers" }).click();
const drawer = await page.evaluate(() => {
  const d = document.querySelector('[role="dialog"]');
  const save = d.querySelector("button");
  const s = getComputedStyle(save);
  const empty = [...d.querySelectorAll("p")].find((p) => p.innerText.startsWith("No stickers"));
  return {
    w: d.getBoundingClientRect().width,
    pad: getComputedStyle(d).paddingTop,
    save: `${save.innerText.trim()}|${save.getBoundingClientRect().height}|${s.borderTopLeftRadius}|${s.backgroundColor}|${s.color}|${s.fontSize}|${s.fontWeight}|${save.disabled}|${save.title}`,
    plus: save.querySelector("svg")?.classList.contains("lucide-plus") && save.querySelector("svg").getAttribute("width") === "14",
    empty: empty ? `${getComputedStyle(empty).color} ${getComputedStyle(empty).fontSize}` : null,
  };
});
check("drawer 300 px, 8 px padding", drawer.w === 300 && drawer.pad === "8px", JSON.stringify(drawer));
check("save button disabled look and tooltip without a selection", drawer.save === "Save selection as sticker|34|8px|rgb(21, 26, 48)|rgb(107, 113, 144)|12.48px|600|true|Select part of the board first (V)" && drawer.plus, drawer.save);
check("empty state text in #8a90a8 at 0.74 rem", drawer.empty === "rgb(138, 144, 168) 11.84px", String(drawer.empty));
await page.keyboard.press("Escape");

// ── §14.6 account button and panel ──
await page.waitForFunction(() => window.__altu.account.outbox.state.pending === 0 && !window.__altu.account.boards.unsaved);
const dot = await page.evaluate(() => {
  const el = document.querySelector('[aria-label="Account"] [data-state]');
  const r = el.getBoundingClientRect();
  return `${el.dataset.state} ${r.width} ${getComputedStyle(el).backgroundColor}`;
});
check("account dot: 7 px, green once everything is saved", dot === "saved 7 rgb(62, 207, 142)", dot);
await page.getByRole("button", { name: "Account" }).click();
const accountLook = await page.evaluate(() => {
  const d = document.querySelector('[role="dialog"]');
  const s = getComputedStyle(d);
  const h = getComputedStyle(d.querySelector("p"));
  const out = [...d.querySelectorAll("button")].find((b) => b.innerText.includes("Sign out"));
  const o = getComputedStyle(out);
  const link = d.querySelector("a");
  const l = getComputedStyle(link);
  return {
    panel: `${d.getBoundingClientRect().width} ${s.paddingTop} ${s.rowGap}`,
    heading: `${h.color} ${h.fontSize} ${h.fontWeight}`,
    out: `${out.getBoundingClientRect().height} ${o.paddingLeft} ${o.borderTopLeftRadius} ${o.fontSize} ${o.fontWeight} ${o.backgroundColor}`,
    link: `${link.innerText}|${link.target}|${/^https?:\/\//.test(link.href)}|${l.fontSize} ${l.fontWeight} ${l.textDecorationLine}`,
    status: d.querySelector('[data-testid="save-state"]').innerText,
  };
});
check("account panel: min(300, vw − 32) wide, 14 px padding, 10 px gaps", accountLook.panel === "300 14px 10px", accountLook.panel);
check("account heading #eceef7 0.85 rem 700", accountLook.heading === "rgb(236, 238, 247) 13.6px 700", accountLook.heading);
check("Sign out button 38 px, 14 px, 8 px, 0.85 rem 700, #151a30", accountLook.out === "38 14px 8px 13.6px 700 rgb(21, 26, 48)", accountLook.out);
check("the account panel says everything is saved", accountLook.status === "All changes saved to your account.", accountLook.status);
await page.keyboard.press("Escape");

// ── Palm guard on sliders (spec §4.5, §18.9) ──
await cdp.send("Emulation.setTouchEmulationEnabled", { enabled: true, maxTouchPoints: 5 });
const pen = async (pts) => {
  const base = { button: "left", pointerType: "pen", clickCount: 1 };
  await cdp.send("Input.dispatchMouseEvent", { ...base, type: "mousePressed", x: pts[0][0], y: pts[0][1], buttons: 1 });
  for (const [x, y] of pts.slice(1)) await cdp.send("Input.dispatchMouseEvent", { ...base, type: "mouseMoved", x, y, buttons: 1 });
  const l = pts.at(-1);
  await cdp.send("Input.dispatchMouseEvent", { ...base, type: "mouseReleased", x: l[0], y: l[1], buttons: 0 });
};
const touchDrag = async (from, to, id) => {
  await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: from[0], y: from[1], id }] });
  for (let i = 1; i <= 5; i++) {
    await cdp.send("Input.dispatchTouchEvent", { type: "touchMove", touchPoints: [{ x: from[0] + ((to[0] - from[0]) * i) / 5, y: from[1], id }] });
  }
  await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
};
// The pen writes on the board (arming Pencil-only and its notice), then
// opens the ⋯ menu; a finger lands on a slider within the second.
await pen([[200, 650], [240, 660], [280, 670]]);
const moreBox = await page.getByRole("button", { name: "More tools" }).boundingBox();
await pen([[moreBox.x + 17, moreBox.y + 17]]);
const slider = page.getByRole("slider", { name: "Brush opacity" });
const sb = await slider.boundingBox();
await touchDrag([sb.x + sb.width - 4, sb.y + sb.height / 2], [sb.x + 8, sb.y + sb.height / 2], 31);
await sleep(100);
check("a finger on a slider right after Pencil activity changes nothing", (await slider.inputValue()) === "100", await slider.inputValue());
await sleep(1200);
await touchDrag([sb.x + sb.width - 4, sb.y + sb.height / 2], [sb.x + 8, sb.y + sb.height / 2], 32);
await sleep(100);
const after = await slider.inputValue();
check("…and with no recent Pencil activity it works", after !== "100", after);
await cdp.send("Emulation.setTouchEmulationEnabled", { enabled: false });
await page.keyboard.press("Escape");
// Undo the Pencil-only arming so later checks draw with the mouse as before.
// (Only that setting: clearing all of localStorage would also remove the session.)
await page.evaluate(() => localStorage.removeItem("canvas.pencilOnly"));
await page.getByRole("button", { name: "More tools" }).click();
await page.getByRole("slider", { name: "Brush opacity" }).fill("100");
await page.keyboard.press("Escape");

// ── §19 notices ──
// The Pencil above showed the notice; check its card.
const card = await page.evaluate(() => {
  const el = [...document.querySelectorAll('[role="status"]')].find((x) => x.innerText.includes("Pencil detected"));
  if (!el) return null;
  const r = el.getBoundingClientRect();
  const s = getComputedStyle(el);
  const stack = getComputedStyle(el.parentElement);
  const dismiss = el.querySelector('button[aria-label="Dismiss"]');
  return {
    left: r.left,
    bottom: innerHeight - r.bottom,
    look: `${s.display} ${s.columnGap} ${s.paddingTop} ${s.paddingLeft} ${s.borderTopLeftRadius} ${s.backgroundColor} ${s.borderTopColor} ${s.color} ${s.fontSize} ${s.lineHeight}`,
    shadow: s.boxShadow,
    stack: `${stack.rowGap} ${stack.pointerEvents} ${stack.maxWidth}`,
    dismiss: dismiss ? `${dismiss.innerText} ${getComputedStyle(dismiss).fontSize} ${getComputedStyle(dismiss).opacity}` : null,
  };
});
check("board notice card bottom-left, 14 px in", card && Math.abs(card.left - 14) < 0.6 && Math.abs(card.bottom - 14) < 0.6, JSON.stringify(card));
check("card look", card && card.look === "flex 10px 10px 12px 12px rgba(255, 255, 255, 0.96) rgba(51, 59, 97, 0.14) rgb(51, 59, 97) 12.5px 18.125px", card?.look);
check("card shadow", card && card.shadow === "rgba(51, 59, 97, 0.16) 0px 10px 24px 0px", card?.shadow);
check("stack: 8 px gaps, only cards take clicks, ≤ min(460, width − 28)", card && card.stack.startsWith("8px none") && /min\(460px/.test(card.stack), card?.stack);
check("dismiss × at 15 px, 60%", card && card.dismiss === "× 15px 0.6", card?.dismiss);
// Safe areas: emulate insets via the CSS variables' source is not possible
// in Chromium; check the rule instead.
const safeRule = await page.evaluate(() => {
  for (const sheet of document.styleSheets) {
    try {
      for (const rule of sheet.cssRules) {
        if (rule.selectorText && /notices/.test(rule.selectorText)) return rule.style.left + " | " + rule.style.bottom;
      }
    } catch {}
  }
  return null;
});
check("notice stack offsets include the safe-area insets", safeRule && /safe-left/.test(safeRule) && /safe-bottom/.test(safeRule), String(safeRule));
await page.getByRole("button", { name: "Dismiss" }).first().click();
check("the notice dismisses", (await page.getByText("Pencil detected").count()) === 0);

// ── Viewport clamping (narrow window) ──
await page.setViewportSize({ width: 420, height: 700 });
await sleep(300);
for (const name of ["More tools", "Stickers", "Account", "More colours"]) {
  const trigger = page.getByRole("button", { name, exact: true });
  await trigger.scrollIntoViewIfNeeded();
  await trigger.click();
  await sleep(150);
  const r = await page.getByRole("dialog").boundingBox();
  check(`${name} panel stays inside a 420 px window`, r && r.x >= 7.5 && r.x + r.width <= 420 - 7.5, JSON.stringify(r));
  await page.keyboard.press("Escape");
}
const toolbarFits = await css('[role="toolbar"]', ["overflow-x"]);
check("toolbar ≤ viewport − 24 px", toolbarFits.w <= 420 - 24 + 0.5, String(toolbarFits.w));
await page.setViewportSize({ width: 1200, height: 800 });
await sleep(300);

// ── §15 keyboard ──
const tool = async () =>
  page.evaluate(() => [...document.querySelectorAll('[role="group"][aria-label="Tools"] button')].filter((b) => b.getAttribute("aria-pressed") === "true").map((b) => b.getAttribute("aria-label")).join(","));
await page.mouse.move(600, 400);
const keys = [["v", "Select"], ["k", "Fill"], ["d", "Pen"], ["x", "Stroke eraser"], ["H", "Highlighter"], ["p", "Pen"]];
for (const [key, expected] of keys) {
  await page.keyboard.press(key);
  check(`key ${key} → ${expected}`, (await tool()) === expected, await tool());
}
const shapes = [["l", "Line"], ["s", "Square"], ["c", "Circle"], ["g", "Triangle"], ["r", "Right Triangle"], ["f", "Freehand"]];
for (const [key, label] of shapes) {
  await page.keyboard.press("v");
  await page.keyboard.press(key);
  const t = await page.getByRole("button", { name: "Shape" }).getAttribute("title");
  check(`key ${key} → ${label} and Draw`, t === `Shape: ${label}` && (await tool()) === "Pen", t);
}
await page.keyboard.press("Alt+v");
check("a letter with Alt is ignored", (await tool()) === "Pen");
await page.keyboard.press("Control+k");
check("a letter with Ctrl is ignored", (await tool()) === "Pen");
await page.keyboard.press("t");
check("T switches to Text and opens a box", (await tool()) === "Text" && (await page.locator("textarea").count()) === 1);
await page.keyboard.type("vkx");
check("typing in a box does not trigger shortcuts", (await tool()) === "Text" && (await page.locator("textarea").inputValue()) === "vkx");
await page.keyboard.press("Escape");
await page.keyboard.press("p");
await page.getByRole("button", { name: "Account" }).click();
const sourceLink = await page.getByRole("dialog", { name: "Account" }).getByRole("link", { name: "Source code" }).evaluate((a) => `${a.target}|${a.rel}|${/^https?:\/\/[^/]+\/.+/.test(a.href)}`);
check("the account panel offers the source code in a new tab", sourceLink === "_blank|noreferrer|true", sourceLink);
await page.keyboard.press("Escape");
await page.mouse.move(600, 400);
await page.mouse.wheel(0, 300);
await page.keyboard.press("o");
check("O goes back to start", (await page.evaluate(() => getComputedStyle(document.querySelector('[class*="world"]')).transform)) === "matrix(1, 0, 0, 1, 0, 0)");

// ── LaTeX shown size: hit-testing uses the rendered height ──
b = await readBoard();
await page.keyboard.press("p");
await page.getByRole("button", { name: "More tools" }).click();
await page.getByRole("button", { name: "Clear board" }).click();
await page.getByRole("button", { name: "Clear", exact: true }).click();
await page.mouse.move(500, 200);
await page.keyboard.press("t");
await page.keyboard.type("$$\\begin{matrix}1\\\\2\\\\3\\\\4\\\\5\\\\6\\\\7\\end{matrix}$$");
await page.keyboard.press("Escape");
await sleep(300);
const tb = await page.locator("[data-text-id]").boundingBox();
b = await readBoard();
check("rendered LaTeX is shown taller than the stored height", tb.height > b.texts[0].height + 20, `${tb.height} vs ${b.texts[0].height}`);
await page.keyboard.press("v");
await page.mouse.click(520, 200 + b.texts[0].height + 30);
check("a Select press below the stored height but on the shown formula selects the box", (await page.locator("[data-selection-frame]").count()) === 1);
const frame = await page.locator("[data-selection-frame]").boundingBox();
check("the selection frame covers the shown height", Math.abs(frame.height - tb.height) < 2, `${frame.height} vs ${tb.height}`);
await page.keyboard.press("Escape");
await drag([[480, 200 + b.texts[0].height + 20], [700, 200 + tb.height - 5]]);
check("a marquee over only the lower part of the formula selects it", (await page.locator("[data-selection-frame]").count()) === 1);
await page.keyboard.press("Escape");
await page.mouse.dblclick(520, 200 + b.texts[0].height + 30);
check("double-click on the shown formula edits the box", (await page.locator("textarea").count()) === 1);
await page.keyboard.press("Escape");
await page.keyboard.press("p");

// ── §17 leaving saves at once and withdraws the live stroke ──
await page.mouse.move(300, 600);
await page.mouse.down();
for (let x = 300; x <= 500; x += 20) await page.mouse.move(x, 600 + (x - 300) / 5);
// Leave mid-stroke (the link is clicked from script; the mouse is still down).
await page.evaluate(() => document.querySelector('a[aria-label="All boards"]').click());
await page.waitForURL((u) => !u.pathname.startsWith("/c/"));
await page.mouse.up();
const savedNow = await page.evaluate((id) => window.__altu.account.boards.stored(id), canvasId);
check("leaving mid-stroke saves at once, stroke included", savedNow?.strokes?.length === 1 && savedNow.strokes[0].geometry.points.length > 3, String(savedNow?.strokes?.length));
check("the title returns to “Canvas”", (await page.title()) === "Altu Draw", await page.title());

check("no console errors", errors.length === 0, errors.slice(0, 3).join(" | "));
await browser.close();
const failed = results.filter((r) => !r.ok);
console.log(`\n${results.length - failed.length}/${results.length} passed`);
process.exit(failed.length ? 1 : 0);
