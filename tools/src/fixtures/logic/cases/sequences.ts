// SPDX-License-Identifier: AGPL-3.0-or-later

import {
  board,
  circle,
  drawnArc,
  drawnPath,
  freehand,
  image,
  line,
  pt,
  Rng,
  square,
  stroke,
  textBox,
  type Case,
  type Group,
} from "../samples.ts";

// ── History ────────────────────────────────────────────────────────────

const pool: Record<string, unknown> = {
  a: stroke("a", line(0, 0, 10, 10)),
  "a'": stroke("a", line(0, 0, 20, 20)),
  b: stroke("b", line(5, 5, 60, 5)),
  c: stroke("c", circle(0, 0, 10)),
  i: image("i", 0, 0, 100, 80),
  "i'": image("i", 40, 40, 100, 80),
  r: stroke("r", square(100, 100, 20)),
  t: textBox("t", 0, 0, 120, 40, "one"),
  "t'": textBox("t", 0, 0, 120, 40, "one two"),
};
const tb = (strokes: string[] = [], texts: string[] = [], images: string[] = []) => ({ images, strokes, texts });
const push = (strokes: string[] = [], texts: string[] = [], images: string[] = []) => ({ board: tb(strokes, texts, images), op: "push" });
const amend = (strokes: string[] = [], texts: string[] = [], images: string[] = []) => ({ board: tb(strokes, texts, images), op: "amend" });
const undo = { op: "undo" };
const redo = { op: "redo" };

function capCase(): Case {
  // 205 pushes: the list keeps the newest 200 steps besides nothing else.
  const items: Record<string, unknown> = {};
  const ops: unknown[] = [];
  const tokens: string[] = [];
  for (let index = 0; index < 205; index += 1) {
    const token = `s${index}`;
    items[token] = stroke(token, line(index, 0, index + 1, 1));
    tokens.push(token);
    ops.push({ board: tb([...tokens]), op: "push" });
  }
  for (let index = 0; index < 3; index += 1) ops.push(undo);
  return { name: "205 pushes: the oldest steps fall off", input: { initial: tb(), items, ops } };
}

// Item-scoped undo on the bare History (spec/collaboration.md §5): undo and
// redo on a live board, foreign ids, and folding won records.
const pool2: Record<string, unknown> = {
  ...pool,
  "b'": stroke("b", line(5, 15, 60, 15)),
  t3: textBox("t", 0, 0, 120, 40, "one two three"),
  tB: textBox("t", 0, 0, 120, 40, "one, two"),
};
const live = (strokes: string[] = [], texts: string[] = [], images: string[] = []) => ({ live: tb(strokes, texts, images) });
const fold = (put: [string, string][] = [], tombstones: string[] = [], extra: Record<string, unknown> = {}) => ({
  op: "fold",
  put: put.map(([list, token]) => ({ list, token })),
  tombstones,
  ...extra,
});

function itemScopedCapCase(): Case {
  // 205 pushes, then a fold that empties the newest step and one in the middle.
  const items: Record<string, unknown> = {};
  const ops: unknown[] = [];
  const tokens: string[] = [];
  for (let index = 0; index < 205; index += 1) {
    const token = `s${index}`;
    items[token] = stroke(token, line(index, 0, index + 1, 1));
    tokens.push(token);
    ops.push({ board: tb([...tokens]), op: "push" });
  }
  ops.push(fold([], ["s100", "s204"]), undo, undo, redo);
  return { name: "item-scoped: the 200-step cap, then a fold empties two steps", input: { initial: tb(), items, ops } };
}

function itemScopedHistoryCases(): Case[] {
  return [
    { name: "item-scoped: a remote edit empties the step that created the item (example 1)", input: { initial: tb(), items: pool2, ops: [push(["a"]), fold([["strokes", "a'"]]), undo, redo] } },
    { name: "item-scoped: a remote delete removes its step and k moves down (example 2)", input: { initial: tb(), items: pool2, ops: [push(["a"]), push(["a", "b"]), fold([], ["a"]), undo, undo, redo] } },
    { name: "item-scoped: a fold on the redo side removes the step there", input: { initial: tb(), items: pool2, ops: [push(["a"]), push(["a", "b"]), undo, undo, fold([], ["b"]), redo, redo] } },
    { name: "item-scoped: a fold empties steps on both sides of k", input: { initial: tb(), items: pool2, ops: [push(["a"]), push(["a", "b"]), push(["a", "b", "c"]), undo, fold([], ["a", "c"]), undo, redo, redo] } },
    { name: "item-scoped: a fold keeps the other items of a step", input: { initial: tb(), items: pool2, ops: [push(["a", "b"]), fold([["strokes", "a'"]]), undo, redo] } },
    { name: "item-scoped: a remote creation never enters a step", input: { initial: tb(), items: pool2, ops: [push(["a"]), fold([["strokes", "r"]]), undo, redo] } },
    { name: "item-scoped: a step recorded after a remote edit undoes to the remote version (example 5)", input: { initial: tb(), items: pool2, ops: [push([], ["t"]), fold([["texts", "t'"]]), push([], ["t3"]), undo, undo] } },
    { name: "item-scoped: undo skips a foreign item (example 8)", input: { initial: tb(), items: pool2, ops: [push(["a"]), { foreign: ["a"], op: "undo", ...live(["a'"]) }, { foreign: ["a"], op: "redo", ...live(["a'"]) }] } },
    { name: "item-scoped: a step with every item foreign changes nothing, k still moves", input: { initial: tb(), items: pool2, ops: [push(["a", "b"]), { foreign: ["a", "b"], op: "undo" }, { foreign: ["a", "b"], op: "redo", ...live(["a", "b"]) }] } },
    { name: "item-scoped: one foreign item of two", input: { initial: tb(["a", "b"]), items: pool2, ops: [push(["a'", "b'"]), { foreign: ["b"], op: "undo", ...live(["a'", "b'"]) }, { foreign: ["b"], op: "redo", ...live(["a", "b'"]) }] } },
    { name: "item-scoped: undo keeps an item the live board has and no step does", input: { initial: tb(), items: pool2, ops: [push(["a"]), { op: "undo", ...live(["a", "r"]) }, { op: "redo", ...live(["r"]) }] } },
    { name: "item-scoped: undo puts a deleted item back at its place", input: { initial: tb(["a", "b", "c"]), items: pool2, ops: [push(["a", "c"]), { op: "undo", ...live(["a", "r", "c"]) }, { op: "redo", ...live(["a", "r", "b", "c"]) }, undo] } },
    { name: "item-scoped: undo brings back several deleted items in order", input: { initial: tb(["a", "b", "c", "r"]), items: pool2, ops: [push(["b"]), { op: "undo", ...live(["b"]) }, { op: "redo", ...live(["a", "b", "c", "r"]) }, { op: "undo", ...live([]) }] } },
    { name: "item-scoped: a fold that removes the current step bumps the version", input: { initial: tb(), items: pool2, ops: [push([], ["t"]), amend([], ["t'"]), fold([["texts", "tB"]]), amend([], ["t3"]), undo] } },
    { name: "item-scoped: a fold that removes an earlier step keeps the version", input: { initial: tb(), items: pool2, ops: [push(["a"]), push(["a"], ["t"]), amend(["a"], ["t'"]), fold([], ["a"]), amend([], ["t3"]), undo, undo] } },
    { name: "item-scoped: a fold against a live board that differs from the step", input: { initial: tb(), items: pool2, ops: [push(["a"]), fold([["strokes", "b"]], [], live(["a", "c"])), undo] } },
    { name: "item-scoped: a fold that touches nothing in history", input: { initial: tb(["a"]), items: pool2, ops: [push(["a", "b"]), fold(), fold([], ["nothing"]), undo] } },
    { name: "item-scoped: images and texts are folded too", input: { initial: tb([], ["t"], ["i"]), items: pool2, ops: [push([], ["t'"], ["i"]), push([], ["t'"], ["i'"]), fold([["images", "i"]]), undo, redo] } },
    itemScopedCapCase(),
  ];
}

