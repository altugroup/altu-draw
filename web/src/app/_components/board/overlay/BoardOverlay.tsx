// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { GripHorizontal, Sticker } from "lucide-react";
import { useRef, useSyncExternalStore, type CSSProperties, type PointerEvent as ReactPointerEvent, type RefObject } from "react";
import { toBoard, toScreen, type Camera } from "../../../_lib/board/camera";
import { replaceText, type BoardEngine } from "../../../_lib/board/engine/BoardEngine";
import { saveSelectionAsSticker, selectionKey } from "../../../_lib/board/engine/contentOps";
import { activateAt } from "../../../_lib/board/engine/activation";
import { LiveEdit } from "../../../_lib/board/engine/liveEdit";
import type { BoardUiState } from "../../../_lib/board/engine/uiState";
import type { Rect } from "../../../_lib/board/geometry";
import { localPoint } from "../../../_lib/board/input/pointers";
import { pencilOnlyStore } from "../../../_lib/board/pencilOnly";
import {
  cornerScale,
  MIN_SELECTION_SIDE_PX,
  moveItems,
  scaleItems,
  selectionBounds,
} from "../../../_lib/board/selection";
import { MIN_BOX_PX, resizeBox, type Corner } from "../../../_lib/board/text";
import type { BoardImage, TextBox } from "../../../_lib/board/types";
import { beginHandleDrag } from "../handleDrag";
import { useCamera, useLiveBoard } from "../useEngineState";
import styles from "./overlay.module.css";

/**
 * Screen-space controls over the board (spec §1 layer 7, §9.6, §9.7,
 * §10.5): the marquee, the selection frame with its corners and sticker
 * pill, the edited text box's grip and corners, and the active image's
 * outline, grip and resize handle. They keep a constant size on screen.
 */
export function BoardOverlay({ engine, ui }: { engine: BoardEngine; ui: BoardUiState }) {
  const board = useLiveBoard(engine);
  const camera = useCamera(engine);
  const rootRef = useRef<HTMLDivElement | null>(null);

  const editing = ui.editingTextId ? board.texts.find((box) => box.id === ui.editingTextId) : undefined;
  const image = ui.activeImageId ? board.images.find((item) => item.id === ui.activeImageId) : undefined;
  // The frame covers text boxes at the size they are shown.
  useSyncExternalStore(engine.subscribeShown, engine.getShownVersion, engine.getShownVersion);
  const frame = ui.tool === "select" ? selectionBounds(engine.hitBoard, ui.selection) : null;

  return (
    <div className={styles.root} ref={rootRef}>
      {image ? <ImageControls camera={camera} engine={engine} image={image} /> : null}
      {editing ? <TextControls box={editing} camera={camera} engine={engine} /> : null}
      {frame ? (
        <SelectionFrame
          camera={camera}
          engine={engine}
          frame={frame}
          rootRef={rootRef}
          ui={ui}
        />
      ) : null}
      {ui.marquee ? <div className={styles.marquee} style={screenRect(camera, ui.marquee)} /> : null}
    </div>
  );
}

function screenRect(camera: Camera, rect: Rect): CSSProperties {
  const a = toScreen(camera, { x: rect.minX, y: rect.minY });
  const b = toScreen(camera, { x: rect.maxX, y: rect.maxY });
  return { height: b.y - a.y, left: a.x, top: a.y, width: b.x - a.x };
}

const boxRect = (box: { height: number; width: number; x: number; y: number }): Rect => ({
  maxX: box.x + box.width,
  maxY: box.y + box.height,
  minX: box.x,
  minY: box.y,
});

const CORNERS: Corner[] = ["nw", "ne", "se", "sw"];

/** Where a corner handle's centre goes: 7 px outside the corner. */
function cornerCentre(corner: Corner, left: number, top: number, width: number, height: number) {
  const west = corner === "nw" || corner === "sw";
  const north = corner === "nw" || corner === "ne";
  return { x: west ? left - 7 : left + width + 7, y: north ? top - 7 : top + height + 7 };
}

/**
 * A grip sits 28 px above the top-left corner, or 4 px inside the box when
 * its top edge is near the top of the view (or above it: then 4 px below
 * the top of the view, still over the box).
 */
const gripTop = (top: number) => (top < 26 ? Math.max(top, 0) + 4 : top - 28);

