// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { useCallback, useEffect, useRef, useState } from "react";

import styles from "./notFound.module.css";

/**
 * The body of the 404 page: a hand-drawn "404" on a navy dot-grid board,
 * with the board itself drawable, as in the app. Picks Swedish for /sv/*
 * paths (not-found has no route params to read the language from).
 */

const COPY = {
  en: {
    clear: "Clear",
    doodle: "Lost? Doodle while you're here.",
    home: "Go to the home page",
    open: "Open your boards",
    text: "This page isn't on the board. The link may be old, or the page may have moved.",
    title: "Page not found",
  },
  sv: {
    clear: "Rensa",
    doodle: "Vilse? Klottra lite medan du är här.",
    home: "Till startsidan",
    open: "Öppna dina tavlor",
    text: "Den här sidan finns inte på tavlan. Länken kan vara gammal, eller så har sidan flyttat.",
    title: "Sidan hittades inte",
  },
} as const;

/** "404" as three pen strokes (viewBox 0 0 620 260). */
const DIGITS = [
  { d: "M128 34 C 104 74, 72 126, 44 168 C 92 166, 138 164, 176 166 M132 92 C 130 140, 132 188, 134 226", ink: "yellow" },
  { d: "M312 34 C 248 30, 236 120, 246 168 C 256 220, 302 232, 334 214 C 380 188, 382 92, 356 54 C 342 34, 318 30, 296 40", ink: "teal" },
  { d: "M498 34 C 474 74, 442 126, 414 168 C 462 166, 508 164, 546 166 M502 92 C 500 140, 502 188, 504 226", ink: "pink" },
] as const;

const INKS = ["#ffde59", "#94dede", "#f7b5a6", "#ffffff"];

type Point = { x: number; y: number };
type Stroke = { ink: string; points: Point[] };

function drawStroke(ctx: CanvasRenderingContext2D, { ink, points }: Stroke) {
  if (points.length === 0) return;
  ctx.strokeStyle = ink;
  ctx.fillStyle = ink;
  if (points.length === 1) {
    ctx.beginPath();
    ctx.arc(points[0].x, points[0].y, 3, 0, Math.PI * 2);
    ctx.fill();
    return;
  }
  ctx.beginPath();
  ctx.moveTo(points[0].x, points[0].y);
  for (let i = 1; i < points.length - 1; i++) {
    const mid = { x: (points[i].x + points[i + 1].x) / 2, y: (points[i].y + points[i + 1].y) / 2 };
    ctx.quadraticCurveTo(points[i].x, points[i].y, mid.x, mid.y);
  }
  const last = points[points.length - 1];
  ctx.lineTo(last.x, last.y);
  ctx.stroke();
}

export function NotFoundBody() {
  const lang = usePathname()?.startsWith("/sv") ? "sv" : "en";
  const t = COPY[lang];

  const canvasRef = useRef<HTMLCanvasElement>(null);
  const strokes = useRef<Stroke[]>([]);
  const active = useRef<{ id: number; stroke: Stroke } | null>(null);
  const [drawn, setDrawn] = useState(false);

  const redraw = useCallback(() => {
    const canvas = canvasRef.current;
    const ctx = canvas?.getContext("2d");
    if (!canvas || !ctx) return;
    const dpr = window.devicePixelRatio || 1;
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.clearRect(0, 0, canvas.width, canvas.height);
    ctx.lineCap = "round";
    ctx.lineJoin = "round";
    ctx.lineWidth = 6;
    for (const s of strokes.current) drawStroke(ctx, s);
  }, []);

  // Keep the backing store at device resolution; strokes live in CSS px.
  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) return;
    const fit = () => {
      const dpr = window.devicePixelRatio || 1;
      const { height, width } = canvas.getBoundingClientRect();
      canvas.width = Math.round(width * dpr);
      canvas.height = Math.round(height * dpr);
      redraw();
    };
    const observer = new ResizeObserver(fit);
    observer.observe(canvas);
    fit();
    return () => observer.disconnect();
  }, [redraw]);

  const point = (e: React.PointerEvent<HTMLCanvasElement>): Point => {
    const r = e.currentTarget.getBoundingClientRect();
    return { x: e.clientX - r.left, y: e.clientY - r.top };
  };

  const onPointerDown = (e: React.PointerEvent<HTMLCanvasElement>) => {
    if (active.current || (e.pointerType === "mouse" && e.button !== 0)) return;
    try {
      e.currentTarget.setPointerCapture(e.pointerId);
    } catch {
      // The pointer is already gone (or synthetic): draw without capture.
    }
    const stroke = { ink: INKS[strokes.current.length % INKS.length], points: [point(e)] };
    strokes.current.push(stroke);
    active.current = { id: e.pointerId, stroke };
    setDrawn(true);
    redraw();
  };

  const onPointerMove = (e: React.PointerEvent<HTMLCanvasElement>) => {
    if (active.current?.id !== e.pointerId) return;
    const coalesced = e.nativeEvent.getCoalescedEvents?.() ?? [];
    const events = coalesced.length > 0 ? coalesced : [e.nativeEvent];
    const r = e.currentTarget.getBoundingClientRect();
    for (const ev of events) active.current.stroke.points.push({ x: ev.clientX - r.left, y: ev.clientY - r.top });
    redraw();
  };

  const onPointerEnd = (e: React.PointerEvent<HTMLCanvasElement>) => {
    if (active.current?.id === e.pointerId) active.current = null;
  };

  const clear = () => {
    strokes.current = [];
    setDrawn(false);
    redraw();
  };

  return (
    <main className={styles.board} lang={lang}>
      <canvas
        aria-hidden="true"
        className={styles.canvas}
        onPointerCancel={onPointerEnd}
        onPointerDown={onPointerDown}
        onPointerMove={onPointerMove}
        onPointerUp={onPointerEnd}
        ref={canvasRef}
      />
      <div className={styles.content}>
        <svg aria-hidden="true" className={styles.digits} viewBox="0 0 620 260">
          {DIGITS.map((digit, i) => (
            <path d={digit.d} data-ink={digit.ink} key={digit.ink} pathLength={1} style={{ animationDelay: `${0.15 + i * 0.45}s` }} />
          ))}
        </svg>
        <h1 className={styles.title}>{t.title}</h1>
        <p className={styles.text}>{t.text}</p>
        <div className={styles.actions}>
          <Link className={styles.primary} href={lang === "sv" ? "/sv" : "/"}>
            {t.home}
          </Link>
          <Link className={styles.secondary} href="/app">
            {t.open}
          </Link>
        </div>
        <p className={styles.hint}>
          {drawn ? (
            <button className={styles.clear} onClick={clear} type="button">
              {t.clear}
            </button>
          ) : (
            t.doodle
          )}
        </p>
      </div>
    </main>
  );
}
