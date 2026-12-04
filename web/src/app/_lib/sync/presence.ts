// SPDX-License-Identifier: AGPL-3.0-or-later

import { clampZoom, fitRect, MAX_ZOOM, type Camera } from "../board/camera";
import { realClock, type Clock, type PresenceState, type RealtimeTuning } from "./realtime";

/**
 * The pure rules of presence (spec/collaboration.md §4.3 `cursor`, §4.6,
 * §6.1, §6.2, §7.1): who may edit right now, who holds a text box, the
 * avatar stack, when a `cursor` is sent, when a presence `track` goes, how
 * cursors and viewport outlines are shown, the overview's map and the
 * follow camera. No I/O; the live board (`store/liveBoard.ts`) drives them.
 * The logic vectors in fixtures/logic/presence/ pin every function here.
 */

/** A presence entry with its key (`<userId>:<deviceId>`, §4.1). */
export type PresenceEntry = Pick<PresenceState, "deviceId" | "editingTextId" | "role" | "since" | "userId"> & { key: string };

export const presenceKey = (entry: { deviceId: string; userId: string }) => `${entry.userId}:${entry.deviceId}`;

/** Code-unit order is byte order for the ASCII keys (uuid, ':', hex). */
const byKey = (a: string, b: string) => (a < b ? -1 : a > b ? 1 : 0);

type Person = { firstKey: string; owner: boolean; since: number; userId: string };

/** Entries grouped by person: the earliest `since` (ties: the smaller key), owner when any entry says so. */
function people(entries: readonly PresenceEntry[]): Person[] {
  const out = new Map<string, Person>();
  for (const entry of entries) {
    const person = out.get(entry.userId);
    if (!person) {
      out.set(entry.userId, { firstKey: entry.key, owner: entry.role === "owner", since: entry.since, userId: entry.userId });
      continue;
    }
    if (entry.role === "owner") person.owner = true;
    if (entry.since < person.since || (entry.since === person.since && byKey(entry.key, person.firstKey) < 0)) {
      person.since = entry.since;
      person.firstKey = entry.key;
    }
  }
  return [...out.values()];
}

/** The owner first, then by earliest `since`, ties by presence key. */
const personOrder = (a: Person, b: Person) =>
  a.owner !== b.owner ? (a.owner ? -1 : 1) : a.since - b.since || byKey(a.firstKey, b.firstKey);

// ── Live editors (§6.1) ─────────────────────────────────────────────────

/**
 * The people allowed to edit right now: among the entries with role owner
 * or editor (this device's own included), grouped by user, the owner first,
 * then the others by earliest `since` (ties: presence key), at most `max`.
 */
export function liveEditors(entries: readonly PresenceEntry[], max: number): string[] {
  const editing = entries.filter((entry) => entry.role === "owner" || entry.role === "editor");
  return people(editing)
    .sort(personOrder)
    .slice(0, Math.max(0, Math.floor(max)))
    .map((person) => person.userId);
}

/** Whether `userId` (an editor) is past the live-editor limit: the board is read-only for it. */
export function pastEditorLimit(entries: readonly PresenceEntry[], userId: string, max: number): boolean {
  const own = entries.filter((entry) => entry.userId === userId);
  if (!own.some((entry) => entry.role === "editor" || entry.role === "owner")) return false;
  return !liveEditors(entries, max).includes(userId);
}

// ── Text box soft lock (§6.2) ───────────────────────────────────────────

/**
 * Who else has `textId` open for editing: another presence entry (another
 * person, or this person on another device) than `selfKey`. With several,
 * the earliest `since`, ties by key. Null when the box is free.
 */
export function softLock(entries: readonly PresenceEntry[], textId: string, selfKey: string): { key: string; userId: string } | null {
  const holders = entries
    .filter((entry) => entry.key !== selfKey && entry.editingTextId === textId)
    .sort((a, b) => a.since - b.since || byKey(a.key, b.key));
  return holders[0] ? { key: holders[0].key, userId: holders[0].userId } : null;
}

// ── The avatar stack (§6.1) ─────────────────────────────────────────────

export const AVATARS_SHOWN = 5;

