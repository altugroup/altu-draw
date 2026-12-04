// SPDX-License-Identifier: AGPL-3.0-or-later

import {
  board,
  circle,
  drawnArc,
  drawnPath,
  image,
  line,
  pt,
  Rng,
  square,
  stroke,
  textBox,
  type Case,
  type Group,
  type P,
} from "../samples.ts";

/**
 * Whole sessions: what the user does (pointer, wheel and key events, on a
 * clock) and what the board, camera, tool state and undo list are afterwards.
 */

type Op = Record<string, unknown>;
type Kind = "mouse" | "pen" | "touch";

const snap: Op = { op: "snapshot" };
const wait = (ms: number): Op => ({ ms, op: "advance" });
const down = (id: number, kind: Kind, x: number, y: number, extra: Op = {}): Op => ({ id, kind, op: "down", x, y, ...extra });
const move = (id: number, kind: Kind, x: number, y: number, extra: Op = {}): Op => ({ id, kind, op: "move", x, y, ...extra });
const up = (id: number, kind: Kind, x: number, y: number, extra: Op = {}): Op => ({ id, kind, op: "up", x, y, ...extra });
const key = (k: string, mods: Op = {}): Op => ({ key: k, op: "key", ...mods });
const call = (method: string, ...args: unknown[]): Op => ({ args, method, op: "call" });
const CMD = { metaKey: true };

/** Press at the first point, move through the rest (16 ms apart), lift at the last. */
function drag(id: number, kind: Kind, points: P[], extra: Op = {}): Op[] {
  const ops: Op[] = [down(id, kind, points[0].x, points[0].y, extra)];
  for (const p of points.slice(1)) ops.push(wait(16), move(id, kind, p.x, p.y, extra));
  const last = points[points.length - 1];
  ops.push(wait(16), up(id, kind, last.x, last.y, extra));
  return ops;
}

const tap = (id: number, kind: Kind, x: number, y: number, extra: Op = {}): Op[] => [down(id, kind, x, y, extra), wait(40), up(id, kind, x, y, extra)];
const path = (...points: [number, number][]) => points.map(([x, y]) => pt(x, y));

const r = new Rng("boardEngine.session");
const lineHand = drawnPath(r, [pt(200, 200), pt(500, 320)], 24, 2);
const circleHand = drawnArc(r, pt(400, 300), 90, 0, Math.PI * 2, 48, 2);
const rectHand = drawnPath(r, [pt(200, 200), pt(420, 200), pt(420, 340), pt(200, 340), pt(200, 200)], 12, 2);

const three = board([
  stroke("a", line(100, 100, 300, 100), { width: 4 }),
  stroke("b", line(100, 200, 300, 200), { width: 4 }),
  stroke("c", circle(500, 300, 60), { width: 4 }),
]);
const mixed = board(
  [stroke("a", line(100, 100, 300, 100), { width: 4 }), stroke("box", square(400, 100, 120), { width: 4 })],
  [textBox("t", 100, 300, 200, 60, "Hello")],
  [image("under", 600, 300, 200, 150, "behind", 0), image("over", 650, 350, 200, 150, "front", 0), image("top", 700, 400, 100, 100, "front", 1)]
);

