// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { useEffect, useReducer, useRef, useSyncExternalStore } from "react";
import { toBoard, toScreen } from "../../_lib/board/camera";
import type { BoardEngine } from "../../_lib/board/engine/BoardEngine";
import type { BoardUiState } from "../../_lib/board/engine/uiState";
import { PRESENCE_COLOURS } from "../../_lib/share/logic";
import { usePresenceStrings } from "../../_lib/share/presenceStrings";
import { getApp } from "../../_lib/store/account";
import { boardExtras } from "../../_lib/store/boardExtras";
import type { LivePresence, RemoteCursor } from "../../_lib/store/livePresence";
import { useLiveBoard as useLiveLink } from "../../_lib/store/useShare";
import { cursorAt, outlineShown, viewOf, type View } from "../../_lib/sync/presence";
import { useCamera, useLiveBoard } from "../board/useEngineState";
import styles from "./presence.module.css";

/**
 * The people on a shared board, drawn over it (spec/collaboration.md §6.1,
 * §6.2): others' cursors and Pencil tips, their viewport outlines, and the
 * text boxes someone else is typing in. It also tells the live channel
 * what this device does: its pointer and view (`cursor`), its tool and
 * the box it edits (presence), its stroke in progress (`live`, phase 3),
 * and gives the engine the soft lock and others' strokes in progress
 * (ghosts, §6.3, drawn by the engine in its live layer).
 * Render only; none of it is stored or becomes a board item.
 */

export const colourOf = (index: number | null | undefined) => PRESENCE_COLOURS[(index ?? 0) % PRESENCE_COLOURS.length] ?? "#171c38";

/**
 * The text colour on a presence colour: ink navy on the light ones (lime,
 * lavender, the yellows), where white would fall under 3:1, else white.
 */
export function inkOn(hex: string): string {
  const m = /^#([0-9a-f]{2})([0-9a-f]{2})([0-9a-f]{2})$/i.exec(hex);
  if (!m) return "#ffffff";
  const linear = (pair: string) => {
    const c = parseInt(pair, 16) / 255;
    return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
  };
  const luminance = 0.2126 * linear(m[1]!) + 0.7152 * linear(m[2]!) + 0.0722 * linear(m[3]!);
  return luminance > 0.3 ? "#171c38" : "#ffffff";
}

/** Inline style for an element coloured `hex` whose labels read `--on-presence`. */
export const presenceStyle = (hex: string) => ({ color: hex, "--on-presence": inkOn(hex) }) as React.CSSProperties;

/** The presence `tool` for the engine's tool and brush (§4.6). */
function toolOf(ui: BoardUiState): string {
  const page = boardExtras.get().tool;
  if (page) return page;
  if (ui.tool !== "draw") return ui.tool;
  if (ui.brush === "highlighter" || ui.brush === "eraser") return ui.brush;
  return ui.shape && ui.shape !== "freehand" ? "shape" : "draw";
}

/** This device's visible board rectangle, or null before the view is measured. */
export function myView(engine: BoardEngine): View | null {
  const size = engine.viewport;
  return size && size.width > 0 ? viewOf(engine.camera, size.width, size.height) : null;
}

