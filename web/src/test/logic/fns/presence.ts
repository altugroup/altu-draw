// SPDX-License-Identifier: AGPL-3.0-or-later

import {
  avatarStack,
  CursorSender,
  cursorShown,
  followCamera,
  liveEditors,
  outlineShown,
  overviewCamera,
  pastEditorLimit,
  PresenceThrottle,
  softLock,
  type CursorGate,
  type CursorMessage,
  type PresenceEntry,
  type Tip,
  type View,
} from "../../../app/_lib/sync/presence";
import { tuningFrom } from "../../../app/_lib/sync/realtime";
import { area, type FnSpec, type In } from "../harness";
import { manualClock } from "./share";

const ENTRY = "{ key: userId:deviceId, userId, deviceId, role: owner | editor | viewer, since: ms, editingTextId: id | null }";

type CursorStep =
  | { at: number; board: { x: number; y: number } | null; kind: "pointer"; screen: { x: number; y: number } | null; tip?: Tip | null }
  | { at: number; kind: "camera"; view: View }
  | ({ at: number; kind: "gate" } & CursorGate);

/** Presence and the people on a board (spec/collaboration.md §4.3, §4.6, §6.1, §6.2, §7.1). */
export const PRESENCE_FNS: FnSpec[] = [
  ...area("presence", "_lib/sync/presence.ts", {
    "presence.liveEditors": {
      input: { entries: `${ENTRY}[] (this device's own included)`, max: "number (share_max_live_editors)", self: "userId" },
      notes: "Among entries with role owner or editor, grouped by user: the owner first, then by earliest since (ties: presence key as bytes), at most max. pastLimit: self is an editor and not among them.",
      output: "{ editors: userId[], pastLimit: boolean }",
      run: (i: In) => ({
        editors: liveEditors(i.entries as PresenceEntry[], i.max as number),
        pastLimit: pastEditorLimit(i.entries as PresenceEntry[], i.self as string, i.max as number),
      }),
    },
    "presence.softLock": {
      input: { entries: `${ENTRY}[]`, selfKey: "this device's presence key", textId: "id" },
      notes: "Another entry than selfKey (another person, or this person on another device) with editingTextId = textId holds the box; with several, the earliest since, ties by key.",
      output: "{ key, userId } | null (free)",
      run: (i: In) => softLock(i.entries as PresenceEntry[], i.textId as string, i.selfKey as string),
    },
    "presence.avatarStack": {
      input: { entries: `${ENTRY}[]`, self: "userId" },
      notes: "Grouped by user, this person left out: the owner first, then by earliest since (ties by key); at most 5 shown, the rest counted as +n.",
      output: "{ shown: userId[], more: number }",
      run: (i: In) => avatarStack(i.entries as PresenceEntry[], i.self as string),
    },
    "presence.trackThrottle": {
      input: { changes: "{ at: ms, presence: object }[] (ascending; the first is the join)", minMs: "number (PRESENCE_MIN_MS)", until: "ms" },
      kind: "sequence",
      notes: "The first change is the entry sent with the join (no track). Later: track only when a field changed; the first change after a quiet interval goes at once, later ones within minMs fold into one track at the mark (none when back to what was tracked).",
      output: "{ at, presence }[] (the tracks)",
      symbol: "PresenceThrottle",
      run: (i: In) => {
        const { advanceTo, clock, now } = manualClock();
        const tracks: { at: number; presence: object }[] = [];
        const throttle = new PresenceThrottle<object>((presence) => tracks.push({ at: now(), presence }), () => i.minMs as number, clock);
        const changes = i.changes as { at: number; presence: object }[];
        changes.forEach((change, index) => {
          advanceTo(change.at);
          if (index === 0) throttle.joined(change.presence);
          else throttle.set(change.presence);
        });
        advanceTo(i.until as number);
        return tracks;
      },
    },
    "presence.cursorShown": {
      input: { idleMs: "number (CURSOR_IDLE_MS)", inPresence: "boolean", lastAt: "ms", now: "ms", x: "number | null" },
      notes: "Drawn while x is not null, the sender is in presence, and now − lastAt < idleMs + 4000.",
      output: "boolean",
      run: (i: In) => cursorShown({ idleMs: i.idleMs as number, inPresence: i.inPresence as boolean, lastAt: i.lastAt as number, now: i.now as number, x: i.x as number | null }),
    },
    "presence.outlineShown": {
      input: { mine: "{ x, y, w, h } (this view, board units)", view: "{ x, y, w, h } (theirs)" },
      notes: "Outlined while it overlaps this view (positive area) and is smaller than 90 % of this view in both directions.",
      output: "boolean",
      run: (i: In) => outlineShown(i.view as View, i.mine as View),
    },
    "presence.overviewCamera": {
      input: { content: "Rect | null (the board's content bounds)", views: "{ x, y, w, h }[]" },
      notes: "fitRect of the union of the content and every view into 160 × 120 px with a 6 % margin (MAX_ZOOM cap); null with nothing to show.",
      output: "Camera | null",
      run: (i: In) => overviewCamera(i.content as { maxX: number; maxY: number; minX: number; minY: number } | null, i.views as View[]),
    },
    "presence.followCamera": {
      input: { height: "px", view: "{ x, y, w, h } (the leader's view)", width: "px" },
      notes: "fitRect({ minX: x, minY: y, maxX: x + w, maxY: y + h }, width, height, 0, MAX_ZOOM), the zoom clamped to the zoom limits (centre kept); a rect thinner than one unit counts as one unit.",
      output: "Camera",
      run: (i: In) => followCamera(i.view as View, i.width as number, i.height as number),
    },
  }),
  ...area("merge", "_lib/sync/presence.ts", {
    "realtime.cursorThrottle": {
      input: {
        gate: "{ canBroadcast, others, room, visible, drawing?, leading? } (at t = 0)",
        steps:
          '{ at, kind: "pointer", screen: { x, y } | null (px), board: { x, y } | null, tip?: { x, y, hover } | null } | { at, kind: "camera", view: { x, y, w, h } } | { at, kind: "gate", canBroadcast, others, room, visible, drawing?, leading? } (ascending; drawing: a stroke streams as live; leading: someone follows this device)',
        tuning: "object | null (realtime_tuning overrides)",
        until: "ms",
      },
      kind: "sequence",
      notes:
        "cursor messages (§4.3): at most CURSOR_HZ a second; only after a move of CURSOR_MIN_MOVE_PX screen px since the last sent, leaving or re-entering the board, or a camera change; not once the pointer has been still CURSOR_IDLE_MS; only while others > 0, visible, canBroadcast, room ≤ CURSOR_ROOM_MAX and not drawing (phase 3: the cursor rides in live). A change inside the interval goes at its mark. Coordinates rounded to 1/1000; key is the sender's presence key (here u:d).",
      output: "{ at, message }[]",
      symbol: "CursorSender",
      run: (i: In) => {
        const { advanceTo, clock, now } = manualClock();
        const tuning = tuningFrom(i.tuning ?? null);
        const sent: { at: number; message: CursorMessage }[] = [];
        const sender = new CursorSender("u:d", (message) => sent.push({ at: now(), message }), () => tuning, clock);
        sender.setGate(i.gate as CursorGate);
        for (const step of i.steps as CursorStep[]) {
          advanceTo(step.at);
          if (step.kind === "pointer") sender.pointer(step.screen, step.board, step.tip ?? null);
          else if (step.kind === "camera") sender.camera(step.view);
          else sender.setGate({ canBroadcast: step.canBroadcast, drawing: step.drawing ?? false, leading: step.leading ?? false, others: step.others, room: step.room, visible: step.visible });
        }
        advanceTo(i.until as number);
        return sent;
      },
    },
  }),
];