/** The people in the stack, this person left out: the owner first, then by `since`; at most 5, then "+n". */
export function avatarStack(entries: readonly PresenceEntry[], selfUserId: string, shown = AVATARS_SHOWN): { more: number; shown: string[] } {
  const ordered = people(entries.filter((entry) => entry.userId !== selfUserId)).sort(personOrder).map((person) => person.userId);
  return { more: Math.max(0, ordered.length - shown), shown: ordered.slice(0, shown) };
}

// ── Tracking presence (§4.6) ────────────────────────────────────────────

/** The fields of an entry compared to decide whether a `track` is needed (everything). */
const sameFields = (a: object | null, b: object | null) => JSON.stringify(a) === JSON.stringify(b);

/**
 * `track` only when a field changed, at most once per `PRESENCE_MIN_MS`:
 * the first change goes at once (leading edge); later ones within the
 * interval fold into one call at the mark, and none goes when the entry is
 * back to what was last tracked by then.
 */
export class PresenceThrottle<T extends object> {
  private lastAt = -Infinity;
  private last: T | null = null;
  private pending: T | null = null;
  private timer: unknown = null;

  constructor(
    private readonly track: (presence: T) => void,
    private readonly minMs: () => number,
    private readonly clock: Clock = realClock
  ) {}

  /** The entry as tracked at join (no call: the join carries it). */
  joined(presence: T) {
    this.last = presence;
    this.lastAt = this.clock.now();
    this.pending = null;
    if (this.timer !== null) this.clock.clear(this.timer);
    this.timer = null;
  }

  set(presence: T) {
    if (this.timer !== null) {
      this.pending = presence;
      return;
    }
    if (sameFields(presence, this.last)) return;
    const wait = this.lastAt + this.minMs() - this.clock.now();
    if (wait <= 0) {
      this.send(presence);
      return;
    }
    this.pending = presence;
    this.timer = this.clock.later(() => {
      this.timer = null;
      const next = this.pending;
      this.pending = null;
      if (next && !sameFields(next, this.last)) this.send(next);
    }, wait);
  }

  private send(presence: T) {
    this.last = presence;
    this.lastAt = this.clock.now();
    this.track(presence);
  }

  dispose() {
    if (this.timer !== null) this.clock.clear(this.timer);
    this.timer = null;
    this.pending = null;
  }
}

// ── Sending `cursor` (§4.3) ─────────────────────────────────────────────

export type View = { h: number; w: number; x: number; y: number };
export type Tip = { hover: boolean; x: number; y: number };
export type CursorMessage = { key: string; tip: Tip | null; v: 1; view: View; x: number | null; y: number | null };

/** When this device may send cursors at all. */
export type CursorGate = {
  /** Other presence entries on the channel. */
  others: number;
  /** Presence entries on the channel, this one included. */
  room: number;
  /** Owner or editor with access `ok` (viewers and paused editors cannot broadcast). */
  canBroadcast: boolean;
  visible: boolean;
  /** A stroke is in progress and streamed as `live`: the cursor rides in it (phase 3). */
  drawing?: boolean;
  /** Someone follows this device (§7.1): no room limit, every camera change goes, also with an idle or absent pointer. */
  leading?: boolean;
};

const round3 = (value: number) => Math.round(value * 1000) / 1000;
const roundView = (view: View): View => ({ h: round3(view.h), w: round3(view.w), x: round3(view.x), y: round3(view.y) });

/**
 * Whether the gate lets cursors through (§4.3): others present, visible,
 * may broadcast, room ≤ `CURSOR_ROOM_MAX`, and no stroke streamed as `live`
 * right now (while drawing, the cursor rides in `live`).
 */
export function cursorAllowed(gate: CursorGate, tuning: Pick<RealtimeTuning, "CURSOR_ROOM_MAX">): boolean {
  return gate.canBroadcast && gate.visible && gate.others > 0 && (gate.leading === true || gate.room <= tuning.CURSOR_ROOM_MAX) && !gate.drawing;
}

/**
 * The `cursor` messages of one device: at most `CURSOR_HZ` a second, only
 * after the pointer moved `CURSOR_MIN_MOVE_PX` screen px since the last one
 * sent (or it left or came back to the board, or the camera changed), and
 * not once the pointer has been still for `CURSOR_IDLE_MS`; only while the
 * gate allows. A change inside the interval goes at the interval's mark.
 */