/** The engine ↔ channel wiring (no output). */
function usePresenceLink(engine: BoardEngine, room: LivePresence | null, anchor: React.RefObject<HTMLDivElement | null>) {
  const p = usePresenceStrings();
  const typingHere = p.typingHere;
  const someone = p.someone;

  // The soft lock (§6.2): asked by the engine before a box opens.
  useEffect(() => {
    engine.textLock = (id) => {
      const lock = getApp().account?.live.room?.lockOf(id);
      return lock ? typingHere(lock.name || someone) : null;
    };
    return () => {
      engine.textLock = () => null;
    };
  }, [engine, someone, typingHere]);

  // Tool and editing box → presence.
  useEffect(() => {
    const push = () => {
      const ui = engine.ui.get();
      getApp().account?.live.setLocal({ editingTextId: ui.editingTextId, tool: toolOf(ui) });
    };
    push();
    const off = engine.ui.subscribe(push);
    const offExtras = boardExtras.subscribe(push);
    return () => {
      off();
      offExtras();
      getApp().account?.live.setLocal({ editingTextId: null });
    };
  }, [engine]);

  // Pointer and camera → cursor (§4.3).
  useEffect(() => {
    const surface = anchor.current?.parentElement;
    if (!surface || !room) return;
    const local = (event: PointerEvent) => {
      const rect = surface.getBoundingClientRect();
      return { x: event.clientX - rect.left, y: event.clientY - rect.top };
    };
    const move = (event: PointerEvent) => {
      const screen = local(event);
      const board = toBoard(engine.camera, screen);
      const tip = event.pointerType === "pen" ? { hover: event.buttons === 0, x: board.x, y: board.y } : null;
      room.pointer(screen, board, tip);
    };
    const leave = () => room.pointer(null, null, null);
    const camera = () => {
      const view = myView(engine);
      if (view) room.camera(view);
    };
    camera();
    surface.addEventListener("pointermove", move, { passive: true });
    surface.addEventListener("pointerdown", move, { passive: true });
    surface.addEventListener("pointerup", move, { passive: true });
    surface.addEventListener("pointerleave", leave, { passive: true });
    const offCamera = engine.subscribeCamera(camera);
    const resize = new ResizeObserver(camera);
    resize.observe(surface);
    return () => {
      surface.removeEventListener("pointermove", move);
      surface.removeEventListener("pointerdown", move);
      surface.removeEventListener("pointerup", move);
      surface.removeEventListener("pointerleave", leave);
      offCamera();
      resize.disconnect();
    };
  }, [anchor, engine, room]);
}

/**
 * The live stroke wiring (§4.3 `live`, §6.3): this device's stroke goes to
 * the room; the room's ghosts are drawn by the engine, played back frame
 * by frame while any is there (a frame repaints only when what is drawn
 * changed).
 */
function useLiveStrokes(engine: BoardEngine, room: LivePresence | null) {
  useEffect(() => {
    if (!room) return;
    engine.strokeOut = {
      end: (id, how) => room.strokeEnd(id, how),
      start: (id, style, geometry, tip) => room.strokeStart(id, style, geometry, tip),
      update: (id, geometry, tip) => room.strokeUpdate(id, geometry, tip),
    };
    engine.ghostStrokes = () => room.ghosts.strokes();
    let frame: number | null = null;
    const loop = () => {
      frame = null;
      if (room.ghosts.tick(Date.now())) engine.repaintGhosts();
      if (room.ghosts.size > 0) frame = requestAnimationFrame(loop);
    };
    const off = room.subscribeGhosts(() => {
      // A ghost removed by a merge goes in the frame the committed stroke appears in.
      engine.repaintGhosts();
      if (frame === null) frame = requestAnimationFrame(loop);
    });
    return () => {
      off();
      if (frame !== null) cancelAnimationFrame(frame);
      engine.strokeOut = null;
      engine.ghostStrokes = () => [];
      engine.repaintGhosts();
    };
  }, [engine, room]);
}

/** Re-render on every cursor message, each frame while one moves, and as they expire. */
function useCursorClock(room: LivePresence | null): number {
  const [, tick] = useReducer((n: number) => n + 1, 0);
  const frame = useRef<number | null>(null);
  useEffect(() => {
    if (!room) return;
    const duration = () => 1000 / Math.max(0.001, getApp().account?.sharing.tuning.CURSOR_HZ ?? 2);
    const loop = () => {
      frame.current = null;
      tick();
      const now = Date.now();
      if (room.allCursors().some((cursor) => now - cursor.at < duration() + 50)) frame.current = requestAnimationFrame(loop);
    };
    const start = () => {
      if (frame.current === null) frame.current = requestAnimationFrame(loop);
    };
    const off = room.subscribeCursors(start);
    const expire = window.setInterval(() => {
      if (room.allCursors().length > 0) tick();
    }, 500);
    return () => {
      off();
      window.clearInterval(expire);
      if (frame.current !== null) cancelAnimationFrame(frame.current);
      frame.current = null;
    };
  }, [room]);
  return Date.now();
}

