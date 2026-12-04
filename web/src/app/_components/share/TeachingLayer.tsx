// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { useEffect, useRef, useState, useSyncExternalStore } from "react";
import { toScreen, type Camera } from "../../_lib/board/camera";
import type { BoardEngine } from "../../_lib/board/engine/BoardEngine";
import { REACTION_EMOJI, useTeachingStrings } from "../../_lib/share/teachingStrings";
import { usePresenceStrings } from "../../_lib/share/presenceStrings";
import type { LiveTeaching } from "../../_lib/store/liveTeaching";
import { useLiveBoard } from "../../_lib/store/useShare";
import { followCamera } from "../../_lib/sync/presence";
import { followEase, pingRing } from "../../_lib/sync/teaching";
import { colourOf } from "./PresenceLayer";
import styles from "./teaching.module.css";

/**
 * The teaching tools on a shared board (spec/collaboration.md §7.1–7.5):
 * laser trails and pings drawn over the board, the follower's camera
 * (moved to each new view of the leader, eased; stopped by any pan, zoom or
 * press), the "Following {name} · Stop" and "{n} following you" chips, the
 * toasts, and what screen readers hear of reactions. Render only.
 */

const LASER = "#ff3b30";
const TOAST_MS = 4000;

const reducedMotion = () => typeof window !== "undefined" && window.matchMedia("(prefers-reduced-motion: reduce)").matches;

const sameCamera = (a: Camera, b: Camera) => Math.abs(a.x - b.x) < 1e-6 && Math.abs(a.y - b.y) < 1e-6 && Math.abs(a.zoom - b.zoom) < 1e-9;

/** Move the camera to the leader's views; stop following on any camera change of this device's own (§7.1). */
function useFollowCamera(engine: BoardEngine, teaching: LiveTeaching | null, surface: HTMLElement | null) {
  const target = teaching?.target ?? null;
  const following = teaching?.following ?? null;
  const set = useRef<Camera | null>(null);
  const animation = useRef<number | null>(null);
  const pressed = useRef(0);
  const pending = useRef(false);
  const applying = useRef(false);

  // Stop: a camera change this hook did not make, or a press on the board.
  useEffect(() => {
    if (!teaching || !following || !surface) return;
    set.current = engine.camera;
    const camera = () => {
      const now = engine.camera;
      if (applying.current) {
        set.current = now;
        return;
      }
      if (set.current && sameCamera(now, set.current)) return;
      const before = set.current;
      set.current = now;
      if (before && now.zoom !== before.zoom) teaching.stop("zoom");
      else teaching.stop("pan");
    };
    const down = () => teaching.stop("press");
    const offCamera = engine.subscribeCamera(camera);
    surface.addEventListener("pointerdown", down, { capture: true });
    return () => {
      offCamera();
      surface.removeEventListener("pointerdown", down, { capture: true });
    };
  }, [engine, following, surface, teaching]);

  // Pointers down on the board hold the camera still (a stroke, a trail or a drag in progress).
  useEffect(() => {
    if (!surface) return;
    let down = 0;
    const press = () => {
      down += 1;
      pressed.current = down;
    };
    const lift = () => {
      down = Math.max(0, down - 1);
      pressed.current = down;
    };
    surface.addEventListener("pointerdown", press, { capture: true });
    window.addEventListener("pointerup", lift, true);
    window.addEventListener("pointercancel", lift, true);
    return () => {
      surface.removeEventListener("pointerdown", press, { capture: true });
      window.removeEventListener("pointerup", lift, true);
      window.removeEventListener("pointercancel", lift, true);
    };
  }, [surface]);

  useEffect(() => {
    if (!teaching || !following || !target) return;
    const move = () => {
      const size = engine.viewport;
      if (!size || size.width <= 0) return;
      // Busy here: move when it ends (§7.1).
      if (pressed.current > 0 || engine.ui.get().editingTextId) {
        pending.current = true;
        window.setTimeout(move, 120);
        return;
      }
      pending.current = false;
      const to = followCamera(target.view, size.width, size.height);
      const from = engine.camera;
      const duration = reducedMotion() ? 0 : teaching.followMs;
      const start = performance.now();
      if (animation.current !== null) cancelAnimationFrame(animation.current);
      const step = () => {
        animation.current = null;
        if (teaching.following !== following) return;
        const next = followEase(from, to, start, duration, performance.now());
        applying.current = true;
        try {
          engine.setCamera(next);
        } finally {
          applying.current = false;
        }
        set.current = engine.camera;
        if (!sameCamera(next, to)) animation.current = requestAnimationFrame(step);
      };
      step();
    };
    move();
    return () => {
      if (animation.current !== null) cancelAnimationFrame(animation.current);
      animation.current = null;
    };
  }, [engine, following, target, teaching]);
}