export class CursorSender {
  private screen: { x: number; y: number } | null = null;
  private board: { x: number; y: number } | null = null;
  private tip: Tip | null = null;
  private view: View | null = null;
  private movedAt = -Infinity;
  private lastAt = -Infinity;
  private sent: { screen: { x: number; y: number } | null; view: View | null } | null = null;
  private timer: unknown = null;
  private gate: CursorGate = { canBroadcast: false, others: 0, room: 1, visible: true };
  private leadStart = false;

  constructor(
    private readonly key: string,
    private readonly send: (message: CursorMessage) => void,
    private readonly tuning: () => RealtimeTuning,
    private readonly clock: Clock = realClock
  ) {}

  /** The pointer over the board (screen px and board units), or null when it left; `tip` for a Pencil. */
  pointer(screen: { x: number; y: number } | null, board: { x: number; y: number } | null, tip: Tip | null = null) {
    this.screen = screen;
    this.board = screen ? board : null;
    this.tip = screen ? tip : null;
    this.movedAt = this.clock.now();
    this.consider();
  }

  /** This device's visible board rectangle changed (or was first measured). */
  camera(view: View) {
    this.view = view;
    this.consider();
  }

  setGate(gate: CursorGate) {
    // A first follower: send the view at the next allowed moment (§7.1).
    if (gate.leading && !this.gate.leading) this.leadStart = true;
    this.gate = gate;
    if (!cursorAllowed(gate, this.tuning()) && this.timer !== null) {
      this.clock.clear(this.timer);
      this.timer = null;
    }
    this.consider();
  }

  private changed(): boolean {
    if (!this.view) return false;
    if (this.gate.leading && this.leadStart) return true;
    const last = this.sent;
    if (!last) return this.screen !== null || this.gate.leading === true;
    if (last.view === null || !sameFields(roundView(last.view), roundView(this.view))) return true;
    if ((last.screen === null) !== (this.screen === null)) return true;
    if (!last.screen || !this.screen) return false;
    return Math.hypot(this.screen.x - last.screen.x, this.screen.y - last.screen.y) >= this.tuning().CURSOR_MIN_MOVE_PX;
  }

  private consider() {
    if (this.timer !== null) return;
    const tuning = this.tuning();
    if (!cursorAllowed(this.gate, tuning) || tuning.CURSOR_HZ <= 0 || !this.changed()) return;
    const now = this.clock.now();
    const viewChanged =
      (this.gate.leading === true && (this.leadStart || this.sent === null)) ||
      (this.sent !== null && (this.sent.view === null || !sameFields(roundView(this.sent.view), roundView(this.view!))));
    if (!viewChanged && this.screen !== null && now - this.movedAt >= tuning.CURSOR_IDLE_MS) return;
    const wait = this.lastAt + 1000 / tuning.CURSOR_HZ - now;
    if (wait <= 0) {
      this.emit(now);
      return;
    }
    this.timer = this.clock.later(() => {
      this.timer = null;
      this.consider();
    }, wait);
  }

  private emit(now: number) {
    const view = roundView(this.view!);
    this.lastAt = now;
    this.leadStart = false;
    this.sent = { screen: this.screen, view: this.view };
    this.send({
      key: this.key,
      tip: this.tip ? { hover: this.tip.hover, x: round3(this.tip.x), y: round3(this.tip.y) } : null,
      v: 1,
      view,
      x: this.board ? round3(this.board.x) : null,
      y: this.board ? round3(this.board.y) : null,
    });
  }

  dispose() {
    if (this.timer !== null) this.clock.clear(this.timer);
    this.timer = null;
  }
}

const finite = (value: unknown): value is number => typeof value === "number" && Number.isFinite(value);

/** A `cursor` payload this version understands, or null. */
export function readCursor(payload: unknown): CursorMessage | null {
  if (!payload || typeof payload !== "object") return null;
  const { key, tip, v, view, x, y } = payload as Record<string, unknown>;
  if (v !== 1 || typeof key !== "string") return null;
  if (!(x === null && y === null) && !(finite(x) && finite(y))) return null;
  if (!view || typeof view !== "object") return null;
  const box = view as Record<string, unknown>;
  if (!finite(box.x) || !finite(box.y) || !finite(box.w) || !finite(box.h) || box.w < 0 || box.h < 0) return null;
  let pencil: Tip | null = null;
  if (tip !== null && tip !== undefined) {
    const t = tip as Record<string, unknown>;
    if (typeof tip !== "object" || !finite(t.x) || !finite(t.y) || typeof t.hover !== "boolean") return null;
    pencil = { hover: t.hover, x: t.x, y: t.y };
  }
  return { key, tip: pencil, v: 1, view: { h: box.h, w: box.w, x: box.x, y: box.y }, x: x as number | null, y: y as number | null };
}