const history: Group = {
  fn: "history.History",
  cases: [
    { name: "new history", input: { initial: tb(["a"]), items: pool, ops: [] } },
    { name: "undo and redo with nothing to do", input: { initial: tb(), items: pool, ops: [undo, redo] } },
    { name: "push, undo, redo", input: { initial: tb(), items: pool, ops: [push(["a"]), push(["a", "b"]), undo, undo, undo, redo, redo, redo] } },
    { name: "pushing the same board changes nothing", input: { initial: tb(["a"]), items: pool, ops: [push(["a"]), push(["a"], [], [])] } },
    { name: "a push after undo drops the redo steps", input: { initial: tb(), items: pool, ops: [push(["a"]), push(["a", "b"]), undo, push(["a", "c"]), redo, undo, undo, redo] } },
    { name: "a replaced item is a new step", input: { initial: tb(["a"]), items: pool, ops: [push(["a'"]), undo, redo] } },
    { name: "amend rewrites the current step", input: { initial: tb(), items: pool, ops: [push([], ["t"]), amend([], ["t'"]), undo, redo] } },
    { name: "amend with the same board", input: { initial: tb(), items: pool, ops: [push([], ["t"]), amend([], ["t"])] } },
    { name: "amend back to the step before removes the step", input: { initial: tb(["a"]), items: pool, ops: [push(["a"], ["t"]), amend(["a"]), undo, redo] } },
    { name: "amend on the first step", input: { initial: tb(), items: pool, ops: [amend(["a"]), undo] } },
    { name: "amend after undo drops the redo steps", input: { initial: tb(), items: pool, ops: [push(["a"]), push(["a", "b"]), undo, amend(["a'"]), redo] } },
    { name: "rewriteAll drops an item from every step", input: { initial: tb(), items: pool, ops: [push(["a"]), push(["a"], [], ["i"]), push(["a", "b"], [], ["i"]), { op: "rewriteAll", remove: ["i"] }, undo, undo, undo, redo, redo, redo] } },
    { name: "rewriteAll that makes two neighbours equal", input: { initial: tb(["a"]), items: pool, ops: [push(["a"], [], ["i"]), push(["a", "b"], [], ["i"]), { op: "rewriteAll", remove: ["i"] }, undo, undo] } },
    { name: "rewriteAll with nothing to remove", input: { initial: tb(["a"]), items: pool, ops: [push(["a", "b"]), { op: "rewriteAll", remove: ["r"] }, undo] } },
    { name: "rebase adds a remote item to every step", input: { initial: tb(), items: pool, ops: [push(["a"]), push(["a", "b"]), { add: [{ list: "strokes", token: "r" }], op: "rebase" }, undo, undo, redo] } },
    { name: "rebase: an item only for the current step", input: { initial: tb(), items: pool, ops: [push(["a"]), push(["a", "b"]), { add: [{ list: "strokes", onlyCurrent: true, token: "r" }], op: "rebase" }, undo, redo] } },
    { name: "rebase while undone: current is the middle step", input: { initial: tb(), items: pool, ops: [push(["a"]), push(["a", "b"]), undo, { add: [{ list: "texts", onlyCurrent: true, token: "t" }], op: "rebase", remove: ["a"] }, undo, redo, redo] } },
    { name: "rebase removes a remote deletion everywhere", input: { initial: tb(["a"]), items: pool, ops: [push(["a", "b"]), push(["a", "b", "c"]), { op: "rebase", remove: ["b"] }, undo, undo] } },
    { name: "rebase with no change", input: { initial: tb(["a"]), items: pool, ops: [push(["a", "b"]), { op: "rebase" }, undo] } },
    { name: "images and texts take part", input: { initial: tb([], ["t"], ["i"]), items: pool, ops: [push([], ["t"], ["i'"]), push([], ["t'"], ["i'"]), undo, undo, redo] } },
    capCase(),
    ...itemScopedHistoryCases(),
  ],
};

// ── StrokeCapture ──────────────────────────────────────────────────────

const pen = { brush: "pen", color: "#ffffff", opacity: 1, width: 2 };
const marker = { brush: "highlighter", color: "#f5c542", opacity: 0.5, width: 16 };
const samples = (...points: [number, number][]) => ({ op: "addSamples", samples: points.map(([x, y]) => pt(x, y)), zoom: 1 });