/** Laser trails and ping rings on a canvas over the board, a frame at a time while any is there. */
function useLaserCanvas(engine: BoardEngine, teaching: LiveTeaching | null, canvas: HTMLCanvasElement | null) {
  useEffect(() => {
    if (!teaching || !canvas) return;
    let frame: number | null = null;
    const draw = () => {
      frame = null;
      const dpr = window.devicePixelRatio || 1;
      const width = canvas.clientWidth;
      const height = canvas.clientHeight;
      if (canvas.width !== Math.round(width * dpr) || canvas.height !== Math.round(height * dpr)) {
        canvas.width = Math.round(width * dpr);
        canvas.height = Math.round(height * dpr);
      }
      const ctx = canvas.getContext("2d");
      if (!ctx) return;
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
      ctx.clearRect(0, 0, width, height);
      const camera = engine.camera;
      const now = Date.now();
      // Trails: each segment takes its end point's opacity (§7.3).
      ctx.lineCap = "round";
      ctx.lineJoin = "round";
      for (const trail of teaching.trails.frame(now)) {
        const points = trail.points.map((point) => ({ ...toScreen(camera, point), alpha: point.alpha }));
        for (const pass of [{ blur: 6, width: 4 + 6, alpha: 0.3 }, { blur: 0, width: 4, alpha: 1 }]) {
          ctx.strokeStyle = LASER;
          ctx.lineWidth = pass.width;
          for (let i = 0; i < points.length; i += 1) {
            const a = points[i - 1] ?? points[i];
            const b = points[i];
            if (b.alpha <= 0) continue;
            ctx.globalAlpha = b.alpha * pass.alpha;
            ctx.beginPath();
            ctx.moveTo(a.x, a.y);
            ctx.lineTo(b.x + (a === b ? 0.01 : 0), b.y);
            ctx.stroke();
          }
        }
      }
      // Pings (§7.4).
      const duration = Math.max(1, teaching.pingMs);
      const reduced = reducedMotion();
      ctx.lineWidth = 3;
      for (const ping of teaching.pings) {
        const ring = pingRing(now - ping.at, duration, reduced);
        if (!ring) continue;
        const at = toScreen(camera, ping);
        if (at.x < -50 || at.y < -50 || at.x > width + 50 || at.y > height + 50) continue;
        ctx.globalAlpha = ring.alpha;
        ctx.strokeStyle = colourOf(teaching.colourOf(ping.userId));
        ctx.beginPath();
        ctx.arc(at.x, at.y, Math.max(0.5, ring.radius), 0, Math.PI * 2);
        ctx.stroke();
      }
      ctx.globalAlpha = 1;
      if (teaching.trails.busy() || teaching.pings.length > 0) frame = requestAnimationFrame(draw);
    };
    const start = () => {
      if (frame === null) frame = requestAnimationFrame(draw);
    };
    start();
    const offFrame = teaching.subscribeFrame(start);
    const offCamera = engine.subscribeCamera(start);
    return () => {
      offFrame();
      offCamera();
      if (frame !== null) cancelAnimationFrame(frame);
      canvas.getContext("2d")?.clearRect(0, 0, canvas.width, canvas.height);
    };
  }, [canvas, engine, teaching]);
}

export function TeachingLayer({ engine }: { engine: BoardEngine }) {
  const live = useLiveBoard();
  const teaching = live?.teaching ?? null;
  const t = useTeachingStrings();
  const p = usePresenceStrings();
  const [canvas, setCanvas] = useState<HTMLCanvasElement | null>(null);
  const [root, setRoot] = useState<HTMLDivElement | null>(null);
  const surface = root?.parentElement ?? null;
  useFollowCamera(engine, teaching, surface);
  useLaserCanvas(engine, teaching, canvas);

  // Toasts show for a while.
  const toast = teaching?.toast ?? null;
  const [shownToast, setShownToast] = useState<number | null>(null);
  useEffect(() => {
    if (!toast) return;
    setShownToast(toast.id);
    const timer = window.setTimeout(() => setShownToast((id) => (id === toast.id ? null : id)), TOAST_MS);
    return () => window.clearTimeout(timer);
  }, [toast]);

  const leaderName = (() => {
    if (!teaching?.following || !live?.room) return "";
    const entry = live.room.trustedEntry(teaching.following);
    return (entry && live.room.person(entry.userId)?.name) || p.someone;
  })();
  const announcement = teaching?.announcement ?? null;

  return (
    <div className={styles.layer} data-testid="teaching-layer" ref={setRoot}>
      <canvas aria-hidden="true" className={styles.canvas} data-testid="laser-canvas" ref={setCanvas} />
      <div className={styles.chips} data-board-ui="">
        {teaching?.following ? (
          <span className={styles.chip} data-testid="follow-chip">
            {t.following(leaderName)} ·
            <button className={styles.chipButton} data-testid="follow-stop" onClick={() => teaching.stop("stop")} type="button">
              {t.stop}
            </button>
          </span>
        ) : null}
        {teaching && teaching.followers > 0 ? (
          <span className={styles.chip} data-testid="leader-chip">
            {t.followingYou(teaching.followers)}
          </span>
        ) : null}
        {toast && shownToast === toast.id ? (
          <span className={styles.toast} data-testid="teaching-toast" role="status">
            {toast.kind === "left" ? t.left(toast.name || p.someone) : toast.kind === "summoned" ? t.broughtHere(toast.name || p.someone) : t.everyoneFollows}
          </span>
        ) : null}
      </div>
      <div aria-live="polite" className={styles.srOnly}>
        {announcement ? `${t.reacted(announcement.name || p.someone, t.reactions[announcement.r])} ${REACTION_EMOJI[announcement.r]}` : ""}
      </div>
    </div>
  );
}

/** Rerender with the teaching store (for components outside the live hook's reach). */
export function useTeaching(): LiveTeaching | null {
  const live = useLiveBoard();
  const teaching = live?.teaching ?? null;
  useSyncExternalStore(
    (listener) => teaching?.subscribe(listener) ?? (() => {}),
    () => teaching?.version ?? 0,
    () => 0
  );
  return teaching;
}
