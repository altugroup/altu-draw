// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { useEffect, useLayoutEffect, useRef, useState, useSyncExternalStore } from "react";
import { BoardEngine } from "../../_lib/board/engine/BoardEngine";
import { mountBoard } from "../../_lib/board/engine/mount";
import { pencilOnlyStore } from "../../_lib/board/pencilOnly";
import type { Board } from "../../_lib/board/types";
import { useBoardSync } from "../../_lib/store/useStore";
import { BoardNotices } from "./BoardNotices";
import styles from "./board.module.css";
import { BoardOverlay } from "./overlay/BoardOverlay";
import { TextLayer } from "./text/TextLayer";
import { Toolbar } from "./toolbar/Toolbar";

type CanvasBoardProps = {
  canvasId: string;
  /** The loaded board: shown on open and history step 0 (spec §17). */
  initialBoard: Board;
  /** "All boards": the library folder this canvas is in. */
  libraryHref: string;
  /** Read-only on the free plan (spec §17.8): nothing on the board changes. */
  readOnly?: boolean;
  /** Changes made here that the server refused because the board is read-only. */
  unsynced?: boolean;
};

/**
 * One open canvas: the layered board surface, the toolbar and the notices.
 *
 * All board state and input handling live in a `BoardEngine` (plain
 * TypeScript); this component only creates it once, mounts it on its DOM
 * and connects it to the store. The parent re-creates the component (by key) when
 * the canvas id changes.
 */
export function CanvasBoard({ canvasId, initialBoard, libraryHref, readOnly = false, unsynced = false }: CanvasBoardProps) {
  const [engine] = useState(() => {
    const made = new BoardEngine(initialBoard);
    made.setReadOnly(readOnly);
    return made;
  });
  const ui = useSyncExternalStore(engine.ui.subscribe, engine.ui.get, engine.ui.get);

  const surfaceRef = useRef<HTMLDivElement | null>(null);
  const boardRef = useRef<HTMLCanvasElement | null>(null);
  const liveRef = useRef<HTMLCanvasElement | null>(null);
  const frontRef = useRef<HTMLCanvasElement | null>(null);
  const previewRef = useRef<HTMLDivElement | null>(null);

  // What the store can ask of the board (spec §17).
  const sync = useBoardSync(canvasId, {
    applyRemote: (apply) => engine.applyRemote(apply),
    getBoard: () => engine.board,
  });

  // What the board tells the store. Strokes in progress stay on this device.
  const { commitLocal, saveSoon } = sync;
  useEffect(() => {
    engine.sync = {
      commit: commitLocal,
      saveSoon,
    };
  }, [commitLocal, engine, saveSoon]);

  // The plan can change while the board is open (the subscription ends, or
  // the account subscribes): the engine follows at once.
  useEffect(() => {
    engine.setReadOnly(readOnly);
  }, [engine, readOnly]);

  // Pencil-only is read from storage after mounting (first render: off).
  useEffect(() => pencilOnlyStore.hydrate(), []);

  useEffect(() => {
    const elements = {
      board: boardRef.current,
      front: frontRef.current,
      live: liveRef.current,
      preview: previewRef.current,
      surface: surfaceRef.current,
    };
    if (Object.values(elements).some((element) => !element)) return;
    return mountBoard(engine, elements as Parameters<typeof mountBoard>[1]);
  }, [engine]);

  // Leaving the canvas (spec §17): commit a stroke in progress, cancel a
  // handle drag and record an open typing session, all before the store saves
  // and lets go of the board — layout cleanups run before the store hook's
  // passive cleanup, which saves at once.
  useLayoutEffect(() => () => engine.finishOpenActions(), [engine]);
  useEffect(() => () => engine.dispose(), [engine]);

  return (
    <div className={styles.root}>
      <div className={styles.surface} data-tool={ui.tool} ref={surfaceRef}>
        {/* 1. Background, grid, behind-ink images, fills and ink. The input target. */}
        <canvas className={styles.layer} ref={boardRef} />
        {/* 2. The stroke in progress. (Layer 3 of spec §1 is no more.) */}
        <canvas aria-hidden="true" className={styles.overlay} ref={liveRef} />
        {/* 4. Images in front of the ink. */}
        <canvas aria-hidden="true" className={styles.overlay} ref={frontRef} />
        {/* 5. Brush preview circle. */}
        <div aria-hidden="true" className={styles.preview} ref={previewRef} />
        {/* 6. Text boxes; the one being edited above the rest. */}
        <TextLayer engine={engine} ui={ui} />
        {/* 7. Selection frame, marquee and handles. */}
        <BoardOverlay engine={engine} ui={ui} />
        {/* 8. Notice cards. */}
        <BoardNotices engine={engine} ui={ui} />
      </div>
      <Toolbar engine={engine} libraryHref={libraryHref} readOnly={readOnly} ui={ui} unsynced={unsynced} />
    </div>
  );
}