function captureCases(): Case[] {
  const r = new Rng("strokeCapture.StrokeCapture");
  const chunks = (points: { x: number; y: number }[], size: number, zoom: number) => {
    const out: unknown[] = [];
    for (let at = 0; at < points.length; at += size) out.push({ op: "addSamples", samples: points.slice(at, at + size), zoom });
    return out;
  };
  const lineDrawn = drawnPath(r, [pt(0, 0), pt(300, 120)], 30, 2);
  const circleDrawn = drawnArc(r, pt(100, 100), 80, 0, Math.PI * 2, 48, 2);
  const rectDrawn = drawnPath(r, [pt(0, 0), pt(200, 0), pt(200, 120), pt(0, 120), pt(0, 0)], 12, 2);
  const triDrawn = drawnPath(r, [pt(0, 0), pt(200, 0), pt(60, 160), pt(0, 0)], 14, 1.5);
  const scribble = [pt(0, 0), pt(40, 60), pt(80, -20), pt(120, 70), pt(160, -30), pt(200, 50), pt(150, 90), pt(60, 20)];
  const shapes = ["line", "square", "circle", "triangle", "rightTriangle"];
  return [
    { name: "tap: a dot", input: { id: "s", ops: [{ op: "finish", up: pt(10, 10), zoom: 1 }], shape: "freehand", start: pt(10, 10), style: pen } },
    { name: "tap that lifts 0.5 px away: still a dot", input: { id: "s", ops: [{ op: "finish", up: pt(10.5, 10), zoom: 1 }], shape: "freehand", start: pt(10, 10), style: pen } },
    { name: "lift exactly 0.75 px away is kept", input: { id: "s", ops: [{ op: "finish", up: pt(10.75, 10), zoom: 1 }], shape: "freehand", start: pt(10, 10), style: pen } },
    { name: "cancel: no lift point", input: { id: "s", ops: [samples([5, 5]), { op: "finish", up: null, zoom: 1 }], shape: "freehand", start: pt(0, 0), style: pen } },
    {
      name: "freehand: samples closer than 0.75 px are skipped",
      input: { id: "s", ops: [samples([0.5, 0]), samples([0.75, 0]), samples([1, 0], [1.25, 0], [1.5, 0], [3, 0]), samples(), { op: "finish", up: pt(3.5, 0), zoom: 1 }], shape: "freehand", start: pt(0, 0), style: pen },
    },
    {
      name: "freehand: the spacing is in screen px (zoom 4)",
      input: { id: "s", ops: [{ op: "addSamples", samples: [pt(0.125, 0), pt(0.25, 0), pt(0.375, 0), pt(0.5, 0)], zoom: 4 }, { op: "finish", up: pt(0.625, 0), zoom: 4 }], shape: "freehand", start: pt(0, 0), style: pen },
    },
    {
      name: "freehand: the spacing is in screen px (zoom 0.25)",
      input: { id: "s", ops: [{ op: "addSamples", samples: [pt(2, 0), pt(3, 0), pt(6, 0), pt(8, 0)], zoom: 0.25 }, { op: "finish", up: pt(9, 0), zoom: 0.25 }], shape: "freehand", start: pt(0, 0), style: pen },
    },
    { name: "freehand, highlighter style, coalesced batches", input: { id: "mark", ops: [...chunks(lineDrawn, 4, 1), { op: "finish", up: pt(302, 121), zoom: 1 }], shape: "freehand", start: lineDrawn[0], style: marker } },
    ...shapes.map((shape) => ({
      name: `${shape} tool: drag`,
      input: { id: "s", ops: [samples([20, 10]), samples([30, 20], [80, 50]), { op: "finish", up: pt(90, 60), zoom: 1 }], shape, start: pt(10, 10), style: pen },
    })),
    ...shapes.map((shape) => ({
      name: `${shape} tool: tap stores nothing`,
      input: { id: "s", ops: [{ op: "finish", up: pt(10, 10), zoom: 1 }], shape, start: pt(10, 10), style: pen },
    })),
    { name: "square tool: drag up and left", input: { id: "s", ops: [samples([-40, -25]), { op: "finish", up: pt(-40, -25), zoom: 1 }], shape: "square", start: pt(10, 10), style: pen } },
    { name: "triangle tool: drag back to the start", input: { id: "s", ops: [samples([60, 60]), samples([10, 10]), { op: "finish", up: null, zoom: 1 }], shape: "triangle", start: pt(10, 10), style: pen } },
    { name: "line tool: horizontal only", input: { id: "s", ops: [samples([60, 10]), { op: "finish", up: pt(60, 10), zoom: 1 }], shape: "line", start: pt(10, 10), style: pen } },
    {
      name: "hold on a drawn line: it follows the pen afterwards",
      input: { id: "s", ops: [...chunks(lineDrawn.slice(1), 5, 1), { op: "hold", pointer: lineDrawn[lineDrawn.length - 1], zoom: 1 }, samples([320, 100]), samples([350, 90], [360, 60]), { op: "finish", up: pt(361, 59), zoom: 1 }], shape: "freehand", start: lineDrawn[0], style: pen },
    },
    {
      name: "hold on a drawn circle: the rim follows the pen",
      input: { id: "s", ops: [...chunks(circleDrawn.slice(1), 6, 1), { op: "hold", pointer: circleDrawn[circleDrawn.length - 1], zoom: 1 }, samples([220, 100]), { op: "finish", up: pt(230, 100), zoom: 1 }], shape: "freehand", start: circleDrawn[0], style: pen },
    },
    {
      name: "hold on a drawn rectangle: frozen",
      input: { id: "s", ops: [...chunks(rectDrawn.slice(1), 6, 1), { op: "hold", pointer: rectDrawn[rectDrawn.length - 1], zoom: 1 }, samples([50, 50]), { op: "finish", up: pt(80, 80), zoom: 1 }], shape: "freehand", start: rectDrawn[0], style: pen },
    },
    {
      name: "hold on a drawn triangle: frozen",
      input: { id: "s", ops: [...chunks(triDrawn.slice(1), 7, 1), { op: "hold", pointer: triDrawn[triDrawn.length - 1], zoom: 1 }, samples([50, 50]), { op: "finish", up: null, zoom: 1 }], shape: "freehand", start: triDrawn[0], style: marker },
    },
    {
      name: "hold on a scribble: nothing snaps, drawing goes on",
      input: { id: "s", ops: [{ op: "addSamples", samples: scribble.slice(1), zoom: 1 }, { op: "hold", pointer: scribble[scribble.length - 1], zoom: 1 }, samples([70, 30]), { op: "hold", pointer: pt(70, 30), zoom: 1 }, { op: "finish", up: pt(70, 30), zoom: 1 }], shape: "freehand", start: scribble[0], style: pen },
    },
    {
      name: "hold when zoomed out: the minimum size grows",
      input: { id: "s", ops: [{ op: "addSamples", samples: drawnPath(null, [pt(0, 0), pt(40, 0)], 10).slice(1), zoom: 0.25 }, { op: "hold", pointer: pt(40, 0), zoom: 0.25 }, { op: "finish", up: pt(40, 0), zoom: 0.25 }], shape: "freehand", start: pt(0, 0), style: pen },
    },
    {
      name: "hold twice: the second does nothing",
      input: { id: "s", ops: [...chunks(lineDrawn.slice(1), 10, 1), { op: "hold", pointer: pt(300, 120), zoom: 1 }, { op: "hold", pointer: pt(10, 300), zoom: 1 }, { op: "finish", up: null, zoom: 1 }], shape: "freehand", start: lineDrawn[0], style: pen },
    },
    // Hold at stroke start (spec §7).
    {
      name: "start hold, then drag: a line from the first point that follows the pen",
      input: { id: "s", ops: [samples([11, 10.5]), { op: "hold", pointer: pt(11, 10.5), zoom: 1 }, samples([60, 40]), samples([90, 55], [120, 80]), { op: "finish", up: pt(121, 81), zoom: 1 }], shape: "freehand", start: pt(10, 10), style: pen },
    },
    {
      name: "start hold, lift without moving: the dot",
      input: { id: "s", ops: [{ op: "hold", pointer: pt(10, 10), zoom: 1 }, { op: "finish", up: pt(10.4, 10), zoom: 1 }], shape: "freehand", start: pt(10, 10), style: pen },
    },
    {
      name: "start hold with jitter, lift 4 px away: the freehand points at the hold",
      input: { id: "s", ops: [samples([12, 11], [13, 9]), { op: "hold", pointer: pt(13, 9), zoom: 1 }, samples([14, 10]), { op: "finish", up: pt(14, 10), zoom: 1 }], shape: "freehand", start: pt(10, 10), style: pen },
    },
    {
      name: "start hold, lift exactly 6 px away: a line",
      input: { id: "s", ops: [{ op: "hold", pointer: pt(10, 10), zoom: 1 }, { op: "finish", up: pt(16, 10), zoom: 1 }], shape: "freehand", start: pt(10, 10), style: pen },
    },
    {
      name: "start hold, drag away and back, lift near the start: the freehand points",
      input: { id: "s", ops: [{ op: "hold", pointer: pt(10, 10), zoom: 1 }, samples([80, 10]), samples([12, 12]), { op: "finish", up: pt(12, 12), zoom: 1 }], shape: "freehand", start: pt(10, 10), style: pen },
    },
    {
      name: "start hold, then cancel: the line to the last position",
      input: { id: "s", ops: [{ op: "hold", pointer: pt(10, 10), zoom: 1 }, samples([70, 90]), { op: "finish", up: null, zoom: 1 }], shape: "freehand", start: pt(10, 10), style: pen },
    },
    {
      name: "start hold, then cancel before moving: the dot",
      input: { id: "s", ops: [{ op: "hold", pointer: pt(10, 10), zoom: 1 }, { op: "finish", up: null, zoom: 1 }], shape: "freehand", start: pt(10, 10), style: pen },
    },
    {
      name: "start hold zoomed in (zoom 4): 1.4 units is 5.6 px, still a start hold",
      input: { id: "s", ops: [{ op: "addSamples", samples: [pt(1, 0), pt(1.4, 0)], zoom: 4 }, { op: "hold", pointer: pt(1.4, 0), zoom: 4 }, { op: "addSamples", samples: [pt(10, 0)], zoom: 4 }, { op: "finish", up: pt(10, 2), zoom: 4 }], shape: "freehand", start: pt(0, 0), style: pen },
    },
    {
      name: "zoomed in (zoom 4): 2 units is 8 px, so recognition runs instead (nothing snaps)",
      input: { id: "s", ops: [{ op: "addSamples", samples: [pt(2, 0)], zoom: 4 }, { op: "hold", pointer: pt(2, 0), zoom: 4 }, { op: "finish", up: pt(2, 0), zoom: 4 }], shape: "freehand", start: pt(0, 0), style: pen },
    },
    {
      name: "zoomed in (zoom 4): a line held short of 6 px at lift stores the freehand points",
      input: { id: "s", ops: [{ op: "hold", pointer: pt(0, 0), zoom: 4 }, { op: "addSamples", samples: [pt(1.25, 0)], zoom: 4 }, { op: "finish", up: pt(1.25, 0), zoom: 4 }], shape: "freehand", start: pt(0, 0), style: pen },
    },
    {
      name: "start hold with the highlighter: a highlighter line",
      input: { id: "s", ops: [{ op: "hold", pointer: pt(10, 10), zoom: 1 }, samples([200, 30]), { op: "finish", up: pt(210, 30), zoom: 1 }], shape: "freehand", start: pt(10, 10), style: marker },
    },
    {
      name: "start hold: a second hold does nothing",
      input: { id: "s", ops: [{ op: "hold", pointer: pt(10, 10), zoom: 1 }, samples([100, 10]), { op: "hold", pointer: pt(100, 10), zoom: 1 }, samples([100, 100]), { op: "finish", up: pt(100, 100), zoom: 1 }], shape: "freehand", start: pt(10, 10), style: pen },
    },
    {
      name: "moved away and came back, then held: recognition, not a start hold",
      input: { id: "s", ops: [samples([60, 10]), samples([11, 10]), { op: "hold", pointer: pt(11, 10), zoom: 1 }, { op: "finish", up: pt(11, 10), zoom: 1 }], shape: "freehand", start: pt(10, 10), style: pen },
    },
    {
      name: "hold with a shape tool does nothing",
      input: { id: "s", ops: [samples([100, 0]), { op: "hold", pointer: pt(100, 0), zoom: 1 }, { op: "finish", up: pt(100, 0), zoom: 1 }], shape: "line", start: pt(0, 0), style: pen },
    },
    {
      name: "applySnap: circle, pen exactly at the centre (radius floor)",
      input: { id: "s", ops: [samples([10, 0]), { op: "applySnap", pointer: pt(50, 50), snap: { geometry: circle(50, 50, 30), shape: "circle" } }, { op: "finish", up: null, zoom: 1 }], shape: "freehand", start: pt(0, 0), style: pen },
    },
    {
      name: "applySnap: line, then the pen moves",
      input: { id: "s", ops: [samples([10, 0]), { op: "applySnap", pointer: pt(90, 5), snap: { geometry: line(0, 0, 100, 0), shape: "line" } }, samples([40, 40], [10, 80]), { op: "finish", up: pt(10, 81), zoom: 1 }], shape: "freehand", start: pt(0, 0), style: pen },
    },
    {
      name: "applySnap on a shape tool is ignored",
      input: { id: "s", ops: [samples([40, 40]), { op: "applySnap", pointer: pt(40, 40), snap: { geometry: line(0, 0, 100, 0), shape: "line" } }, { op: "finish", up: null, zoom: 1 }], shape: "circle", start: pt(0, 0), style: pen },
    },
  ];
}

