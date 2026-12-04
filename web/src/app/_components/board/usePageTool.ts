// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { useEffect, useSyncExternalStore } from "react";
import type { PointerAction } from "../../_lib/board/engine/actions";
import type { BoardEngine } from "../../_lib/board/engine/BoardEngine";
import { pointerKind } from "../../_lib/board/input/pointers";
import { getApp } from "../../_lib/store/account";
import { boardExtras } from "../../_lib/store/boardExtras";
import { useLiveBoard } from "../../_lib/store/useShare";

/**
 * The page tools (spec/collaboration.md §7.3, §7.6.5): while the Laser or
 * the Comment tool is chosen, presses on the board go to it before the
 * engine's tool. Picking any engine tool gives way; the Laser gives way when
 * the board stops qualifying (not joined, teaching off, no longer an editor).
 */
export function usePageTool(engine: BoardEngine, writable: boolean) {
  const extras = useSyncExternalStore(boardExtras.subscribe, boardExtras.get, boardExtras.get);
  const live = useLiveBoard();
  const teaching = live?.teaching ?? null;
  const laserOk = !!teaching && teaching.canLead;

  useEffect(() => {
    boardExtras.hydrate();
    return () => boardExtras.reset();
  }, []);

  useEffect(() => {
    if (extras.tool === "laser" && !laserOk) boardExtras.setTool(null);
    if (extras.tool === "comment" && !writable) boardExtras.setTool(null);
  }, [extras.tool, laserOk, writable]);

  useEffect(() => {
    engine.onToolPicked = () => boardExtras.setTool(null);
    return () => {
      engine.onToolPicked = null;
    };
  }, [engine]);

  useEffect(() => {
    if (extras.tool === "comment") {
      engine.pressHook = (_event, board) => {
        boardExtras.draftAt(board);
        return { type: "consumed" };
      };
    } else if (extras.tool === "laser") {
      engine.pressHook = (event, board) => {
        const now = getApp().account?.live.teaching;
        if (!now) return { type: "none" };
        const canvas = event.currentTarget as HTMLElement;
        const sample = (e: PointerEvent) => {
          const rect = canvas.getBoundingClientRect();
          const screen = { x: e.clientX - rect.left, y: e.clientY - rect.top };
          const camera = engine.camera;
          return { at: Date.now(), board: { x: (screen.x - camera.x) / camera.zoom, y: (screen.y - camera.y) / camera.zoom }, screen };
        };
        now.laserDown({ ...sample(event), board });
        const up = () => now.laserUp();
        const action: PointerAction = {
          abort: up,
          discard: up,
          end: up,
          kind: pointerKind(event),
          move: (e) => now.laserMove(sample(e)),
          pointerId: event.pointerId,
        };
        return { action, type: "action" };
      };
    } else {
      engine.pressHook = null;
    }
    return () => {
      engine.pressHook = null;
    };
  }, [engine, extras.tool]);

  // Escape ends a laser trail (§7.3) and leaves a draft pin.
  useEffect(() => {
    const key = (event: KeyboardEvent) => {
      if (event.key !== "Escape") return;
      getApp().account?.live.teaching?.laserUp();
    };
    window.addEventListener("keydown", key);
    return () => window.removeEventListener("keydown", key);
  }, []);

  return extras;
}