// ── Showing others (§6.1) ───────────────────────────────────────────────

/** Extra time a cursor stays after `CURSOR_IDLE_MS` without news. */
export const CURSOR_LINGER_MS = 4000;

/**
 * Whether a remote cursor is drawn: it has a position, its entry is still
 * in presence, and its last update is less than `CURSOR_IDLE_MS` + 4 s old.
 */
export function cursorShown(input: { idleMs: number; inPresence: boolean; lastAt: number; now: number; x: number | null }): boolean {
  return input.x !== null && input.inPresence && input.now - input.lastAt < input.idleMs + CURSOR_LINGER_MS;
}

/** Where a cursor is drawn: moving from `from` to `to` over `durationMs` after `to` arrived at `at` (linear). */
export function cursorAt(
  from: { x: number; y: number } | null,
  to: { x: number; y: number },
  at: number,
  now: number,
  durationMs: number
): { x: number; y: number } {
  if (!from || durationMs <= 0) return to;
  const t = Math.min(1, Math.max(0, (now - at) / durationMs));
  return { x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t };
}

/**
 * Whether another editor's `view` is outlined on this one: at least partly
 * visible (overlapping with positive area) and smaller than 90 % of this
 * view in both directions.
 */
export function outlineShown(view: View, mine: View): boolean {
  const overlaps = view.x < mine.x + mine.w && view.x + view.w > mine.x && view.y < mine.y + mine.h && view.y + view.h > mine.y;
  return overlaps && view.w < 0.9 * mine.w && view.h < 0.9 * mine.h;
}

export const OVERVIEW_SIZE = { height: 120, width: 160 };
const OVERVIEW_MARGIN = 0.06;

/**
 * The overview's map (§6.1, "Where is everyone"): the camera that fits the
 * board's content and everyone's views into the 160 × 120 px panel with a
 * small margin. Null when there is nothing to show.
 */
export function overviewCamera(
  content: { maxX: number; maxY: number; minX: number; minY: number } | null,
  views: readonly View[],
  size = OVERVIEW_SIZE
): Camera | null {
  const rects = [
    ...(content ? [content] : []),
    ...views.map((view) => ({ maxX: view.x + view.w, maxY: view.y + view.h, minX: view.x, minY: view.y })),
  ];
  if (rects.length === 0) return null;
  const all = rects.reduce((a, b) => ({
    maxX: Math.max(a.maxX, b.maxX),
    maxY: Math.max(a.maxY, b.maxY),
    minX: Math.min(a.minX, b.minX),
    minY: Math.min(a.minY, b.minY),
  }));
  return fitRect(all, size.width, size.height, OVERVIEW_MARGIN, MAX_ZOOM);
}

// ── Follow mode (§7.1; Go to, §6.1) ─────────────────────────────────────

/**
 * The follower's camera for a leader's `view`: the view fitted into this
 * viewport (`width` × `height` px), centred, the zoom clamped to the zoom
 * limits; a rect thinner than one unit counts as one unit.
 */
export function followCamera(view: View, width: number, height: number): Camera {
  const fitted = fitRect({ maxX: view.x + view.w, maxY: view.y + view.h, minX: view.x, minY: view.y }, width, height, 0, MAX_ZOOM);
  const zoom = clampZoom(fitted.zoom);
  if (zoom === fitted.zoom) return fitted;
  const cx = view.x + view.w / 2;
  const cy = view.y + view.h / 2;
  return { x: width / 2 - cx * zoom, y: height / 2 - cy * zoom, zoom };
}

/** This device's visible board rectangle from its camera and viewport (px). */
export function viewOf(camera: Camera, width: number, height: number): View {
  return { h: height / camera.zoom, w: width / camera.zoom, x: -camera.x / camera.zoom, y: -camera.y / camera.zoom };
}