// ── Timers ─────────────────────────────────────────────────────────────

const update = (at: number, x: number, y: number) => ({ at, op: "update", screen: pt(x, y) });

const holdTimer: Group = {
  fn: "holdToSnap.HoldTimer",
  cases: [
    { name: "never updated", input: { ops: [{ op: "wait", until: 5000 }] } },
    { name: "one update, then stillness", input: { ops: [update(0, 100, 100), { op: "wait", until: 2000 }] } },
    { name: "small jitter does not restart the wait", input: { ops: [update(0, 100, 100), update(200, 101, 101), update(400, 99, 100), update(590, 102, 100), { op: "wait", until: 2000 }] } },
    { name: "real movement restarts the wait", input: { ops: [update(0, 100, 100), update(300, 130, 100), update(500, 160, 100), { op: "wait", until: 3000 }] } },
    { name: "slow drift", input: { ops: [...Array.from({ length: 12 }, (_, index) => update(index * 100, 100 + index * 1.5, 100)), { op: "wait", until: 4000 }] } },
    { name: "cancelled before it fires", input: { ops: [update(0, 100, 100), { at: 400, op: "cancel" }, { op: "wait", until: 3000 }] } },
    { name: "cancel, then a new hold", input: { ops: [update(0, 100, 100), { at: 400, op: "cancel" }, update(1000, 100, 100), { op: "wait", until: 4000 }] } },
    { name: "fires once per stillness; moving after starts another", input: { ops: [update(0, 100, 100), { op: "wait", until: 1500 }, update(1500, 100.5, 100), { op: "wait", until: 3000 }, update(3000, 300, 300), { op: "wait", until: 6000 }] } },
    { name: "an update just before the deadline, inside the radius", input: { ops: [update(0, 0, 0), update(1, 0, 0), { op: "wait", until: 10000 }] } },
    { name: "distance at the limit", input: { ops: [update(0, 0, 0), update(100, 3, 4), update(200, 6, 8), update(300, 9, 12), update(400, 15, 20), { op: "wait", until: 5000 }] } },
  ],
};

const press = (at: number, digit: number) => ({ at, digit, op: "press" });

const stickerDigits: Group = {
  fn: "stickerKeys.StickerDigits",
  cases: [
    { name: "no stickers: nothing happens", input: { numbers: [], ops: [press(0, 1), { op: "wait", until: 2000 }] } },
    { name: "one digit, no longer number starts with it: placed at once", input: { numbers: [0, 1, 2], ops: [press(100, 2), { op: "wait", until: 2000 }] } },
    { name: "a digit with no such sticker", input: { numbers: [0, 1, 2], ops: [press(100, 7), { op: "wait", until: 2000 }] } },
    { name: "1 could become 12: waits, then places 1", input: { numbers: [1, 12], ops: [press(100, 1), { op: "wait", until: 2000 }] } },
    { name: "1 then 2 in time: places 12", input: { numbers: [1, 12], ops: [press(100, 1), press(400, 2), { op: "wait", until: 2000 }] } },
    { name: "1 then 2 too late: places 1, then 2", input: { numbers: [1, 2, 12], ops: [press(100, 1), press(800, 2), { op: "wait", until: 3000 }] } },
    { name: "1 then 5: 15 does not exist", input: { numbers: [1, 5, 12], ops: [press(100, 1), press(300, 5), { op: "wait", until: 3000 }] } },
    { name: "three digits", input: { numbers: [1, 12, 123], ops: [press(0, 1), press(200, 2), press(400, 3), { op: "wait", until: 3000 }] } },
    { name: "12 exists and 123 too: 12 waits", input: { numbers: [12, 123], ops: [press(0, 1), press(200, 2), { op: "wait", until: 3000 }] } },
    { name: "prefix without its own sticker", input: { numbers: [10, 11], ops: [press(0, 1), { op: "wait", until: 3000 }, press(3000, 1), press(3100, 0), { op: "wait", until: 5000 }] } },
    { name: "reset drops the pending digits", input: { numbers: [1, 12], ops: [press(0, 1), { at: 300, op: "reset" }, { op: "wait", until: 3000 }] } },
    { name: "leading zero", input: { numbers: [0, 1, 10], ops: [press(0, 0), press(100, 1), press(200, 0), { op: "wait", until: 3000 }] } },
    { name: "the sticker list changes while waiting", input: { numbers: [1, 12], ops: [press(0, 1), { at: 100, numbers: [12], op: "setNumbers" }, { op: "wait", until: 3000 }] } },
    { name: "the same digit twice", input: { numbers: [1, 11], ops: [press(0, 1), press(100, 1), press(200, 1), { op: "wait", until: 3000 }] } },
  ],
};

// ── Sticker drag ───────────────────────────────────────────────────────

const dragMove = (at: number, x: number, y: number) => ({ at, op: "move", position: pt(x, y) });
const dragWait = (at: number) => ({ at, op: "wait" });
const dragRelease = (at: number, x: number, y: number, overBoard: boolean) => ({ at, op: "release", overBoard, position: pt(x, y) });
const dragStart = (kind: string, scrollable: boolean) => ({ at: 1000, kind, scrollable, start: pt(100, 100) });

