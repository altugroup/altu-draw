// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import "katex/dist/katex.min.css";
import { memo, useEffect, useLayoutEffect, useMemo, useRef, type CSSProperties } from "react";
import type { BoardEngine } from "../../../_lib/board/engine/BoardEngine";
import { growText, setText } from "../../../_lib/board/engine/textEditing";
import type { BoardUiState } from "../../../_lib/board/engine/uiState";
import { pencilOnlyStore } from "../../../_lib/board/pencilOnly";
import { backgroundOf, isLightColor, shownInk } from "../../../_lib/board/background";
import { hasLatex, TEXT_LINE_HEIGHT, TEXT_PADDING } from "../../../_lib/board/text";
import type { TextBox } from "../../../_lib/board/types";
import { useCamera, useLiveBoard } from "../useEngineState";
import { latexToHtml } from "./latex";
import styles from "./text.module.css";

/**
 * Text boxes (spec §1 layer 6, §9.6). They live in a "world" layer that the
 * camera transform moves and scales as a whole, so boxes are laid out in
 * board units and scale with zoom without re-rendering each one. The box
 * being edited is drawn last, above the others.
 */
export function TextLayer({ engine, ui }: { engine: BoardEngine; ui: BoardUiState }) {
  const board = useLiveBoard(engine);
  const camera = useCamera(engine);
  const interactive = ui.tool === "text";
  const editing = ui.editingTextId ? board.texts.find((box) => box.id === ui.editingTextId) : undefined;
  // White text on light paper is shown near-black (spec §13); the stored colour stays.
  const light = isLightColor(backgroundOf(board).color);

  const style = {
    "--zoom": camera.zoom,
    transform: `translate(${camera.x}px, ${camera.y}px) scale(${camera.zoom})`,
  } as CSSProperties;

  return (
    <div className={styles.world} style={style}>
      {board.texts.map((box) =>
        box.id === ui.editingTextId ? null : (
          <TextDisplay
            box={box}
            engine={engine}
            interactive={interactive}
            key={box.id}
            latex={ui.latex}
            light={light}
          />
        )
      )}
      {editing ? <TextEditor box={editing} engine={engine} key={editing.id} light={light} /> : null}
    </div>
  );
}

const boxStyle = (box: TextBox, light: boolean): CSSProperties => ({
  color: shownInk(box.color, light),
  fontSize: box.fontSize,
  left: box.x,
  lineHeight: TEXT_LINE_HEIGHT,
  padding: `${TEXT_PADDING.y}px ${TEXT_PADDING.x}px`,
  top: box.y,
  width: box.width,
});

const TextDisplay = memo(function TextDisplay({
  box,
  engine,
  interactive,
  latex,
  light,
}: {
  box: TextBox;
  engine: BoardEngine;
  interactive: boolean;
  latex: boolean;
  light: boolean;
}) {
  const html = useMemo(
    () => (latex && hasLatex(box.text) ? latexToHtml(box.text) : null),
    [box.text, latex]
  );
  const ref = useRef<HTMLDivElement | null>(null);

  // Rendered LaTeX can be taller than the box's stored height: the box is
  // shown grown to fit (min-height), and the engine learns the shown height
  // so hit-testing and the selection frame match what is on screen. Sizes
  // inside the scaled world layer are board units.
  useLayoutEffect(() => {
    const element = ref.current;
    if (!element) return;
    const report = () => engine.noteShownHeight(box.id, element.offsetHeight);
    report();
    if (typeof ResizeObserver === "undefined") return;
    const observer = new ResizeObserver(report);
    observer.observe(element);
    return () => observer.disconnect();
  }, [box, engine, html]);
  useEffect(() => () => engine.forgetShownHeight(box.id), [box.id, engine]);

  return (
    <div
      className={styles.box}
      data-interactive={interactive || undefined}
      data-text-id={box.id}
      ref={ref}
      onPointerDown={
        interactive
          ? (event) => {
              // In Pencil-only mode a finger only navigates.
              if (event.pointerType === "touch" && pencilOnlyStore.getSnapshot().enabled) return;
              if (event.pointerType === "mouse" && event.button !== 0) return;
              event.stopPropagation();
              // Keep focus where the editor will put it (the mouse press
              // would otherwise move focus off the new textarea).
              event.preventDefault();
              engine.ui.set({ activeImageId: null });
              engine.setEditingText(box.id);
            }
          : undefined
      }
      style={{ ...boxStyle(box, light), minHeight: box.height }}
    >
      {html !== null ? <span dangerouslySetInnerHTML={{ __html: html }} /> : box.text}
    </div>
  );
});

/** How long after editing starts a stray click may still steal focus. */
const REFOCUS_WINDOW_MS = 1000;

function TextEditor({ box, engine, light }: { box: TextBox; engine: BoardEngine; light: boolean }) {
  const ref = useRef<HTMLTextAreaElement | null>(null);

  // Focus without scrolling, caret at the end. The press that started
  // editing may be followed by its own mouse events, which move focus to
  // the board; put it back if that happens right away.
  useEffect(() => {
    const element = ref.current;
    if (!element) return;
    const focus = () => {
      if (document.activeElement === element) return;
      element.focus({ preventScroll: true });
      const end = element.value.length;
      element.setSelectionRange(end, end);
    };
    focus();
    const started = performance.now();
    const refocus = () => {
      if (performance.now() - started < REFOCUS_WINDOW_MS) requestAnimationFrame(focus);
    };
    window.addEventListener("mouseup", refocus, true);
    window.addEventListener("touchend", refocus, true);
    window.addEventListener("click", refocus, true);
    return () => {
      window.removeEventListener("mouseup", refocus, true);
      window.removeEventListener("touchend", refocus, true);
      window.removeEventListener("click", refocus, true);
    };
  }, []);

  // Grow to fit the content; never shrink. Width stays fixed and text wraps.
  useLayoutEffect(() => {
    const element = ref.current;
    if (!element) return;
    const needed = element.scrollHeight;
    if (needed > box.height + 0.5) growText(engine, box.id, needed);
  }, [box.fontSize, box.height, box.id, box.text, box.width, engine]);

  return (
    <textarea
      aria-label="Text box"
      className={styles.editor}
      data-text-id={box.id}
      onChange={(event) => setText(engine, box.id, event.target.value)}
      onPointerDown={(event) => event.stopPropagation()}
      placeholder="Type here…"
      ref={ref}
      spellCheck={false}
      style={{ ...boxStyle(box, light), height: box.height }}
      value={box.text}
    />
  );
}
