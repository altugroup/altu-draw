// SPDX-License-Identifier: AGPL-3.0-or-later

import {
  CursorSender,
  cursorAt,
  cursorShown,
  liveEditors,
  pastEditorLimit,
  PresenceThrottle,
  presenceKey,
  readCursor,
  softLock,
  type CursorMessage,
  type PresenceEntry,
  type Tip,
  type View,
} from "../sync/presence";
import type { Point, Stroke, StrokeGeometry } from "../board/types";
import { GhostStrokes, LiveSender, liveStyleOf, readLive } from "../sync/live";
import type { BoardChannel, Clock, DeviceSends, PresenceState, RealtimeTuning } from "../sync/realtime";
import type { NodePersonRow } from "./supabase";

/**
 * The people on the open board while its channel is joined
 * (spec/collaboration.md §4.3 `cursor`, §4.6, §6.1, §6.2): this device's
 * presence entry (tracked through the 2 s throttle), everyone else's, the
 * names and colours from `node_people` (never from presence once read), the
 * cursors that arrive and the ones this device sends; and (phase 3, §4.3
 * `live`, §6.3) this device's stroke in progress going out as `live`
 * batches and everyone else's played back as ghosts.
 */

export type Person = { colour: number; name: string; role: "owner" | "editor" | "viewer" };

export type RemoteCursor = {
  /** Where the drawn cursor started moving from (board units), for interpolation. */
  from: { x: number; y: number } | null;
  key: string;
  /** Local time the message arrived. */
  at: number;
  message: CursorMessage;
  /** Interpolation time (ms): `1000 / CURSOR_HZ`, or `LIVE_BATCH_MS` for the tip of a `live` batch. */
  duration?: number;
  /** From a `live` tip before any `cursor` from this sender: no view to outline. */
  noView?: boolean;
  userId: string;
};

/** How long before asking `node_people` again for someone it did not list. */
const PEOPLE_RETRY_MS = 5000;

export type LivePresenceDeps = {
  boardId: string;
  channel: BoardChannel;
  /** Whether the channel is joined (nothing is sent before). */
  joined: () => boolean;
  /** The device's one token bucket for every broadcast (§4.3). */
  sends: DeviceSends;
  /** Whether this device may broadcast (owner or editor with access `ok`). */
  canBroadcast: () => boolean;
  clock: Clock;
  maxLiveEditors: () => number;
  nodePeople: (boardId: string) => Promise<NodePersonRow[]>;
  onChange: () => void;
  own: PresenceState;
  tuning: () => RealtimeTuning;
  visible: () => boolean;
};

export class LivePresence {
  readonly key: string;
  private own: PresenceState;
  private others: PresenceState[] = [];
  private people: Map<string, Person> | null = null;
  private peopleAt = -Infinity;
  private peopleLoading = false;
  private peopleTimer: unknown = null;
  private readonly cursors = new Map<string, RemoteCursor>();
  private readonly tracker: PresenceThrottle<PresenceState>;
  private readonly sender: CursorSender;
  private readonly liveSender: LiveSender;
  private liveId: string | null = null;
  /** Other people's strokes in progress (§6.3). */
  readonly ghosts: GhostStrokes;
  private readonly cursorListeners = new Set<() => void>();
  private readonly ghostListeners = new Set<() => void>();
  private disposed = false;
  /** Phase 4 (§7.1, §7.3): someone follows this device; a laser trail streams. */
  private teaching = { laser: false, leading: false };
  /** Called with every trusted `cursor` that arrives (follow reads the leader's views). */
  cursorHook: ((key: string, message: CursorMessage) => void) | null = null;
  /** Bumped when people, presence or the lock state change (React reads it). */
  version = 0;

  constructor(private readonly deps: LivePresenceDeps) {
    this.own = deps.own;
    this.key = presenceKey(deps.own);
    this.tracker = new PresenceThrottle((presence) => deps.channel.track(presence), () => deps.tuning().PRESENCE_MIN_MS, deps.clock);
    this.tracker.joined(deps.own);
    this.sender = new CursorSender(this.key, (message) => void deps.sends.now("cursor", message), deps.tuning, deps.clock);
    this.liveSender = new LiveSender(
      this.key,
      { now: (message) => deps.sends.now("live", message), queued: (message) => deps.sends.queued("live", message) },
      deps.tuning,
      deps.clock
    );
    this.ghosts = new GhostStrokes(deps.tuning, deps.clock);
    this.gate();
    this.loadPeople();
  }