const stickerDrag: Group = {
  fn: "stickerDrag.StickerDrag",
  cases: [
    { name: "mouse: press and release in place is a tap", input: { ...dragStart("mouse", false), ops: [dragRelease(1080, 100, 100, false)] } },
    { name: "mouse: a small wobble is still a tap", input: { ...dragStart("mouse", true), ops: [dragMove(1020, 103, 104), dragRelease(1060, 104, 104, true)] } },
    { name: "mouse: exactly the threshold is not a drag", input: { ...dragStart("mouse", false), ops: [dragMove(1020, 106, 100), dragRelease(1040, 106, 100, true)] } },
    { name: "mouse: past the threshold drags; dropped on the board places", input: { ...dragStart("mouse", true), ops: [dragMove(1020, 107, 100), dragMove(1100, 400, 500), dragRelease(1200, 420, 520, true)] } },
    { name: "mouse: dropped off the board cancels", input: { ...dragStart("mouse", false), ops: [dragMove(1020, 150, 150), dragRelease(1200, 120, 110, false)] } },
    { name: "touch, grid does not scroll: drags at once", input: { ...dragStart("touch", false), ops: [dragMove(1010, 100, 140), dragRelease(1100, 300, 600, true)] } },
    { name: "pen, grid does not scroll: drags at once", input: { ...dragStart("pen", false), ops: [dragMove(1010, 90, 140), dragRelease(1100, 300, 600, true)] } },
    { name: "touch, grid scrolls: a quick swipe scrolls", input: { ...dragStart("touch", true), ops: [dragMove(1050, 100, 60), dragMove(1100, 100, 20), dragRelease(1150, 100, 10, true)] } },
    { name: "touch, grid scrolls: a hold, then the drag", input: { ...dragStart("touch", true), ops: [dragWait(1299), dragWait(1300), dragMove(1350, 100, 200), dragRelease(1500, 500, 500, true)] } },
    { name: "pen, grid scrolls: moving after the hold time without a timer drags", input: { ...dragStart("pen", true), ops: [dragMove(1400, 130, 160), dragRelease(1500, 300, 600, true)] } },
    { name: "touch, grid scrolls: held and released in place is a tap", input: { ...dragStart("touch", true), ops: [dragWait(1400), dragRelease(1500, 101, 101, true)] } },
    { name: "a wait never holds a mouse", input: { ...dragStart("mouse", true), ops: [dragWait(5000), dragRelease(5010, 100, 100, true)] } },
    { name: "a jump on release alone still drags", input: { ...dragStart("mouse", false), ops: [dragRelease(1100, 300, 300, true)] } },
    { name: "cancel while dragging", input: { ...dragStart("mouse", false), ops: [dragMove(1020, 200, 200), { op: "cancel" }, dragMove(1040, 300, 300)] } },
    { name: "cancel before a drag", input: { ...dragStart("touch", false), ops: [{ op: "cancel" }] } },
    { name: "after release nothing changes", input: { ...dragStart("mouse", false), ops: [dragMove(1020, 200, 200), dragRelease(1040, 200, 200, true), dragMove(1060, 300, 300), dragRelease(1080, 300, 300, true)] } },
  ],
};

// ── Gestures ───────────────────────────────────────────────────────────

const cam = (x = 0, y = 0, zoom = 1) => ({ x, y, zoom });
const down = (id: number, kind: string, x: number, y: number, modifier = false) => ({ id, kind, modifier, op: "down", position: pt(x, y) });
const move = (id: number, x: number, y: number) => ({ id, op: "move", position: pt(x, y) });
const up = (id: number) => ({ id, op: "up" });

const gestures: Group = {
  fn: "gestures.GestureTracker",
  cases: [
    { name: "one finger: not a gesture", input: { camera: cam(), ops: [down(1, "touch", 100, 100), move(1, 150, 120), up(1)] } },
    { name: "pen and mouse are not tracked", input: { camera: cam(), ops: [down(1, "pen", 100, 100), down(2, "mouse", 200, 100), move(1, 120, 100), up(1), up(2)] } },
    { name: "mouse with a modifier pans", input: { camera: cam(10, 20, 2), ops: [down(1, "mouse", 100, 100, true), move(1, 130, 90), move(1, 131.5, 60), up(1), move(1, 500, 500)] } },
    { name: "pen with a modifier pans; endPan stops it", input: { camera: cam(), ops: [down(1, "pen", 100, 100, true), move(1, 110, 110), { id: 1, op: "endPan" }, move(1, 200, 200), up(1)] } },
    { name: "finger with a modifier pans", input: { camera: cam(), ops: [down(1, "touch", 100, 100, true), move(1, 80, 130), up(1)] } },
    {
      name: "a finger's pan eases in over its first 10 px (§2.2.1)",
      input: { camera: cam(5, 5, 2), ops: [down(1, "touch", 100, 100), move(1, 101, 100), move(1, 103, 100), move(1, 106, 104), move(1, 108, 106), move(1, 140, 100), move(1, 102, 100), up(1)] },
    },
    { name: "a mouse pan does not ease in", input: { camera: cam(), ops: [down(1, "mouse", 100, 100, true), move(1, 101, 100), move(1, 103, 102), up(1)] } },
    {
      name: "two fingers: pinch out around the midpoint",
      input: { camera: cam(), ops: [down(1, "touch", 400, 300), down(2, "touch", 600, 300), move(1, 350, 300), move(2, 650, 300), move(1, 300, 300), move(2, 700, 300), up(1), move(2, 800, 300), up(2)] },
    },
    {
      name: "two fingers: pinch in on a panned, zoomed camera",
      input: { camera: cam(-250, 80, 2.5), ops: [down(1, "touch", 200, 200), down(2, "touch", 500, 600), move(1, 275, 300), move(2, 425, 500), up(2), up(1)] },
    },
    {
      name: "two fingers moving together pan",
      input: { camera: cam(0, 0, 1.5), ops: [down(1, "touch", 300, 300), down(2, "touch", 400, 300), move(1, 340, 360), move(2, 440, 360), up(1), up(2)] },
    },
    {
      name: "pinch and pan and turn at once",
      input: { camera: cam(64, -32, 0.5), ops: [down(7, "touch", 100, 500), down(9, "touch", 300, 400), move(7, 150, 450), move(9, 420, 280), move(7, 90, 470), up(7), up(9)] },
    },
    {
      name: "pinch stops at the zoom limits",
      input: { camera: cam(0, 0, 900), ops: [down(1, "touch", 500, 300), down(2, "touch", 510, 300), move(2, 900, 300), move(2, 502, 300), up(1), up(2)] },
    },
    {
      name: "fingers at the same spot: no division by zero",
      input: { camera: cam(), ops: [down(1, "touch", 500, 300), down(2, "touch", 500, 300), move(2, 600, 300), up(1), up(2)] },
    },
    {
      name: "second finger aborts a finger action the host has open",
      input: { camera: cam(), ops: [{ claimed: [1], op: "host" }, down(1, "touch", 100, 100), move(1, 120, 120), down(2, "touch", 300, 100), { claimed: [], op: "host" }, move(2, 350, 100), up(1), up(2)] },
    },
    {
      name: "while a pen or mouse action is open, fingers are ignored",
      input: { camera: cam(), ops: [{ nonFingerAction: true, op: "host" }, down(1, "touch", 100, 100), down(2, "touch", 300, 100), move(2, 400, 100), up(1), up(2)] },
    },
    {
      name: "third finger joins a pinch",
      input: { camera: cam(), ops: [down(1, "touch", 100, 100), down(2, "touch", 300, 100), move(2, 400, 100), down(3, "touch", 200, 400), move(3, 200, 500), move(1, 50, 100), up(2), move(3, 250, 500), up(1), up(3)] },
    },
    {
      name: "one finger lifts, another comes down: a new pinch",
      input: { camera: cam(), ops: [down(1, "touch", 100, 100), down(2, "touch", 300, 100), move(2, 500, 100), up(2), down(3, "touch", 200, 300), move(3, 200, 500), up(1), up(3)] },
    },
    {
      name: "retireFingers forgets the fingers on the glass",
      input: { camera: cam(), ops: [down(1, "touch", 100, 100), down(2, "touch", 300, 100), move(2, 400, 100), { op: "retireFingers" }, move(2, 600, 100), up(1), up(2), down(3, "touch", 10, 10)] },
    },
    {
      name: "reset in the middle of a pinch",
      input: { camera: cam(), ops: [down(1, "touch", 100, 100), down(2, "touch", 300, 100), move(2, 400, 100), { op: "reset" }, move(2, 600, 100), move(1, 0, 0)] },
    },
    {
      name: "the camera changes under a pinch (wheel, remote)",
      input: { camera: cam(), ops: [down(1, "touch", 100, 100), down(2, "touch", 300, 100), move(2, 400, 100), { camera: cam(500, 500, 3), op: "host" }, move(2, 420, 100), up(1), up(2)] },
    },
    { name: "moves and lifts for unknown pointers", input: { camera: cam(), ops: [move(4, 10, 10), up(4), { id: 4, op: "endPan" }] } },
  ],
};

