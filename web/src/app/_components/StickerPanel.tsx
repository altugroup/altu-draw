// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { useEffect, useLayoutEffect, useMemo, useRef, useState, type PointerEvent as ReactPointerEvent } from "react";
import { createPortal } from "react-dom";
import { Plus, X } from "lucide-react";
import { BoardThumbnail } from "./BoardThumbnail";
import { pointerKind } from "../_lib/board/input/pointers";
import { isPalmTouch } from "../_lib/board/input/palmGuard";
import { THUMBNAIL_MARGIN } from "../_lib/board/render/thumbnail";
import { STICKER_DRAG_HOLD_MS, StickerDrag } from "../_lib/board/stickerDrag";
import type { Point } from "../_lib/board/types";
import { removeSticker, type Sticker, useStickers } from "../_lib/stickers";
import styles from "./stickers.module.css";

type StickerPanelProps = {
  /** Whether something is selected that could become a sticker. */
  canSave: boolean;
  /** A sticker dragged out of the drawer was dropped on the board at this client point. */
  onDrop: (sticker: Sticker, client: Point) => void;
  onPlace: (sticker: Sticker) => void;
  onSave: () => void;
  /** The board's zoom now: the drag preview has the size the sticker will have. */
  zoom: () => number;
};

/**
 * The board surface under a client point, or null when the point is on
 * the toolbar, a menu (the drawer itself) or outside the board.
 */
export function boardSurfaceAt(client: Point): HTMLElement | null {
  const hit = document.elementFromPoint(client.x, client.y);
  if (!hit || hit.closest("[data-palm-guard]")) return null;
  return hit.closest<HTMLElement>("[data-board-surface]");
}

/** What the drag preview shows: the sticker, where, and how big. */
type Carried = { at: Point; dragging: boolean; sticker: Sticker; zoom: number };

type DragHandlers = {
  onCarry: (carried: Omit<Carried, "zoom"> | null) => void;
  onDrop: (sticker: Sticker, client: Point) => void;
  scrollable: () => boolean;
};

function StickerTile({
  drag,
  onPlace,
  sticker,
}: {
  drag: DragHandlers;
  onPlace: (sticker: Sticker) => void;
  sticker: Sticker;
}) {
  const content = useMemo(
    () => ({
      images: sticker.images,
      strokes: sticker.strokes,
      texts: sticker.texts,
    }),
    [sticker],
  );
  const buttonRef = useRef<HTMLButtonElement | null>(null);
  const press = useRef<{ drag: StickerDrag; pointerId: number; timer: number } | null>(null);
  /** The click after a drag (or a scroll) is not a tap. */
  const swallowClick = useRef(false);
  const dragRef = useRef(drag);
  dragRef.current = drag;

  // Refs only: safe to call from the effect's teardown.
  const endRef = useRef(() => {
    const current = press.current;
    if (!current) return;
    window.clearTimeout(current.timer);
    press.current = null;
    dragRef.current.onCarry(null);
  });
  const end = () => endRef.current();

  const carry = (current: StickerDrag, at: Point) => {
    dragRef.current.onCarry(current.showsPreview ? { at, dragging: current.phase === "dragging", sticker } : null);
  };

  useEffect(() => {
    const button = buttonRef.current;
    if (!button) return;
    // A finger that drags (at once, or after resting in a grid that
    // scrolls) must not scroll the grid or the page.
    const onTouchMove = (event: TouchEvent) => {
      const current = press.current?.drag;
      if (current && (!current.waitsForHold || current.showsPreview) && event.cancelable) event.preventDefault();
    };
    const end = endRef.current;
    // Escape drops what is being carried.
    const onKey = (event: KeyboardEvent) => {
      if (event.key !== "Escape" || !press.current) return;
      if (press.current.drag.cancel() === "cancel") swallowClick.current = true;
      end();
    };
    button.addEventListener("touchmove", onTouchMove, { passive: false });
    window.addEventListener("keydown", onKey, true);
    return () => {
      button.removeEventListener("touchmove", onTouchMove);
      window.removeEventListener("keydown", onKey, true);
      end();
    };
  }, []);

  const onPointerDown = (event: ReactPointerEvent<HTMLButtonElement>) => {
    swallowClick.current = false;
    if (press.current || (event.pointerType === "mouse" && event.button !== 0)) return;
    if (event.pointerType === "touch" && isPalmTouch()) return;
    const at = { x: event.clientX, y: event.clientY };
    const current = new StickerDrag(pointerKind(event), drag.scrollable(), at, performance.now());
    let timer = 0;
    if (current.waitsForHold) {
      timer = window.setTimeout(() => {
        if (press.current?.drag !== current) return;
        current.wait(performance.now() + 1);
        carry(current, at);
      }, STICKER_DRAG_HOLD_MS);
    }
    press.current = { drag: current, pointerId: event.pointerId, timer };
    event.currentTarget.setPointerCapture?.(event.pointerId);
  };

  const onPointerMove = (event: ReactPointerEvent<HTMLButtonElement>) => {
    const current = press.current;
    if (!current || current.pointerId !== event.pointerId) return;
    const at = { x: event.clientX, y: event.clientY };
    const phase = current.drag.move(at, performance.now());
    if (phase === "scrolling") {
      swallowClick.current = true;
      end();
      return;
    }
    carry(current.drag, at);
  };

  const onPointerUp = (event: ReactPointerEvent<HTMLButtonElement>) => {
    const current = press.current;
    if (!current || current.pointerId !== event.pointerId) return;
    const at = { x: event.clientX, y: event.clientY };
    const held = current.drag.phase === "held";
    end();
    const outcome = current.drag.release(at, performance.now(), boardSurfaceAt(at) !== null);
    // A quick tap: the click that follows places it. A long one may
    // bring no click (a long press): placed here.
    if (outcome === "tap" && !held) return;
    swallowClick.current = true;
    if (outcome === "tap") onPlace(sticker);
    if (outcome === "place") drag.onDrop(sticker, at);
  };

  const onPointerCancel = (event: ReactPointerEvent<HTMLButtonElement>) => {
    const current = press.current;
    if (!current || current.pointerId !== event.pointerId) return;
    current.drag.cancel();
    swallowClick.current = true;
    end();
  };

  return (
    <div className={styles.stickerTile}>
      <button
        aria-label={`Place sticker ${sticker.number} on the board`}
        className={styles.stickerPlace}
        onClick={() => {
          if (swallowClick.current) {
            swallowClick.current = false;
            return;
          }
          onPlace(sticker);
        }}
        onPointerCancel={onPointerCancel}
        onPointerDown={onPointerDown}
        onPointerMove={onPointerMove}
        onPointerUp={onPointerUp}
        ref={buttonRef}
        title={`Place on the board — or drag it there, or press ${sticker.number}`}
        type="button"
      >
        <span aria-hidden="true" className={styles.stickerNumber}>
          {sticker.number}
        </span>
        <BoardThumbnail className={styles.stickerThumb} content={content} />
      </button>
      <button
        aria-label="Delete sticker"
        className={styles.stickerRemove}
        onClick={() => void removeSticker(sticker.id)}
        title="Delete sticker"
        type="button"
      >
        <X aria-hidden="true" size={12} strokeWidth={2.8} />
      </button>
    </div>
  );
}