  private bump() {
    this.version += 1;
    this.deps.onChange();
  }

  get userId(): string {
    return this.own.userId;
  }

  // ── Presence in ──────────────────────────────────────────────────────

  /** The channel's presence changed. */
  setPeers(peers: PresenceState[]) {
    this.others = peers.filter((peer) => peer && typeof peer.userId === "string" && typeof peer.deviceId === "string");
    const keys = new Set(this.others.map(presenceKey));
    for (const key of [...this.cursors.keys()]) if (!keys.has(key)) this.cursors.delete(key);
    if (this.people && this.others.some((peer) => !this.people!.has(peer.userId))) this.loadPeople();
    this.gate();
    this.bump();
    this.cursorsChanged();
  }

  /** Others on the channel (every entry, trusted or not: they cost a receive either way). */
  get count(): number {
    return this.others.length;
  }

  private trusted(entry: PresenceState): boolean {
    return this.people === null || this.people.has(entry.userId);
  }

  /**
   * Everyone's entries as this device trusts them: roles from `node_people`
   * (presence fields are not authenticated, §12), people it does not list
   * left out once it has been read. This device's own entry included.
   */
  entries(): PresenceEntry[] {
    const out: PresenceEntry[] = [];
    for (const entry of [this.own, ...this.others]) {
      if (entry !== this.own && !this.trusted(entry)) continue;
      const role = this.people?.get(entry.userId)?.role ?? entry.role;
      out.push({
        deviceId: entry.deviceId,
        editingTextId: typeof entry.editingTextId === "string" ? entry.editingTextId : null,
        key: presenceKey(entry),
        role,
        since: Number.isFinite(entry.since) ? entry.since : Number.MAX_SAFE_INTEGER,
        userId: entry.userId,
      });
    }
    return out;
  }

  /** The name, colour and role shown for a person: `node_people`, else (until read) their presence. */
  person(userId: string): Person | null {
    if (this.people) return this.people.get(userId) ?? null;
    const entry = [this.own, ...this.others].find((other) => other.userId === userId);
    return entry ? { colour: entry.colourIndex, name: entry.displayName, role: entry.role } : null;
  }

  /** The newest `view` a person's devices sent, for Go to and the overview. */
  viewOf(userId: string): View | null {
    let best: RemoteCursor | null = null;
    for (const cursor of this.cursors.values()) if (cursor.userId === userId && !cursor.noView && (!best || cursor.at > best.at)) best = cursor;
    return best?.message.view ?? null;
  }

  /** The live-editor limit (§6.1): whether this device's person is past it, and how many edit. */
  editorLimit(): { count: number; past: boolean } {
    const entries = this.entries();
    const max = this.deps.maxLiveEditors();
    return { count: liveEditors(entries, max).length, past: pastEditorLimit(entries, this.own.userId, max) };
  }

  /** Who else has the text box open (§6.2), or null. */
  lockOf(textId: string): (Person & { userId: string }) | null {
    const lock = softLock(this.entries(), textId, this.key);
    if (!lock) return null;
    const person = this.person(lock.userId);
    return person ? { ...person, userId: lock.userId } : null;
  }

  /** Text boxes others have open: id → the person typing. */
  locks(): Map<string, Person & { userId: string }> {
    const out = new Map<string, Person & { userId: string }>();
    for (const entry of this.entries()) {
      if (!entry.editingTextId || entry.key === this.key || out.has(entry.editingTextId)) continue;
      const lock = this.lockOf(entry.editingTextId);
      if (lock) out.set(entry.editingTextId, lock);
    }
    return out;
  }

  /** Read `node_people` (again): at once, or when the retry interval has passed. */
  private loadPeople() {
    const now = this.deps.clock.now();
    if (this.peopleLoading || this.peopleTimer !== null || this.disposed) return;
    if (now - this.peopleAt < PEOPLE_RETRY_MS) {
      // Someone it does not list yet (a member who just opened the board for the first time).
      this.peopleTimer = this.deps.clock.later(() => {
        this.peopleTimer = null;
        if (this.others.some((peer) => !this.people?.has(peer.userId))) this.loadPeople();
      }, this.peopleAt + PEOPLE_RETRY_MS - now);
      return;
    }
    this.peopleLoading = true;
    this.peopleAt = now;
    this.deps
      .nodePeople(this.deps.boardId)
      .then((rows) => {
        if (this.disposed) return;
        const people = new Map<string, Person>();
        for (const row of rows) {
          if (!row.user_id || row.status !== "member" && row.role !== "owner") continue;
          if (people.has(row.user_id)) continue;
          people.set(row.user_id, { colour: row.colour ?? 0, name: row.display_name ?? "", role: row.role });
        }
        this.people = people;
        this.gate();
        this.bump();
        this.cursorsChanged();
      })
      .catch(() => {})
      .finally(() => {
        this.peopleLoading = false;
      });
  }