const speck = (id: string, x: number, y: number) => stroke(id, freehand([x, y], [x + 1, y]));

const recent: Group = {
  fn: "doubleTap.RecentStrokes",
  cases: [
    { name: "empty", input: { ops: [{ now: 1000, op: "within" }] } },
    {
      name: "keeps what is inside the window",
      input: {
        ops: [
          { at: 1000, op: "add", stroke: speck("a", 0, 0), zoom: 1 },
          { at: 1500, op: "add", stroke: speck("b", 5, 0), zoom: 2 },
          { now: 1700, op: "within" },
          { now: 1800, op: "within" },
          { now: 1801, op: "within" },
          { at: 2400, op: "add", stroke: speck("c", 9, 0), zoom: 1 },
          { now: 2400, op: "within" },
          { now: 9000, op: "within" },
        ],
      },
    },
    {
      name: "many quick strokes",
      input: { ops: [...Array.from({ length: 8 }, (_, index) => ({ at: 100 + index * 150, op: "add", stroke: speck(`s${index}`, index, 0), zoom: 1 })), { now: 1200, op: "within" }] },
    },
  ],
};

// ── Replicas ───────────────────────────────────────────────────────────

const s1 = stroke("s1", line(0, 0, 10, 10));
const s1moved = stroke("s1", line(50, 50, 60, 60));
const s1red = stroke("s1", line(0, 0, 10, 10), { color: "#e4572e" });
const s2 = stroke("s2", circle(0, 0, 10));
const s3 = stroke("s3", square(0, 0, 5));
const t1 = textBox("t1", 0, 0, 120, 40, "hello");
const t1b = textBox("t1", 0, 0, 120, 40, "hello there");
const i1 = image("i1", 0, 0, 100, 80);
const ref = ($ref: string) => ({ $ref });
const commit = (on: string, b: unknown, as?: string) => ({ ...(as ? { as } : {}), board: b, on, op: "commit" });
const merge = (on: string, records: unknown, as?: string) => ({ ...(as ? { as } : {}), on, op: "merge", records });
const two = { a: { device: "dev-a" }, b: { device: "dev-b" } };