export function PresenceLayer({ engine }: { engine: BoardEngine }) {
  const live = useLiveLink();
  const room = live?.room ?? null;
  const anchor = useRef<HTMLDivElement | null>(null);
  usePresenceLink(engine, room, anchor);
  useLiveStrokes(engine, room);
  const camera = useCamera(engine);
  const board = useLiveBoard(engine);
  const now = useCursorClock(room);
  const p = usePresenceStrings();
  // The view size changes with the window; the camera hook covers pans and zooms.
  useSyncExternalStore(engine.subscribeCamera, () => engine.viewport?.width ?? 0, () => 0);

  if (!room) return <div aria-hidden="true" className={styles.layer} ref={anchor} />;

  const duration = 1000 / Math.max(0.001, getApp().account?.sharing.tuning.CURSOR_HZ ?? 2);
  const mine = myView(engine);
  const name = (userId: string) => room.person(userId)?.name || p.someone;
  const colour = (userId: string) => colourOf(room.person(userId)?.colour);

  // One outline per person: their newest view.
  const views = new Map<string, RemoteCursor>();
  for (const cursor of room.allCursors()) {
    if (cursor.noView) continue;
    const seen = views.get(cursor.userId);
    if (!seen || cursor.at > seen.at) views.set(cursor.userId, cursor);
  }

  return (
    <div aria-hidden="true" className={styles.layer} data-testid="presence-layer" ref={anchor}>
      {mine
        ? [...views.values()]
            .filter((cursor) => outlineShown(cursor.message.view, mine))
            .map((cursor) => {
              const { h, w, x, y } = cursor.message.view;
              const at = toScreen(camera, { x, y });
              return (
                <div
                  className={styles.outline}
                  data-testid="presence-outline"
                  key={`view:${cursor.userId}`}
                  style={{ ...presenceStyle(colour(cursor.userId)), height: h * camera.zoom, left: at.x, top: at.y, width: w * camera.zoom }}
                >
                  <span className={styles.cornerLabel}>
                    <span>{name(cursor.userId)}</span>
                  </span>
                </div>
              );
            })
        : null}
      {[...room.locks()].map(([id, lock]) => {
        const box = board.texts.find((text) => text.id === id);
        if (!box) return null;
        const at = toScreen(camera, { x: box.x, y: box.y });
        return (
          <div
            className={styles.typing}
            data-testid="presence-typing"
            data-text-id={id}
            key={`typing:${id}`}
            style={{ ...presenceStyle(colourOf(lock.colour)), height: box.height * camera.zoom, left: at.x, top: at.y, width: box.width * camera.zoom }}
          >
            <span className={styles.label}>
              <span>{p.isTyping(lock.name || p.someone)}</span>
            </span>
          </div>
        );
      })}
      {room.visibleCursors(now).map((cursor) => {
        const { message } = cursor;
        const to = { x: message.x!, y: message.y! };
        const at = toScreen(camera, cursorAt(cursor.from, to, cursor.at, now, cursor.duration ?? duration));
        const tip = message.tip ? toScreen(camera, message.tip) : null;
        const hue = colour(cursor.userId);
        return (
          <div data-testid="presence-cursor" data-user-id={cursor.userId} key={cursor.key} style={{ color: hue }}>
            <div className={styles.cursor} style={{ transform: `translate(${at.x}px, ${at.y}px)` }}>
              <svg height="18" viewBox="0 0 14 18" width="14">
                <path d="M1 1 L1 15 L5 11 L8 17 L10 16 L7 10 L13 10 Z" fill={hue} stroke="#fff" strokeLinejoin="round" strokeWidth="1.2" />
              </svg>
              <span className={styles.pill} style={{ background: hue, color: inkOn(hue) }}>
                {name(cursor.userId)}
              </span>
            </div>
            {tip ? <span className={message.tip!.hover ? styles.tipHover : styles.tipDown} style={{ left: tip.x, top: tip.y }} /> : null}
          </div>
        );
      })}
    </div>
  );
}