  // ── Presence out ─────────────────────────────────────────────────────

  /** This device's editing box and tool changed: tracked through the throttle (§4.6). */
  setLocal(change: Partial<Pick<PresenceState, "editingTextId" | "following" | "tool" | "role">>) {
    const next = { ...this.own, ...change };
    if (JSON.stringify(next) === JSON.stringify(this.own)) return;
    this.own = next;
    this.tracker.set(next);
    this.gate();
    this.bump();
  }

  // ── Cursors ──────────────────────────────────────────────────────────

  /** Re-check whether cursors may be sent (others, room size, role, visibility). */
  gate() {
    const others = this.others.length;
    const canBroadcast = this.deps.canBroadcast();
    const visible = this.deps.visible();
    // `live` goes whatever the room size (a lecture's drawer too), only while joined (§4.3).
    this.liveSender.setGate(canBroadcast && visible && others > 0 && this.deps.joined());
    this.sender.setGate({
      canBroadcast,
      drawing: this.liveSender.streaming || this.teaching.laser,
      leading: this.teaching.leading,
      others,
      room: others + 1,
      visible,
    });
  }

  /** Phase-4 inputs of the cursor gate: leading (§7.1) and a laser trail streaming (§7.3). */
  setTeaching(change: Partial<{ laser: boolean; leading: boolean }>) {
    const next = { ...this.teaching, ...change };
    if (next.laser === this.teaching.laser && next.leading === this.teaching.leading) return;
    this.teaching = next;
    this.gate();
  }

  /** A trusted presence entry of the channel by key (this device's own included), or null. */
  trustedEntry(key: string): { role: Person["role"]; userId: string; following: string | null } | null {
    const entry = [this.own, ...this.others].find((other) => presenceKey(other) === key);
    if (!entry || (entry !== this.own && !this.trusted(entry))) return null;
    const role = this.people?.get(entry.userId)?.role ?? entry.role;
    return { following: typeof entry.following === "string" ? entry.following : null, role, userId: entry.userId };
  }

  /** Everyone else's trusted entries for following (§7.1): key, role, user, `since`, and whom they follow. */
  followEntries(): { following: string | null; key: string; role: Person["role"]; since: number; userId: string }[] {
    const out = [];
    for (const entry of this.others) {
      if (!this.trusted(entry)) continue;
      out.push({
        following: typeof entry.following === "string" ? entry.following : null,
        key: presenceKey(entry),
        role: this.people?.get(entry.userId)?.role ?? entry.role,
        since: Number.isFinite(entry.since) ? entry.since : Number.MAX_SAFE_INTEGER,
        userId: entry.userId,
      });
    }
    return out;
  }

  /** Key → local time its newest `cursor` with a view arrived (for the leading device, §7.1). */
  viewTimes(): Record<string, number> {
    const out: Record<string, number> = {};
    for (const cursor of this.cursors.values()) if (!cursor.noView) out[cursor.key] = cursor.at;
    return out;
  }

  /** The newest view a key sent, or null. */
  viewOfKey(key: string): View | null {
    const cursor = this.cursors.get(key);
    return cursor && !cursor.noView ? cursor.message.view : null;
  }

  /** The pointer over this board, in screen px and board units (null: it left); a Pencil's tip. */
  pointer(screen: { x: number; y: number } | null, board: { x: number; y: number } | null, tip: Tip | null) {
    this.sender.pointer(screen, board, tip);
  }

  /** This view's board rectangle changed. */
  camera(view: View) {
    this.sender.camera(view);
  }

  /** A `cursor` message arrived. */
  receiveCursor(payload: unknown) {
    const message = readCursor(payload);
    if (!message) return;
    const entry = this.others.find((other) => presenceKey(other) === message.key);
    if (!entry || !this.trusted(entry)) return;
    const now = this.deps.clock.now();
    const previous = this.cursors.get(message.key);
    const duration = 1000 / Math.max(0.001, this.deps.tuning().CURSOR_HZ);
    const from =
      previous && previous.message.x !== null && previous.message.y !== null && message.x !== null
        ? cursorAt(previous.from, { x: previous.message.x, y: previous.message.y! }, previous.at, now, duration)
        : null;
    this.cursors.set(message.key, { at: now, from, key: message.key, message, userId: entry.userId });
    this.cursorsChanged();
    this.cursorHook?.(message.key, message);
  }