const boardReplica: Group = {
  fn: "boardReplica.BoardReplica",
  cases: [
    { name: "empty replica", input: { ops: [{ on: "a", op: "records" }, { on: "a", op: "board" }, commit("a", board())], replicas: { a: { device: "dev-a" } } } },
    {
      name: "commit: new, unchanged, changed, removed",
      input: {
        ops: [commit("a", board([s1, s2], [t1], [i1])), commit("a", board([s1, s2], [t1], [i1])), commit("a", board([s1moved, s2], [t1b], [i1])), commit("a", board([s2], [t1b])), { on: "a", op: "records" }, { on: "a", op: "board" }],
        replicas: { a: { device: "dev-a" } },
      },
    },
    {
      name: "a deleted item drawn again keeps its creation stamp",
      input: { ops: [commit("a", board([s1])), commit("a", board()), commit("a", board([s1])), { on: "a", op: "records" }], replicas: { a: { device: "dev-a" } } },
    },
    {
      name: "one device draws, the other receives",
      input: {
        ops: [commit("a", board([s1, s2]), "sent"), merge("b", ref("sent"), "won"), { board: board(), current: true, on: "b", op: "applyTo", won: ref("won") }, merge("b", ref("sent")), { on: "b", op: "records" }],
        replicas: two,
      },
    },
    {
      name: "both edit the same stroke: the higher clock wins on both",
      input: {
        ops: [
          commit("a", board([s1]), "a1"),
          merge("b", ref("a1")),
          commit("b", board([s1moved]), "b1"),
          commit("b", board([s1red]), "b2"),
          commit("a", board([s1moved]), "a2"),
          merge("a", ref("b2"), "wonA"),
          merge("b", ref("a2"), "wonB"),
          { board: board([s1moved]), current: true, on: "a", op: "applyTo", won: ref("wonA") },
          { board: board([s1red]), current: true, on: "b", op: "applyTo", won: ref("wonB") },
        ],
        replicas: two,
      },
    },
    {
      name: "same clock on both: the higher device id wins",
      input: {
        ops: [
          commit("a", board([s1]), "a1"),
          merge("b", ref("a1")),
          commit("a", board([s1moved]), "a2"),
          commit("b", board([s1red]), "b2"),
          merge("a", ref("b2"), "wonA"),
          merge("b", ref("a2"), "wonB"),
        ],
        replicas: two,
      },
    },
    {
      name: "delete against edit: the later write wins",
      input: {
        ops: [
          commit("a", board([s1, s2]), "a1"),
          merge("b", ref("a1")),
          commit("b", board([s2]), "bDel"),
          commit("a", board([s1moved, s2]), "aEdit"),
          commit("a", board([s1red, s2]), "aEdit2"),
          merge("a", ref("bDel"), "wonA"),
          merge("b", ref("aEdit2"), "wonB"),
          { board: board([s2]), current: true, on: "b", op: "applyTo", won: ref("wonB") },
        ],
        replicas: two,
      },
    },
    {
      name: "edit against a later delete: the item stays deleted",
      input: {
        ops: [
          commit("a", board([s1, s2]), "a1"),
          merge("b", ref("a1")),
          commit("a", board([s1moved, s2]), "aEdit"),
          commit("b", board([s1red, s2]), "bEdit"),
          commit("b", board([s2]), "bDel"),
          merge("a", ref("bDel"), "wonA"),
          { board: board([s1moved, s2]), current: true, on: "a", op: "applyTo", won: ref("wonA") },
          merge("b", ref("aEdit"), "wonB"),
          { on: "a", op: "records" },
          { on: "b", op: "records" },
        ],
        replicas: two,
      },
    },
    {
      name: "a tombstone stops an offline device bringing the item back",
      input: {
        ops: [
          commit("a", board([s1]), "a1"),
          merge("b", ref("a1")),
          commit("a", board(), "aDel"),
          commit("a", board([s2]), "a3"),
          merge("b", ref("aDel"), "wonDel"),
          { as: "b2", board: board([s1]), current: true, on: "b", op: "applyTo", won: ref("wonDel") },
          merge("b", ref("a3"), "wonB"),
          { board: ref("b2"), current: true, on: "b", op: "applyTo", won: ref("wonB") },
          merge("b", ref("a1")),
          { on: "b", op: "records" },
        ],
        replicas: two,
      },
    },
    {
      name: "a tombstone names only the id: it removes the item whatever list it is in",
      input: {
        ops: [
          { board: board([s1], [t1], [i1]), current: true, on: "a", op: "applyTo", won: [{ c: 9, id: "t1", p: "dev-b", x: 1 }, { c: 9, id: "i1", p: "dev-b", x: 1 }, { c: 9, id: "nothing", p: "dev-b", x: 1 }] },
        ],
        replicas: { a: { device: "dev-a" } },
      },
    },
    {
      name: "paint order follows creation stamps, not arrival order",
      input: {
        ops: [
          commit("a", board([s1]), "a1"),
          commit("b", board([s2]), "b1"),
          commit("a", board([s1, s3]), "a2"),
          merge("b", ref("a2"), "w1"),
          { as: "b2", board: board([s2]), current: true, on: "b", op: "applyTo", won: ref("w1") },
          merge("b", ref("a1"), "w2"),
          { board: ref("b2"), current: true, on: "b", op: "applyTo", won: ref("w2") },
          merge("a", ref("b1"), "w3"),
          { board: board([s1, s3]), current: true, on: "a", op: "applyTo", won: ref("w3") },
          { on: "a", op: "board" },
          { on: "b", op: "board" },
        ],
        replicas: two,
      },
    },
    {
      name: "applyTo on an undo step: only other devices' new items go in",
      input: {
        ops: [
          commit("a", board([s1]), "a1"),
          commit("b", board([s2, s3]), "b1"),
          merge("a", ref("b1"), "won"),
          { board: board(), current: false, on: "a", op: "applyTo", won: ref("won") },
          { board: board(), current: false, on: "a", op: "applyTo", won: ref("a1") },
          { board: board([s1]), current: false, on: "a", op: "applyTo", won: [{ c: 9, id: "s1", p: "dev-b", x: 1 }] },
          { board: board([s1]), current: false, on: "a", op: "applyTo", won: [{ c: 9, d: s1red, id: "s1", k: "stroke", oc: 1, op: "dev-a", p: "dev-b" }] },
          { board: board([s1]), current: true, on: "a", op: "applyTo", won: [] },
        ],
        replicas: two,
      },
    },
    {
      name: "merge raises the clock past what it has seen",
      input: {
        ops: [merge("a", [{ c: 40, d: s1, id: "s1", k: "stroke", oc: 55, op: "dev-z", p: "dev-b" }]), commit("a", board([s1, s2])), merge("a", [{ c: 3, d: s1moved, id: "s1", k: "stroke", oc: 55, op: "dev-z", p: "dev-b" }])],
        replicas: { a: { device: "dev-a" } },
      },
    },
    {
      name: "restore from a stored record set and clock",
      input: {
        ops: [{ on: "a", op: "records" }, { on: "a", op: "board" }, commit("a", board([s3, s1], [t1])), commit("a", board([s3, s1], [t1b], [i1])), { on: "a", op: "records" }],
        replicas: {
          a: {
            clock: 12,
            device: "dev-a",
            saved: {
              records: [
                { c: 4, d: s1, id: "s1", k: "stroke", oc: 3, op: "dev-a", p: "dev-b" },
                { c: 11, d: s3, id: "s3", k: "stroke", oc: 1, op: "dev-b", p: "dev-b" },
                { c: 5, d: t1, id: "t1", k: "text", oc: 5, op: "dev-a", p: "dev-a" },
              ],
              tombstones: [{ c: 9, id: "s2", p: "dev-a", x: 1 }],
            },
          },
        },
      },
    },
    {
      name: "restore with a clock behind the records: the records raise it",
      input: {
        ops: [commit("a", board([s1, s2]))],
        replicas: { a: { device: "dev-a", saved: { records: [{ c: 30, d: s1, id: "s1", k: "stroke", oc: 7, op: "dev-b", p: "dev-b" }], tombstones: [{ c: 41, id: "gone", p: "dev-b", x: 1 }] } } },
      },
    },
    {
      name: "extra bytes on an item survive an edit, a delete and its undo",
      input: {
        ops: [
          merge("a", [{ c: 2, d: s1, extra: "c0ffee", id: "s1", k: "stroke", oc: 2, op: "dev-b", p: "dev-b" }], "won"),
          { as: "b1", board: board(), current: true, on: "a", op: "applyTo", won: ref("won") },
          commit("a", board([s1moved])),
          commit("a", board()),
          commit("a", board([s1moved])),
          { on: "a", op: "records" },
        ],
        replicas: { a: { device: "dev-a" } },
      },
    },
    {
      name: "a record of an unknown kind is kept, never shown and never deleted",
      input: {
        ops: [
          merge("a", [{ c: 3, id: "u1", k: "unknown", kind: 9, oc: 3, op: "dev-b", p: "dev-b", raw: "0102ff" }, { c: 4, d: s1, id: "s1", k: "stroke", oc: 4, op: "dev-b", p: "dev-b" }], "won"),
          { board: board(), current: true, on: "a", op: "applyTo", won: ref("won") },
          { on: "a", op: "board" },
          commit("a", board([s1])),
          commit("a", board()),
          { on: "a", op: "records" },
          merge("a", [{ c: 9, id: "u1", p: "dev-b", x: 1 }]),
          { on: "a", op: "records" },
        ],
        replicas: { a: { device: "dev-a" } },
      },
    },
    {
      name: "three devices converge",
      input: {
        ops: [
          commit("a", board([s1]), "a1"),
          commit("b", board([s2]), "b1"),
          commit("c", board([], [t1]), "c1"),
          merge("a", ref("b1")),
          merge("a", ref("c1")),
          merge("b", ref("c1")),
          merge("b", ref("a1")),
          merge("c", ref("a1")),
          merge("c", ref("b1")),
          { on: "a", op: "records" },
          { on: "b", op: "records" },
          { on: "c", op: "records" },
        ],
        replicas: { a: { device: "dev-a" }, b: { device: "dev-b" }, c: { device: "dev-c" } },
      },
    },
  ],
};

// ── Item-scoped undo with a replica (spec/collaboration.md §5.5) ───────

const A = "aaaaaaaaaaaaaaaa";
const B = "bbbbbbbbbbbbbbbb";
const scoped = {
  i1: image("i1", 0, 0, 100, 80),
  i1Q: image("i1", 200, 0, 100, 80),
  s1P: stroke("s1", line(0, 0, 10, 10)),
  s1Pgreen: stroke("s1", line(0, 0, 10, 10), { color: "#4caf50" }),
  s1Q: stroke("s1", line(50, 50, 60, 60)),
  s1R: stroke("s1", line(100, 0, 110, 10)),
  s1red: stroke("s1", line(0, 0, 10, 10), { color: "#e4572e" }),
  s2P: stroke("s2", line(0, 20, 10, 30)),
  s2Q: stroke("s2", line(50, 70, 60, 80)),
  s2Qred: stroke("s2", line(50, 70, 60, 80), { color: "#e4572e" }),
  s3P: stroke("s3", line(0, 40, 10, 50)),
  s3Q: stroke("s3", line(50, 90, 60, 100)),
  t1: textBox("t", 0, 0, 120, 40, "one"),
  t2: textBox("t", 0, 0, 120, 40, "one two"),
  t3: textBox("t", 0, 0, 120, 40, "one two three"),
  tB: textBox("t", 0, 0, 120, 40, "one, two"),
};
type ScopedToken = keyof typeof scoped;
const kindOf = (item: object) => ("geometry" in item ? "stroke" : "text" in item ? "text" : "image");
/** A live record of `token` stamped (c, p), created at (oc, op). */
const rec = (c: number, p: string, token: ScopedToken, oc = c, op = p) => {
  const item = scoped[token];
  return { c, d: item, id: item.id, k: kindOf(item), oc, op, p };
};
const tomb = (c: number, p: string, id: string) => ({ c, id, p, x: 1 });
const write = (strokes: ScopedToken[] = [], texts: ScopedToken[] = [], images: ScopedToken[] = []) => ({ board: tb(strokes, texts, images), op: "write" });
const typing = (texts: ScopedToken[], strokes: ScopedToken[] = []) => ({ board: tb(strokes, texts), op: "amend" });
const remote = (...records: unknown[]) => ({ op: "remote", records });
const foreign = (...records: unknown[]) => ({ op: "foreign", records });
const drawnByB = (...entries: [ScopedToken, number][]) => ({ records: entries.map(([token, c]) => rec(c, B, token)), tombstones: [] });
const scopedCase = (name: string, today: string, input: Record<string, unknown>): Case => ({
  name,
  input: { device: A, items: scoped, ...input, ...(today ? { today } : {}) },
});