/** The pointer's movement since the press, in screen px. */
function dragDelta(start: { x: number; y: number }, event: PointerEvent) {
  return { dx: event.clientX - start.x, dy: event.clientY - start.y };
}

// ── Selection frame ────────────────────────────────────────────────────

function SelectionFrame({
  camera,
  engine,
  frame,
  rootRef,
  ui,
}: {
  camera: Camera;
  engine: BoardEngine;
  frame: Rect;
  rootRef: RefObject<HTMLDivElement | null>;
  ui: BoardUiState;
}) {
  const rect = screenRect(camera, frame) as { height: number; left: number; top: number; width: number };
  const ids = ui.selection;
  const key = selectionKey(ids);
  const saved = ui.savedSticker?.key === key ? ui.savedSticker.number : null;
  const lastPressType = useRef("mouse");

  // The frame covers what its first click selected, so a double-click on
  // a text box or image lands here (spec §8.1): open it. Detected from the
  // press's click count, or from `dblclick` where the browser reports none;
  // never for a pen, nor a finger in Pencil-only mode.
  const openAt = (event: { clientX: number; clientY: number }) => {
    const root = rootRef.current;
    return root ? activateAt(engine, toBoard(engine.camera, localPoint(root, event)), null) : false;
  };
  const doubleAllowed = (pointerType: string) =>
    pointerType !== "pen" && !(pointerType === "touch" && pencilOnlyStore.getSnapshot().enabled);

  const startMove = (event: ReactPointerEvent<HTMLDivElement>) => {
    lastPressType.current = event.pointerType;
    if (event.detail >= 2 && doubleAllowed(event.pointerType) && openAt(event)) {
      event.stopPropagation();
      event.preventDefault();
      return;
    }
    const origin = { x: event.clientX, y: event.clientY };
    let edit: LiveEdit | null = null;
    beginHandleDrag(event, {
      cancel: () => edit?.cancel(),
      end: () => edit?.finish(),
      move: (e) => {
        edit ??= new LiveEdit(engine, ids);
        const { dx, dy } = dragDelta(origin, e);
        const zoom = engine.camera.zoom;
        edit.update(moveItems(edit.start, ids, dx / zoom, dy / zoom));
      },
    });
  };

  const startResize = (corner: Corner) => (event: ReactPointerEvent<HTMLDivElement>) => {
    const west = corner === "nw" || corner === "sw";
    const north = corner === "nw" || corner === "ne";
    const dragged = { x: west ? frame.minX : frame.maxX, y: north ? frame.minY : frame.maxY };
    const fixed = { x: west ? frame.maxX : frame.minX, y: north ? frame.maxY : frame.minY };
    let edit: LiveEdit | null = null;
    beginHandleDrag(event, {
      cancel: () => edit?.cancel(),
      end: () => edit?.finish(),
      move: (e) => {
        const root = rootRef.current;
        if (!root) return;
        edit ??= new LiveEdit(engine, ids);
        const cam = engine.camera;
        const pointer = toBoard(cam, localPoint(root, e));
        const factor = cornerScale(fixed, dragged, pointer, frame, MIN_SELECTION_SIDE_PX / cam.zoom);
        edit.update(scaleItems(edit.start, ids, fixed, factor));
      },
    });
  };

  return (
    <>
      <div
        className={styles.frame}
        data-selection-frame=""
        onDoubleClick={(event) => {
          if (doubleAllowed(lastPressType.current)) openAt(event);
        }}
        onPointerDown={startMove}
        style={rect}
      />
      {CORNERS.map((corner) => {
        const centre = cornerCentre(corner, rect.left, rect.top, rect.width, rect.height);
        return (
          <div
            className={styles.cornerHit}
            data-corner={corner}
            key={corner}
            onPointerDown={startResize(corner)}
            style={{ left: centre.x, top: centre.y }}
          >
            <span className={styles.selectionCorner} />
          </div>
        );
      })}
      <button
        className={styles.stickerPill}
        data-saved={saved !== null || undefined}
        disabled={saved !== null}
        onClick={() => void saveSelectionAsSticker(engine)}
        onPointerDown={(event) => event.stopPropagation()}
        style={{ left: rect.left + rect.width / 2, top: rect.top - 8 }}
        title="Save as a sticker you can place on any board"
        type="button"
      >
        <Sticker aria-hidden="true" size={13} strokeWidth={2.6} />
        <span>{saved !== null ? `Saved as sticker ${saved}` : "Save as sticker"}</span>
      </button>
    </>
  );
}