  // ── Live strokes (§4.3 `live`, §6.3) ────────────────────────────────

  /** This device started a stroke (`geometry` null: a shape with no size yet). */
  strokeStart(id: string, style: Pick<Stroke, "brush" | "color" | "fill" | "opacity" | "width">, geometry: StrokeGeometry | null, tip: Point) {
    this.liveId = id;
    this.liveSender.start(id, liveStyleOf(style), geometry, { hover: false, x: tip.x, y: tip.y });
    this.gate();
  }

  /** The stroke in progress changed (its whole geometry; freehand points grow in place). */
  strokeUpdate(id: string, geometry: StrokeGeometry | null, tip: Point) {
    if (this.liveId === id) this.liveSender.update(geometry, { hover: false, x: tip.x, y: tip.y });
  }

  /** The stroke was committed or dropped. */
  strokeEnd(id: string, how: "commit" | "abandon") {
    if (this.liveId !== id) return;
    this.liveId = null;
    this.liveSender.end(how);
    this.gate();
  }

  /** A `live` message arrived: from someone in presence, while `live_strokes` is on, it moves their ghost and arrow. */
  receiveLive(payload: unknown) {
    if (!this.deps.tuning().live_strokes) return;
    const message = readLive(payload);
    if (!message) return;
    const entry = this.others.find((other) => presenceKey(other) === message.key);
    if (!entry || !this.trusted(entry)) return;
    this.ghosts.receive(message);
    this.ghostsChanged();
    if (message.tip) this.moveArrow(message.key, entry.userId, message.tip.x, message.tip.y);
  }

  /** The sender's arrow moves to the last point of a batch (`live` tip, laser), interpolated over `LIVE_BATCH_MS`. */
  moveArrow(key: string, userId: string, x: number, y: number) {
    const now = this.deps.clock.now();
    const previous = this.cursors.get(key);
    const duration = Math.max(1, this.deps.tuning().LIVE_BATCH_MS);
    const from =
      previous && previous.message.x !== null && previous.message.y !== null
        ? cursorAt(previous.from, { x: previous.message.x, y: previous.message.y }, previous.at, now, previous.duration ?? duration)
        : null;
    const view = previous && !previous.noView ? previous.message.view : null;
    this.cursors.set(key, {
      at: now,
      duration,
      from,
      key,
      message: { key, tip: null, v: 1, view: view ?? { h: 0, w: 0, x, y }, x, y },
      noView: view === null,
      userId,
    });
    this.cursorsChanged();
  }

  /** Records with these ids were merged into the open board: their ghosts go (§6.3). */
  merged(ids: readonly string[]) {
    if (this.ghosts.merged(ids)) this.ghostsChanged();
  }

  subscribeGhosts = (listener: () => void) => {
    this.ghostListeners.add(listener);
    return () => {
      this.ghostListeners.delete(listener);
    };
  };

  private ghostsChanged() {
    for (const listener of this.ghostListeners) listener();
  }

  /** The cursors to draw now (§6.1): shown ones only. */
  visibleCursors(now = this.deps.clock.now()): RemoteCursor[] {
    const keys = new Set(this.others.map(presenceKey));
    return [...this.cursors.values()].filter((cursor) =>
      cursorShown({ idleMs: this.deps.tuning().CURSOR_IDLE_MS, inPresence: keys.has(cursor.key), lastAt: cursor.at, now, x: cursor.message.x })
    );
  }

  /** Every known cursor (views stay useful after the arrow is hidden). */
  allCursors(): RemoteCursor[] {
    return [...this.cursors.values()];
  }

  subscribeCursors = (listener: () => void) => {
    this.cursorListeners.add(listener);
    return () => {
      this.cursorListeners.delete(listener);
    };
  };

  private cursorsChanged() {
    for (const listener of this.cursorListeners) listener();
  }

  dispose() {
    this.disposed = true;
    if (this.peopleTimer !== null) this.deps.clock.clear(this.peopleTimer);
    this.peopleTimer = null;
    this.tracker.dispose();
    this.sender.dispose();
    this.liveSender.dispose();
    this.ghosts.clear();
    this.ghostsChanged();
    this.ghostListeners.clear();
    this.cursors.clear();
    this.cursorsChanged();
    this.cursorListeners.clear();
    this.cursorHook = null;
  }
}