/** Largest side of the drag preview, in CSS px. */
const PREVIEW_MAX = 2000;
/** Smallest side of the drag preview, so a tiny sticker can still be seen. */
const PREVIEW_MIN = 24;

/**
 * The sticker under the pointer while it is carried: as big as it will be
 * on the board at the current zoom, centred on the pointer.
 */
function DragPreview({ carried }: { carried: Carried }) {
  const { sticker, zoom } = carried;
  const content = useMemo(
    () => ({ images: sticker.images, strokes: sticker.strokes, texts: sticker.texts }),
    [sticker],
  );
  // The thumbnail keeps a margin round the content: grow the box by it.
  const grow = 1 / (1 - 2 * THUMBNAIL_MARGIN);
  const fit = (side: number) => Math.min(PREVIEW_MAX, Math.max(PREVIEW_MIN, side * zoom * grow));
  const width = fit(sticker.width);
  const height = fit(sticker.height);
  return createPortal(
    <div
      aria-hidden="true"
      className={styles.stickerPreview}
      data-dragging={carried.dragging ? "" : undefined}
      data-testid="sticker-drag-preview"
      style={{
        height,
        transform: `translate(${carried.at.x - width / 2}px, ${carried.at.y - height / 2}px)`,
        width,
      }}
    >
      <BoardThumbnail className={styles.stickerThumb} content={content} />
    </div>,
    document.body,
  );
}

/** The toolbar's sticker drawer: save the selection, or drop a saved one. */
export function StickerPanel({ canSave, onDrop, onPlace, onSave, zoom }: StickerPanelProps) {
  const stickers = useStickers();
  const gridRef = useRef<HTMLDivElement | null>(null);
  const [carried, setCarried] = useState<Carried | null>(null);
  const [scrolls, setScrolls] = useState(false);
  const zoomRef = useRef(zoom);
  zoomRef.current = zoom;
  const onDropRef = useRef(onDrop);
  onDropRef.current = onDrop;

  const drag = useMemo<DragHandlers>(
    () => ({
      onCarry: (next) => setCarried(next ? { ...next, zoom: zoomRef.current() } : null),
      onDrop: (sticker, client) => onDropRef.current(sticker, client),
      scrollable: () => {
        const grid = gridRef.current;
        return grid !== null && grid.scrollHeight > grid.clientHeight + 1;
      },
    }),
    [],
  );
  // A grid that scrolls leaves vertical swipes to the browser (touch-action).
  useLayoutEffect(() => {
    const grid = gridRef.current;
    if (!grid) {
      setScrolls(false);
      return;
    }
    const measure = () => setScrolls(drag.scrollable());
    measure();
    const observer = new ResizeObserver(measure);
    observer.observe(grid);
    return () => observer.disconnect();
  }, [drag, stickers.length]);

  return (
    <div className={styles.stickerPanel} data-sticker-dragging={carried?.dragging ? "" : undefined}>
      <button
        className={styles.stickerSave}
        disabled={!canSave}
        onClick={onSave}
        title={
          canSave
            ? "Save the selection as a sticker"
            : "Select part of the board first (V)"
        }
        type="button"
      >
        <Plus aria-hidden="true" size={14} strokeWidth={2.8} />
        <span>Save selection as sticker</span>
      </button>
      {stickers.length === 0 ? (
        <p className={styles.stickerEmpty}>
          No stickers yet. Select part of the board with the Select tool and
          save it here.
        </p>
      ) : (
        <>
          <p className={styles.stickerHint}>
            Press a sticker&apos;s number on the board to place it at the
            pointer.
          </p>
          <div className={styles.stickerGrid} data-scrolls={scrolls ? "" : undefined} ref={gridRef}>
            {stickers.map((sticker) => (
              <StickerTile
                drag={drag}
                key={sticker.id}
                onPlace={onPlace}
                sticker={sticker}
              />
            ))}
          </div>
        </>
      )}
      {carried ? <DragPreview carried={carried} /> : null}
    </div>
  );
}