// ── Text box grip and corners ──────────────────────────────────────────

function TextControls({ box, camera, engine }: { box: TextBox; camera: Camera; engine: BoardEngine }) {
  const rect = screenRect(camera, boxRect(box)) as { height: number; left: number; top: number; width: number };

  const drag = (event: ReactPointerEvent<HTMLElement>, next: (start: TextBox, dx: number, dy: number) => TextBox) => {
    const origin = { x: event.clientX, y: event.clientY };
    let edit: LiveEdit | null = null;
    let start: TextBox | null = null;
    beginHandleDrag(event, {
      cancel: () => edit?.cancel(),
      end: () => edit?.finish(),
      move: (e) => {
        edit ??= new LiveEdit(engine, [box.id]);
        start ??= edit.start.texts.find((item) => item.id === box.id) ?? null;
        if (!start) return;
        const { dx, dy } = dragDelta(origin, e);
        const zoom = engine.camera.zoom;
        edit.update(replaceText(edit.start, next(start, dx / zoom, dy / zoom)));
      },
    });
  };

  return (
    <>
      <div
        aria-label="Move box"
        className={styles.textGrip}
        onPointerDown={(event) => drag(event, (start, dx, dy) => ({ ...start, x: start.x + dx, y: start.y + dy }))}
        role="button"
        style={{ left: rect.left, top: gripTop(rect.top) }}
      >
        <GripHorizontal aria-hidden="true" size={15} strokeWidth={2.6} />
      </div>
      {CORNERS.map((corner) => {
        const centre = cornerCentre(corner, rect.left, rect.top, rect.width, rect.height);
        return (
          <div
            className={styles.cornerHit}
            data-corner={corner}
            key={corner}
            onPointerDown={(event) =>
              drag(event, (start, dx, dy) => {
                const zoom = engine.camera.zoom;
                return resizeBox(start, corner, dx, dy, MIN_BOX_PX.width / zoom, MIN_BOX_PX.height / zoom);
              })
            }
            style={{ left: centre.x, top: centre.y }}
          >
            <span className={styles.textCorner} />
          </div>
        );
      })}
    </>
  );
}

// ── Active image ───────────────────────────────────────────────────────

const MIN_IMAGE_WIDTH_PX = 36;

function ImageControls({ camera, engine, image }: { camera: Camera; engine: BoardEngine; image: BoardImage }) {
  const rect = screenRect(camera, boxRect(image)) as { height: number; left: number; top: number; width: number };

  const drag = (event: ReactPointerEvent<HTMLElement>, next: (start: BoardImage, dx: number, dy: number) => BoardImage) => {
    const origin = { x: event.clientX, y: event.clientY };
    let edit: LiveEdit | null = null;
    let start: BoardImage | null = null;
    beginHandleDrag(event, {
      cancel: () => edit?.cancel(),
      end: () => edit?.finish(),
      move: (e) => {
        edit ??= new LiveEdit(engine, [image.id]);
        start ??= edit.start.images.find((item) => item.id === image.id) ?? null;
        if (!start) return;
        const { dx, dy } = dragDelta(origin, e);
        const zoom = engine.camera.zoom;
        const moved = next(start, dx / zoom, dy / zoom);
        edit.update({
          ...edit.start,
          images: edit.start.images.map((item) => (item.id === moved.id ? moved : item)),
        });
      },
    });
  };

  return (
    <>
      <div className={styles.imageOutline} style={rect} />
      <div
        aria-label="Move image"
        className={styles.imageGrip}
        onPointerDown={(event) => drag(event, (start, dx, dy) => ({ ...start, x: start.x + dx, y: start.y + dy }))}
        role="button"
        style={{ left: rect.left, top: gripTop(rect.top) }}
      >
        <GripHorizontal aria-hidden="true" size={15} strokeWidth={2.6} />
      </div>
      <div
        aria-label="Resize image"
        className={styles.imageResize}
        onPointerDown={(event) =>
          drag(event, (start, dx) => {
            // Follows the horizontal drag only; keeps the aspect ratio and the top-left.
            const width = Math.max(MIN_IMAGE_WIDTH_PX / engine.camera.zoom, start.width + dx);
            return { ...start, height: (width * start.height) / start.width, width };
          })
        }
        role="button"
        style={{ left: rect.left + rect.width, top: rect.top + rect.height }}
      />
    </>
  );
}