const cases: Case[] = [
  { name: "open an empty board", input: { board: board(), ops: [] } },
  { name: "open a board with content, dpr 2", input: { board: mixed, ops: [], view: { dpr: 2, height: 834, width: 1194 } } },

  // ── Drawing ──
  {
    name: "mouse draws a freehand stroke",
    input: { board: board(), ops: [move(1, "mouse", 90, 90), snap, down(1, "mouse", 100, 100), move(1, "mouse", 120, 110), move(1, "mouse", 160, 105), snap, up(1, "mouse", 200, 120)] },
  },
  {
    name: "pen draws with coalesced samples",
    input: {
      board: board(),
      ops: [
        down(1, "pen", 100, 100),
        move(1, "pen", 112, 106, { coalesced: [[103, 101], [106, 103], [109, 104.5], [112, 106]] }),
        move(1, "pen", 124, 115, { coalesced: [[115, 108], [115.2, 108.1], [118, 110], [121, 112.5], [124, 115]] }),
        up(1, "pen", 125, 116),
      ],
    },
  },
  { name: "a tap leaves a dot", input: { board: board(), ops: tap(1, "mouse", 300, 300) } },
  { name: "a finger draws when Pencil-only is off", input: { board: board(), ops: drag(1, "touch", path([100, 100], [140, 130], [200, 140])) } },
  {
    name: "every shape tool, chosen with its key",
    input: {
      board: board(),
      ops: [
        key("l"), ...drag(1, "mouse", path([100, 100], [150, 120], [220, 160])),
        key("s"), ...drag(1, "mouse", path([300, 100], [340, 130], [380, 190])),
        key("c"), ...drag(1, "mouse", path([500, 150], [520, 170], [560, 180])),
        key("g"), ...drag(1, "mouse", path([100, 300], [160, 380], [220, 420])),
        key("r"), ...drag(1, "mouse", path([400, 420], [350, 380], [300, 300])),
        key("f"), ...drag(1, "mouse", path([600, 300], [640, 340], [700, 320])),
      ],
    },
  },
  { name: "a shape tool tap stores nothing", input: { board: board(), ops: [key("c"), ...tap(1, "mouse", 300, 300)] } },
  {
    name: "highlighter brush (H) with colour, size and opacity",
    input: { board: board(), ops: [key("h"), snap, call("setColor", "#e4572e"), call("setSize", 14), call("setOpacity", 0.6), ...drag(1, "pen", path([100, 100], [200, 150], [300, 120]))] },
  },
  {
    name: "highlighter brush draws with its slot's defaults; pen ink after it stays in creation order on the board",
    input: { board: board(), ops: [...drag(1, "mouse", path([100, 100], [300, 110])), key("h"), ...drag(1, "mouse", path([90, 105], [320, 108])), key("p"), ...drag(1, "mouse", path([100, 140], [300, 150]))] },
  },

  // ── Per-brush colour, size and opacity ──
  {
    name: "slots: pen → highlighter → pen restores each brush's values",
    input: {
      board: board(),
      ops: [
        call("setColor", "#2563eb"), call("setSize", 4), call("setOpacity", 0.8), snap,
        key("h"), snap,
        call("setColor", "#7ac943"), call("setSize", 30), call("setOpacity", 0.35), snap,
        key("p"), snap,
        key("h"), snap,
      ],
    },
  },
  {
    name: "slots: highlighter → text tool loads the default slot; back to Draw loads the highlighter's",
    input: { board: board(), ops: [key("h"), call("setSize", 24), snap, call("setTool", "text"), snap, call("setColor", "#e4572e"), call("setTool", "draw"), snap, key("p"), snap] },
  },
  {
    name: "slots: eraser, fill and select use the default slot",
    input: { board: board(), ops: [call("setSize", 3), key("h"), snap, key("x"), snap, key("h"), key("k"), snap, key("h"), key("v"), snap] },
  },
  {
    name: "slots: a shape key with the highlighter chosen keeps the highlighter slot",
    input: { board: board(), ops: [key("h"), call("setTool", "select"), snap, key("l"), snap, ...drag(1, "mouse", path([100, 100], [300, 200]))] },
  },
  {
    name: "size and opacity are clamped",
    input: { board: board(), ops: [call("setSize", 9999), call("setOpacity", 0), snap, call("setSize", 0), call("setOpacity", 5), ...drag(1, "mouse", path([100, 100], [200, 150]))] },
  },
  {
    name: "drawing on a panned, zoomed camera",
    input: { board: board(), ops: [call("setCamera", { x: -200, y: 50, zoom: 2.5 }), ...drag(1, "mouse", path([100, 100], [100.5, 100], [101, 100], [103, 100], [150, 140]))] },
  },
  { name: "right mouse button does not draw", input: { board: board(), ops: drag(1, "mouse", path([100, 100], [200, 150]), { button: 2, buttons: 2 }) } },
  {
    name: "the pointer leaves the canvas mid-stroke (mouse)",
    input: { board: board(), ops: [down(1, "mouse", 100, 100), move(1, "mouse", 150, 120), { id: 1, kind: "mouse", op: "leave", x: 0, y: 130 }, move(1, "mouse", 300, 300), up(1, "mouse", 300, 300)] },
  },
  {
    name: "pointercancel ends the stroke without a lift point",
    input: { board: board(), ops: [down(1, "pen", 100, 100), move(1, "pen", 150, 120), { id: 1, kind: "pen", op: "cancel", x: 400, y: 400 }] },
  },
  {
    name: "a second pen press while one is open is ignored",
    input: { board: board(), ops: [down(1, "pen", 100, 100), move(1, "pen", 150, 120), down(2, "pen", 400, 400), move(2, "pen", 450, 450), up(2, "pen", 450, 450), up(1, "pen", 160, 130)] },
  },
  {
    name: "finishOpenActions ends a stroke in progress",
    input: { board: board(), ops: [down(1, "mouse", 100, 100), move(1, "mouse", 150, 120), call("finishOpenActions"), snap, move(1, "mouse", 300, 300), up(1, "mouse", 300, 300)] },
  },

  // ── Hold-to-snap ──
  {
    name: "hold-to-snap: a line that then follows the pen",
    input: {
      board: board(),
      ops: [down(1, "pen", lineHand[0].x, lineHand[0].y), ...lineHand.slice(1).flatMap((p) => [wait(8), move(1, "pen", p.x, p.y)]), snap, wait(499), snap, wait(1), snap, move(1, "pen", 520, 300), wait(700), up(1, "pen", 540, 280)],
    },
  },
  {
    name: "hold-to-snap: a circle whose rim follows the pen",
    input: {
      board: board(),
      ops: [down(1, "pen", circleHand[0].x, circleHand[0].y), ...circleHand.slice(1).flatMap((p) => [wait(8), move(1, "pen", p.x, p.y)]), wait(600), snap, move(1, "pen", 520, 300), up(1, "pen", 520, 300)],
    },
  },
  {
    name: "hold-to-snap: a rectangle is frozen",
    input: {
      board: board(),
      ops: [down(1, "mouse", rectHand[0].x, rectHand[0].y), ...rectHand.slice(1).flatMap((p) => [wait(8), move(1, "mouse", p.x, p.y)]), wait(600), snap, move(1, "mouse", 300, 300), up(1, "mouse", 300, 300)],
    },
  },
  {
    name: "hold-to-snap: jitter while holding does not restart the wait",
    input: {
      board: board(),
      ops: [down(1, "pen", lineHand[0].x, lineHand[0].y), ...lineHand.slice(1).flatMap((p) => [wait(8), move(1, "pen", p.x, p.y)]), wait(200), move(1, "pen", 501, 321), wait(200), move(1, "pen", 499.5, 319), wait(100), snap, up(1, "pen", 500, 320)],
    },
  },
  {
    name: "hold-to-snap: lifting before 500 ms keeps the freehand stroke",
    input: { board: board(), ops: [down(1, "pen", 200, 200), wait(16), move(1, "pen", 300, 240), wait(16), move(1, "pen", 400, 280), wait(450), up(1, "pen", 400, 280), wait(500)] },
  },
  {
    name: "hold-to-snap: moving away, coming back near the start and holding is not a start hold",
    input: { board: board(), ops: [down(1, "pen", 200, 200), wait(16), move(1, "pen", 260, 200), wait(16), move(1, "pen", 202, 200), wait(600), snap, move(1, "pen", 300, 300), up(1, "pen", 300, 300)] },
  },

  // ── Hold at stroke start → straight line ──
  {
    name: "start hold (pen): a line from the first point that follows the pen",
    input: {
      board: board(),
      ops: [down(1, "pen", 200, 200), wait(8), move(1, "pen", 201, 201), wait(8), move(1, "pen", 203, 199), wait(499), snap, wait(1), snap, move(1, "pen", 300, 250), wait(16), move(1, "pen", 420, 300), snap, wait(600), up(1, "pen", 430, 305)],
    },
  },
  {
    name: "start hold (mouse): line, then the lift point is the end",
    input: { board: board(), ops: [down(1, "mouse", 100, 100), wait(600), snap, move(1, "mouse", 140, 300), up(1, "mouse", 150, 320)] },
  },
  {
    name: "start hold (finger, Pencil-only off): line",
    input: { board: board(), ops: [down(1, "touch", 400, 300), wait(600), move(1, "touch", 600, 300), up(1, "touch", 600, 300)] },
  },
  {
    name: "start hold, lift without moving away: the dot is kept",
    input: { board: board(), ops: [down(1, "pen", 300, 300), wait(600), snap, up(1, "pen", 301, 300)] },
  },
  {
    name: "start hold, move away and come back before lifting: shorter than 6 px stores the freehand points",
    input: { board: board(), ops: [down(1, "pen", 300, 300), wait(8), move(1, "pen", 302, 301), wait(600), move(1, "pen", 360, 300), wait(16), move(1, "pen", 304, 302), up(1, "pen", 304, 302)] },
  },
  {
    name: "start hold, then pointercancel: the line to the last position",
    input: { board: board(), ops: [down(1, "pen", 300, 300), wait(600), move(1, "pen", 360, 340), { id: 1, kind: "pen", op: "cancel", x: 600, y: 600 }] },
  },
  {
    name: "start hold, then pointercancel at the start: the dot",
    input: { board: board(), ops: [down(1, "pen", 300, 300), wait(600), { id: 1, kind: "pen", op: "cancel", x: 600, y: 600 }] },
  },
  {
    name: "start hold when zoomed in: 6 screen px, not 6 board units",
    input: { board: board(), ops: [call("setCamera", { x: 0, y: 0, zoom: 4 }), down(1, "pen", 200, 200), wait(8), move(1, "pen", 205, 200), wait(600), snap, move(1, "pen", 400, 200), up(1, "pen", 400, 200)] },
  },
  {
    name: "start hold with the highlighter: a highlighter line",
    input: { board: board(), ops: [key("h"), down(1, "pen", 200, 200), wait(600), move(1, "pen", 500, 210), up(1, "pen", 500, 210)] },
  },
  {
    name: "start hold: the snap does not re-arm",
    input: { board: board(), ops: [down(1, "pen", 200, 200), wait(600), move(1, "pen", 400, 200), wait(16), move(1, "pen", 400, 400), wait(600), snap, move(1, "pen", 200, 400), up(1, "pen", 200, 400)] },
  },
  {
    name: "hold-to-snap does not apply to shape tools",
    input: { board: board(), ops: [key("s"), down(1, "mouse", 200, 200), move(1, "mouse", 300, 260), wait(2000), snap, up(1, "mouse", 300, 260)] },
  },

  // ── Eraser ──
  {
    name: "eraser: sweep removes whole strokes; one undo step",
    input: { board: three, ops: [key("x"), down(1, "mouse", 200, 60), move(1, "mouse", 200, 110), snap, move(1, "mouse", 200, 240), up(1, "mouse", 200, 240), snap, key("z", CMD), snap, key("z", { ...CMD, shiftKey: true })] },
  },
  { name: "eraser: a miss changes nothing", input: { board: three, ops: [key("x"), ...drag(1, "mouse", path([700, 600], [800, 650], [900, 700]))] } },
  { name: "eraser: a tap on a stroke", input: { board: three, ops: [key("x"), ...tap(1, "pen", 440, 300)] } },
  {
    name: "eraser: bigger brush, bigger reach",
    input: { board: three, ops: [key("x"), call("setSize", 120), move(1, "mouse", 200, 150), snap, ...tap(1, "mouse", 200, 150)] },
  },
  {
    name: "eraser: fast move between samples still catches the stroke",
    input: { board: three, ops: [key("x"), down(1, "pen", 50, 150), move(1, "pen", 350, 50), up(1, "pen", 350, 50)] },
  },
  {
    name: "eraser: the pass ends on pointercancel and is kept",
    input: { board: three, ops: [key("x"), down(1, "pen", 200, 60), move(1, "pen", 200, 110), { id: 1, kind: "pen", op: "cancel", x: 200, y: 110 }] },
  },

  {
    name: "eraser: a sweep removes a stroke and a text box, never an image; one undo step",
    input: { board: mixed, ops: [key("x"), down(1, "mouse", 200, 60), move(1, "mouse", 200, 330), snap, move(1, "mouse", 720, 420), up(1, "mouse", 720, 420), snap, key("z", CMD), snap, key("z", { ...CMD, shiftKey: true })] },
  },
  { name: "eraser: a tap on a text box removes the whole box", input: { board: mixed, ops: [key("x"), ...tap(1, "pen", 290, 350), snap, key("z", CMD)] } },
  {
    name: "eraser: erasing the text box being edited ends the editing",
    input: { board: mixed, ops: [key("x"), call("setEditingText", "t"), snap, ...tap(1, "mouse", 150, 330), snap, key("z", CMD)] },
  },
  {
    name: "eraser: a palm's sweep puts the text box back",
    input: { board: mixed, ops: [key("x"), down(5, "touch", 150, 280), move(5, "touch", 150, 330), snap, down(1, "pen", 900, 100), up(1, "pen", 900, 100), up(5, "touch", 150, 330)] },
  },

  // ── Fingers, palm, Pencil ──
  {
    name: "palm rejection: the pen discards a finger's stroke in progress",
    input: { board: board(), ops: [down(5, "touch", 600, 500), move(5, "touch", 610, 505), snap, down(1, "pen", 200, 200), snap, move(5, "touch", 630, 520), move(1, "pen", 260, 230), up(5, "touch", 630, 520), up(1, "pen", 300, 240)] },
  },
  {
    name: "the first pen press turns Pencil-only on",
    input: { board: board(), ops: [...drag(1, "pen", path([100, 100], [200, 140])), snap, ...drag(2, "touch", path([300, 300], [340, 360])), snap, wait(10000)] },
  },
  {
    name: "Pencil-only was turned off by the user: a pen press leaves it off",
    input: { board: board(), ops: [...drag(1, "pen", path([100, 100], [200, 140])), ...drag(2, "touch", path([300, 300], [340, 360]))], pencilOnly: { enabled: false, penSeen: true, userChose: true } },
  },
  {
    name: "Pencil-only: one finger pans, the pen draws",
    input: { board: three, ops: [...drag(2, "touch", path([300, 300], [340, 360], [380, 300])), snap, ...drag(1, "pen", path([100, 100], [200, 140]))], pencilOnly: { enabled: true, penSeen: true, userChose: false }, touchscreen: true },
  },
  {
    name: "two fingers pinch; the first finger's stroke is dropped",
    input: {
      board: board(),
      ops: [down(1, "touch", 400, 300), move(1, "touch", 410, 305), snap, down(2, "touch", 600, 300), snap, move(1, "touch", 350, 300), move(2, "touch", 650, 300), snap, up(1, "touch", 350, 300), move(2, "touch", 700, 350), up(2, "touch", 700, 350)],
    },
  },
  {
    name: "pinch on a zoomed camera, then draw with the pen",
    input: {
      board: three,
      ops: [call("setCamera", { x: 100, y: -40, zoom: 0.5 }), down(1, "touch", 200, 200), down(2, "touch", 500, 600), move(1, "touch", 275, 300), move(2, "touch", 425, 500), up(2, "touch", 425, 500), up(1, "touch", 275, 300), snap, ...drag(3, "pen", path([100, 100], [200, 140]))],
      pencilOnly: { enabled: true, penSeen: true, userChose: false },
    },
  },
  {
    name: "a pen stroke is not disturbed by fingers landing",
    input: { board: board(), ops: [down(1, "pen", 100, 100), move(1, "pen", 150, 120), down(2, "touch", 500, 500), down(3, "touch", 600, 500), move(3, "touch", 700, 500), move(1, "pen", 200, 130), up(2, "touch", 500, 500), up(3, "touch", 700, 500), up(1, "pen", 220, 140)] },
  },

  // ── Camera ──
  {
    name: "modifier-drag pans (mouse with Shift)",
    input: { board: three, ops: [down(1, "mouse", 300, 300, { shiftKey: true }), move(1, "mouse", 340, 280, { shiftKey: true }), move(1, "mouse", 400, 250, { shiftKey: true }), up(1, "mouse", 400, 250, { shiftKey: true })] },
  },
  {
    name: "wheel: pan, zoom, brush size",
    input: {
      board: board(),
      ops: [
        { deltaX: 30, deltaY: 120, op: "wheel", x: 400, y: 300 }, snap,
        { ctrlKey: true, deltaY: -100, op: "wheel", x: 400, y: 300 }, snap,
        { deltaY: 240, metaKey: true, op: "wheel", x: 100, y: 500 }, snap,
        { deltaMode: 1, deltaY: 3, op: "wheel", x: 400, y: 300 }, snap,
        { deltaMode: 2, deltaY: -1, op: "wheel", x: 400, y: 300 }, snap,
        { altKey: true, deltaY: 100, op: "wheel", x: 400, y: 300 }, snap,
        { altKey: true, deltaY: -100, op: "wheel", shiftKey: true, x: 420, y: 300 }, snap,
        { key: "Alt", op: "key", up: true },
      ],
    },
  },
  {
    name: "zoom limits, zoomAt, home, resize",
    input: {
      board: board(),
      ops: [call("zoomAt", pt(200, 100), 4), snap, call("zoomAtCenter", 0.25), snap, call("zoomAt", pt(0, 0), 1e9), snap, call("zoomAtCenter", 0), snap, key("o"), snap, call("centerOn", pt(1000, -500)), snap, { height: 600, op: "resize", width: 800 }, snap, { dpr: 3, height: 1024, op: "resize", width: 768 }],
    },
  },

  // ── Fill ──
  {
    name: "fill: inside a closed shape, outside, same colour again, undo",
    input: {
      board: mixed,
      ops: [key("k"), call("setColor", "#2563eb"), ...tap(1, "mouse", 460, 160), snap, ...tap(1, "mouse", 460, 160), snap, ...tap(1, "mouse", 900, 700), snap, call("setColor", "#e4572e"), ...tap(1, "pen", 470, 170), snap, key("z", CMD), key("z", CMD)],
    },
  },
  { name: "fill: a press on empty board lets a finger pan", input: { board: mixed, ops: [key("k"), ...drag(1, "touch", path([900, 600], [860, 560], [800, 500]))] } },

  // ── Select ──
  {
    name: "select: press a stroke and drag it",
    input: { board: three, ops: [key("v"), down(1, "mouse", 200, 101), snap, move(1, "mouse", 230, 141), snap, move(1, "mouse", 260, 181), up(1, "mouse", 260, 181), snap, key("z", CMD)] },
  },
  {
    name: "select: dragging at zoom 2 moves by half as many board units",
    input: { board: three, ops: [call("setCamera", { x: 0, y: 0, zoom: 2 }), key("v"), ...drag(1, "pen", path([400, 200], [460, 260]))] },
  },
  { name: "select: a press without movement selects and adds no undo step", input: { board: three, ops: [key("v"), ...tap(1, "mouse", 200, 200)] } },
  {
    name: "select: marquee picks what it touches; Backspace deletes; undo",
    input: { board: three, ops: [key("v"), down(1, "mouse", 50, 50), move(1, "mouse", 200, 150), snap, move(1, "mouse", 350, 250), up(1, "mouse", 350, 250), snap, key("Backspace"), snap, key("z", CMD)] },
  },
  { name: "select: marquee over nothing clears the selection", input: { board: three, ops: [key("v"), call("select", ["a", "b"]), snap, ...drag(1, "mouse", path([700, 500], [800, 600]))] } },
  {
    name: "select: a cancelled move goes back",
    input: { board: three, ops: [key("v"), down(1, "pen", 200, 101), move(1, "pen", 260, 181), snap, { id: 1, kind: "pen", op: "cancel", x: 260, y: 181 }] },
  },
  {
    name: "select: text and images can be picked and moved together",
    input: { board: mixed, ops: [key("v"), ...drag(1, "mouse", path([50, 250], [900, 600])), snap, { action: "start", ids: ["t", "under", "over", "top"], op: "edit" }, { action: "move", dx: 40, dy: -30, op: "edit" }, snap, { action: "finish", op: "edit" }] },
  },
  {
    name: "selection frame: scale about a corner, then cancel another",
    input: {
      board: three,
      ops: [key("v"), call("select", ["a", "c"]), { action: "start", ids: ["a", "c"], op: "edit" }, { action: "scale", factor: 1.5, op: "edit", origin: pt(98, 98) }, { action: "scale", factor: 2, op: "edit", origin: pt(98, 98) }, { action: "finish", op: "edit" }, snap, { action: "start", ids: ["b"], op: "edit" }, { action: "move", dx: 500, dy: 500, op: "edit" }, snap, { action: "cancel", op: "edit" }],
    },
  },
  {
    name: "Escape clears the selection and keeps the tool",
    input: { board: three, ops: [key("v"), call("select", ["a"]), key("Escape"), snap, key("Escape"), snap, key("Escape")] },
  },
  {
    name: "copy, paste at the pointer, cut",
    input: {
      board: three,
      ops: [key("v"), call("select", ["a", "c"]), { op: "copy" }, move(1, "mouse", 700, 500), { op: "paste" }, snap, { op: "paste", text: "not from the board" }, { cut: true, op: "copy" }, snap, wait(5000), { op: "paste" }],
    },
  },
  {
    name: "copy with nothing selected does nothing",
    input: { board: three, ops: [key("v"), { op: "copy" }, key("d"), call("select", ["a"]), { op: "copy" }] },
  },
  {
    name: "placeContent: a sticker lands centred and selected",
    input: {
      board: mixed,
      ops: [
        {
          center: pt(300, 500),
          fn: "placeContent",
          op: "content",
          source: { height: 100, images: [image("si", 0, 0, 50, 50, "front", 7), image("sb", 10, 10, 50, 50, "behind", 3)], strokes: [stroke("ss", line(0, 0, 200, 100))], texts: [textBox("st", 20, 20, 100, 40, "sticker")], width: 200 },
        },
        snap,
        key("z", CMD),
      ],
    },
  },

  // ── Text ──
  {
    name: "text: T makes a box at the pointer; typing becomes one undo step",
    input: {
      board: board(),
      ops: [
        key("t"), snap,
        { fn: "setText", id: "new-1", op: "content", text: "H" }, wait(100),
        { fn: "setText", id: "new-1", op: "content", text: "He" }, wait(100),
        { fn: "setText", id: "new-1", op: "content", text: "Hey" }, snap,
        wait(3000), snap,
        { fn: "setText", id: "new-1", op: "content", text: "Hey there" },
        { fn: "growText", height: 96, id: "new-1", op: "content" }, snap,
        call("setEditingText", null), snap,
        key("z", CMD), snap, key("z", CMD), snap, key("z", CMD),
      ],
    },
  },
  {
    name: "text tool: a press makes a box at the press; the next press ends editing",
    input: { board: board(), ops: [call("setTool", "text"), ...tap(1, "mouse", 300, 200), snap, { fn: "setText", id: "new-1", op: "content", text: "note" }, ...tap(1, "mouse", 600, 500), snap, ...tap(1, "mouse", 600, 500)] },
  },
  {
    name: "text: a box left blank is removed",
    input: { board: board(), ops: [call("setTool", "text"), ...tap(1, "pen", 300, 200), snap, call("setEditingText", null), snap, key("z", CMD)] },
  },
  {
    name: "text: Escape ends editing and keeps the text",
    input: { board: board(), ops: [call("setTool", "text"), ...tap(1, "mouse", 300, 200), { fn: "setText", id: "new-1", op: "content", text: "kept" }, key("Escape"), snap, key("Escape"), snap, key("d")] },
  },
  {
    name: "text: size and colour come from the brush; zoom scales the box",
    input: { board: board(), ops: [call("setColor", "#e4572e"), call("setSize", 10), call("setCamera", { x: 0, y: 0, zoom: 4 }), { at: pt(50, 60), fn: "createTextAt", op: "content" }, { fn: "setText", id: "new-1", op: "content", text: "big" }] },
  },
  {
    name: "text: delete the box being edited",
    input: { board: mixed, ops: [{ fn: "activateAt", op: "content", point: pt(150, 320) }, snap, { fn: "setText", id: "t", op: "content", text: "Hello!" }, { fn: "deleteActive", op: "content" }, snap, key("z", CMD)] },
  },
  {
    name: "text: growText only grows",
    input: { board: mixed, ops: [{ fn: "growText", height: 40, id: "t", op: "content" }, snap, { fn: "growText", height: 60.005, id: "t", op: "content" }, snap, { fn: "growText", height: 120, id: "t", op: "content" }, wait(3000)] },
  },

  // ── Images, activation ──
  {
    name: "double-click an image: the first click's dot goes, the image is active; the next press only deactivates",
    input: { board: mixed, ops: [...tap(1, "mouse", 620, 320), down(1, "mouse", 620, 320, { detail: 2 }), up(1, "mouse", 620, 320), { op: "dblclick", x: 620, y: 320 }, snap, ...drag(1, "mouse", path([100, 500], [200, 550])), snap, ...drag(1, "mouse", path([100, 500], [200, 550]))] },
  },
  {
    name: "active image: layer keys and Delete",
    input: {
      board: mixed,
      ops: [{ fn: "activateAt", op: "content", point: pt(720, 420) }, snap, key("["), snap, key("["), snap, key("["), snap, key("]"), key("]"), key("]"), key("]"), snap, key("Delete"), snap, key("z", CMD)],
    },
  },
  {
    name: "double-click on text starts editing it",
    input: { board: mixed, ops: [down(1, "mouse", 150, 320, { detail: 2 }), up(1, "mouse", 150, 320), { op: "dblclick", x: 150, y: 320 }] },
  },
  {
    name: "double-click on empty board draws two dots and activates nothing",
    input: { board: mixed, ops: [...tap(1, "mouse", 100, 600), down(1, "mouse", 100, 600, { detail: 2 }), up(1, "mouse", 100, 600), { op: "dblclick", x: 100, y: 600 }] },
  },
  {
    name: "Pencil double-tap on an image activates it and removes the two dots",
    input: { board: mixed, ops: [...tap(1, "pen", 620, 320), snap, wait(200), ...tap(1, "pen", 622, 321), snap, key("z", CMD)] },
  },
  {
    name: "Pencil double-tap on text starts editing",
    input: { board: mixed, ops: [...tap(1, "pen", 150, 320), wait(200), ...tap(1, "pen", 151, 322)] },
  },
  {
    name: "two Pencil taps too far apart in time are just dots",
    input: { board: mixed, ops: [...tap(1, "pen", 620, 320), wait(900), ...tap(1, "pen", 622, 321)] },
  },
  {
    name: "a press the UI consumed does not draw",
    input: { board: board(), ops: [{ op: "set", pressConsumed: true }, ...drag(1, "mouse", path([100, 100], [200, 150])), snap, ...drag(1, "mouse", path([100, 100], [200, 150]))] },
  },

  // ── Undo, clear, remote ──
  {
    name: "undo, redo, and drawing after undo",
    input: {
      board: board(),
      ops: [
        ...drag(1, "mouse", path([100, 100], [200, 100])), ...drag(1, "mouse", path([100, 200], [200, 200])), ...drag(1, "mouse", path([100, 300], [200, 300])), snap,
        key("z", CMD), key("z", { ctrlKey: true }), snap, key("y", { ctrlKey: true }), snap, key("Z", { ...CMD, shiftKey: true }), key("z", { ...CMD, shiftKey: true }), snap,
        key("z", CMD), key("z", CMD), ...drag(1, "mouse", path([100, 400], [200, 400])), snap, key("z", { ...CMD, shiftKey: true }),
      ],
    },
  },
  { name: "undo with nothing to undo", input: { board: three, ops: [key("z", CMD), call("undo"), call("redo")] } },
  { name: "clear the board, undo", input: { board: mixed, ops: [call("select", ["a"]), call("clearBoard"), snap, call("clearBoard"), snap, key("z", CMD)] } },
  {
    name: "remote change while drawing: the stroke is kept and undo spares the remote ink",
    input: {
      board: three,
      ops: [down(1, "pen", 600, 100), move(1, "pen", 650, 130), { op: "remote", strokes: [stroke("far", line(0, 500, 300, 500))] }, snap, move(1, "pen", 700, 140), up(1, "pen", 700, 140), snap, key("z", CMD), snap, key("z", CMD)],
    },
  },
  {
    name: "remote removes a selected stroke and edits another",
    input: { board: three, ops: [key("v"), call("select", ["a", "b"]), { op: "remote", remove: ["a"], strokes: [stroke("b", line(100, 220, 300, 220), { width: 4 })] }, snap, key("Backspace"), key("z", CMD)] },
  },
  {
    // Was "remote item only for the current step (your own item echoed back)": the
    // engine now folds with current = true into every step (collaboration §5.3), so
    // onlyCurrent makes no difference and undo keeps the remote text box.
    name: "a remote item marked onlyCurrent is folded into every step: undo keeps it",
    input: { board: board(), ops: [...drag(1, "mouse", path([100, 100], [200, 100])), { onlyCurrent: true, op: "remote", texts: [textBox("rt", 400, 400, 100, 40, "remote")] }, snap, key("z", CMD), snap, key("z", { ...CMD, shiftKey: true })] },
  },
  // Item-scoped undo (collaboration §5.5) through the engine.
  {
    name: "item-scoped undo, example 1: a remote edit of my stroke leaves nothing to undo",
    input: { board: board(), ops: [...drag(1, "mouse", path([100, 100], [200, 100])), snap, { op: "remote", strokes: [stroke("new-1", line(100, 300, 200, 300), { width: 6 })] }, snap, key("z", CMD), snap] },
  },
  {
    name: "item-scoped undo, example 2: a remote delete of my stroke removes its step",
    input: {
      board: board(),
      ops: [...drag(1, "mouse", path([100, 100], [200, 100])), ...drag(1, "mouse", path([100, 200], [200, 200])), { op: "remote", remove: ["new-1"] }, snap, key("z", CMD), snap, key("z", CMD), key("z", { ...CMD, shiftKey: true }), snap],
    },
  },
  {
    name: "item-scoped undo, example 5: a remote edit between two typing sessions is kept",
    input: {
      board: board(),
      ops: [
        call("setTool", "text"), ...tap(1, "mouse", 300, 200), { fn: "setText", id: "new-1", op: "content", text: "one" }, wait(1100), snap,
        { op: "remote", texts: [textBox("new-1", 300, 200, 200, 40, "one two")] }, snap,
        { fn: "setText", id: "new-1", op: "content", text: "one two three" }, wait(1100), snap, key("z", CMD), snap, key("z", CMD),
      ],
    },
  },
  {
    name: "remote change during an eraser pass",
    input: { board: three, ops: [key("x"), down(1, "pen", 200, 60), move(1, "pen", 200, 110), { op: "remote", strokes: [stroke("far", line(0, 500, 300, 500))] }, snap, move(1, "pen", 200, 240), up(1, "pen", 200, 240), snap, key("z", CMD)] },
  },

  // ── Keys ──
  {
    name: "tool, brush and shape keys",
    input: {
      board: board(),
      ops: [key("v"), snap, key("k"), snap, key("d"), key("x"), snap, key("n"), key("g"), snap, key("p"), key("f"), key("?", { shiftKey: true }), snap, key("7"), key("q"), key("v", { altKey: true }), key("V", { shiftKey: true }), key("c", CMD), key("["), key("Backspace"), call("toggleGrid"), call("toggleLatex")],
    },
  },
  {
    name: "notices are shown and dismissed",
    input: { board: board(), ops: [call("showNotice", "Saved"), snap, wait(60000), snap, call("showNotice", "Again"), call("dismissNotice")] },
  },
];

export const SESSION_GROUPS: Group[] = [
  { fn: "boardEngine.constants", cases: [{ name: "values", input: {} }] },
  { fn: "boardEngine.session", cases },
];