const itemScoped: Group = {
  fn: "history.itemScoped",
  cases: [
    // The eight worked examples of §5.5, as written there.
    scopedCase("1. someone edits what I drew", "undo goes to step 0 and deletes s1, taking B's move with it", {
      ops: [write(["s1P"]), remote(rec(2, B, "s1Q", 1, A)), undo, redo],
    }),
    scopedCase("2. someone deletes what I drew", "s1 is removed from every step but its step stays: after the first undo k = 1 and canUndo is still true (an empty step)", {
      ops: [write(["s1P"]), write(["s1P", "s2P"]), remote(tomb(3, B, "s1")), undo, redo],
    }),
    scopedCase("3. a step with two items, one of them taken over", "the same boards (the snapshot fold replaces s2 in every step)", {
      ops: [write(["s1Q", "s2Q"]), remote(rec(5, B, "s2Qred", 2, B)), undo, redo],
      saved: drawnByB(["s1P", 1], ["s2P", 2]),
    }),
    scopedCase("4. a concurrent edit that lost", "the same: nothing is folded", {
      clock: 4,
      ops: [write(["s1Q"]), remote(rec(3, B, "s1Pgreen", 1, B)), undo],
      saved: drawnByB(["s1P", 1]),
    }),
    scopedCase("5. a remote edit between two of my steps", "the steps are [no t, \"one two\", \"one two three\"]; a second undo deletes t, B's words included", {
      ops: [write([], ["t1"]), remote(rec(2, B, "t2", 1, A)), write([], ["t3"]), undo, undo],
    }),
    scopedCase("6. the redo side", "the redo step stays: canRedo is true and redo changes nothing", {
      clock: 4,
      ops: [write(["s1Q"]), undo, remote(rec(7, B, "s1R", 1, B)), redo],
      saved: drawnByB(["s1P", 1]),
    }),
    scopedCase("7. never bring back what another device deleted", "the erase step stays: canUndo is true and undo changes nothing", {
      clock: 4,
      ops: [write([]), remote(tomb(6, B, "s1")), undo],
      saved: drawnByB(["s1P", 1]),
    }),
    scopedCase("8. foreign check without a fold", "undo goes to step 0 and deletes B's s1", {
      ops: [write(["s1P"]), foreign(rec(4, B, "s1red", 1, A)), undo, redo],
    }),

    // Edge cases.
    scopedCase("redo after a foreign edit: the step keeps its other item", "", {
      ops: [write(["s1P", "s2P"]), undo, remote(rec(5, B, "s1Q", 1, A)), redo, undo],
    }),
    scopedCase("a step made fully foreign in the middle: k moves down", "", {
      ops: [write(["s1P"]), write(["s1P", "s2P"]), write(["s1P", "s2P", "s3P"]), remote(rec(4, B, "s2Q", 2, A)), undo, undo, redo, redo],
    }),
    scopedCase("delete against a remote edit that lost: undo brings my version back", "", {
      clock: 4,
      ops: [write([]), remote(rec(3, B, "s1Q", 1, B)), undo, redo],
      saved: drawnByB(["s1P", 1]),
    }),
    scopedCase("delete against a later remote edit: the item comes back and the step goes", "", {
      clock: 4,
      ops: [write([]), remote(rec(6, B, "s1Q", 1, B)), undo],
      saved: drawnByB(["s1P", 1]),
    }),
    scopedCase("remote delete of an item I moved: undo leaves it deleted", "", {
      clock: 4,
      ops: [write(["s1Q", "s2Q"]), remote(tomb(7, B, "s1")), undo, redo],
      saved: drawnByB(["s1P", 1], ["s2P", 2]),
    }),
    scopedCase("my own records coming back change nothing", "", {
      ops: [write(["s1P"]), remote(rec(1, A, "s1P")), undo],
    }),
    scopedCase("a remote creation while I work: undo and redo never touch it", "", {
      ops: [write(["s1P"]), remote(rec(5, B, "s2P")), undo, redo, undo],
    }),
    scopedCase("grouping: a remote edit of the text being typed removes the open step", "", {
      ops: [write([], ["t1"]), typing(["t2"]), remote(rec(4, B, "tB", 1, A)), typing(["t3"]), undo, undo],
    }),
    scopedCase("grouping: a remote change elsewhere leaves the typing step alone", "", {
      ops: [write(["s1P"]), write(["s1P"], ["t1"]), typing(["t2"], ["s1P"]), remote(rec(9, B, "s2P")), undo, undo],
    }),
    scopedCase("undo after a remote change to another item of a later step", "", {
      clock: 4,
      ops: [write(["s1Q"], [], ["i1"]), write(["s1Q"], [], ["i1Q"]), remote(rec(9, B, "s1R", 1, B)), undo, undo],
      saved: drawnByB(["s1P", 1]),
    }),
  ],
};

// ── BrushPreview ───────────────────────────────────────────────────────

const look = (over: Record<string, unknown> = {}) => ({ brush: "pen", color: "#ffffff", opacity: 1, size: 8, zoom: 1, ...over });
const attach = { attached: true, op: "attach" };

const brushPreview: Group = {
  fn: "brushPreview.BrushPreview",
  cases: [
    { name: "hover before the element exists", input: { look: look(), ops: [{ op: "hover", screen: pt(100, 100) }, attach, { op: "hover", screen: pt(120, 100) }] } },
    { name: "hover, move, hide", input: { look: look(), ops: [attach, { op: "hover", screen: pt(100, 100) }, { op: "hover", screen: pt(140.5, 90.25) }, { force: false, op: "hide" }] } },
    { name: "pen: diameter is the size on screen", input: { look: look({ size: 20, zoom: 2.5 }), ops: [attach, { op: "hover", screen: pt(300, 200) }, { look: { zoom: 0.5 }, op: "setLook" }, { look: { size: 1 }, op: "setLook" }] } },
    { name: "highlighter: like pen, colour and opacity", input: { look: look({ brush: "highlighter", color: "#e4572e", opacity: 0.6, size: 30 }), ops: [attach, { op: "hover", screen: pt(300, 200) }] } },
    { name: "eraser: its own radius and look", input: { look: look({ brush: "eraser", size: 4 }), ops: [attach, { op: "hover", screen: pt(50, 60) }, { look: { size: 40 }, op: "setLook" }, { look: { zoom: 4 }, op: "setLook" }] } },
    { name: "short colour and low opacity", input: { look: look({ color: "#fa0", opacity: 0.05 }), ops: [attach, { op: "hover", screen: pt(10, 10) }] } },
    { name: "sizing with the wheel, then hide", input: { look: look(), ops: [attach, { op: "startSizing", screen: pt(200, 200) }, { force: false, op: "hide" }, { look: { size: 24 }, op: "setLook" }, { op: "stopSizing" }, { force: false, op: "hide" }] } },
    { name: "forced hide during sizing", input: { look: look(), ops: [attach, { op: "startSizing", screen: pt(200, 200) }, { force: true, op: "hide" }, { op: "hover", screen: pt(210, 200) }] } },
    { name: "pinned by the size slider at the view centre", input: { look: look({ size: 60 }), ops: [attach, { center: pt(512, 384), op: "setPinned", pinned: true }, { op: "hover", screen: pt(10, 10) }, { force: false, op: "hide" }, { look: { size: 120 }, op: "setLook" }, { center: pt(512, 384), op: "setPinned", pinned: false }, { op: "hover", screen: pt(10, 10) }] } },
    { name: "detached while shown", input: { look: look(), ops: [attach, { op: "hover", screen: pt(100, 100) }, { attached: false, op: "attach" }, { op: "hover", screen: pt(100, 100) }] } },
  ],
};

export const SEQUENCE_GROUPS: Group[] = [
  history,
  itemScoped,
  { fn: "strokeCapture.StrokeCapture", cases: captureCases() },
  holdTimer,
  stickerDigits,
  stickerDrag,
  gestures,
  recent,
  boardReplica,
  brushPreview,
];
