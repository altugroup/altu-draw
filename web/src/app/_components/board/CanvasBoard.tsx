// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { useEffect, useLayoutEffect, useRef, useState, useSyncExternalStore, type ReactNode } from "react";
import { BoardEngine } from "../../_lib/board/engine/BoardEngine";
import { mountBoard } from "../../_lib/board/engine/mount";
import { isLightColor, LIGHT_BOARD_INK } from "../../_lib/board/background";
import { pencilOnlyStore } from "../../_lib/board/pencilOnly";
import type { Board } from "../../_lib/board/types";
import { useStrings } from "../../_lib/i18n";
import { useBoardSync } from "../../_lib/store/useStore";
import { CommentLayer } from "../share/CommentLayer";
import { PeopleStack } from "../share/PeopleStack";
import { PresenceLayer } from "../share/PresenceLayer";
import { TeachingLayer } from "../share/TeachingLayer";
import type { ShareTarget } from "../share/ShareDialog";
import { BoardNotices } from "./BoardNotices";
import styles from "./board.module.css";
import { BoardOverlay } from "./overlay/BoardOverlay";
import { TextLayer } from "./text/TextLayer";
import { Toolbar } from "./toolbar/Toolbar";
import { useKeepAwake } from "./useKeepAwake";
import { usePageTool } from "./usePageTool";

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
  /**
   * A shared board (collaboration §1.6, §1.1, §3.2): the Share button, its
   * notice and chip text; with `people`, the people on it (§6.1, §6.2).
   */
  share?: { extra?: ReactNode; notice?: ReactNode; people?: ShareTarget; readOnlyLabel?: string };
};

/**
 * One open canvas: the layered board surface, the toolbar and the notices.
 *
 * All board state and input handling live in a `BoardEngine` (plain
 * TypeScript); this component only creates it once, mounts it on its DOM
 * and connects it to the store. The parent re-creates the component (by key) when
 * the canvas id changes.
 */
export function CanvasBoard({ canvasId, initialBoard, libraryHref, readOnly = false, share, unsynced = false }: CanvasBoardProps) {
  const [engine] = useState(() => {
    const made = new BoardEngine(initialBoard);
    made.setReadOnly(readOnly);
    return made;
  });
  const ui = useSyncExternalStore(engine.ui.subscribe, engine.ui.get, engine.ui.get);
  const { lang } = useStrings();
  // The Laser and Comment tools take presses before the engine's tool (collaboration §7.3, §7.6.5).
  const extras = usePageTool(engine, !readOnly);

  const rootRef = useRef<HTMLDivElement | null>(null);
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
  const { commitLocal, isForeign, saveSoon } = sync;
  useEffect(() => {
    engine.sync = {
      commit: commitLocal,
      isForeign,
      saveSoon,
    };
  }, [commitLocal, engine, isForeign, saveSoon]);

  // The plan can change while the board is open (the subscription ends, or
  // the account subscribes): the engine follows at once.
  useEffect(() => {
    engine.setReadOnly(readOnly);
  }, [engine, readOnly]);

  // Pencil-only is read from storage after mounting (first render: off).
  useEffect(() => pencilOnlyStore.hydrate(), []);

  // The screen stays awake while the board is showing (spec §17.9).
  useKeepAwake(rootRef);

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

  // Development only: the browser checks (web/e2e) read and move the open
  // board's camera through this. The branch is removed from a production build.
  useEffect(() => {
    if (process.env.NODE_ENV !== "development") return;
    const hooks = window as unknown as { __altuEngine?: BoardEngine };
    hooks.__altuEngine = engine;
    return () => {
      if (hooks.__altuEngine === engine) delete hooks.__altuEngine;
    };
  }, [engine]);

  // On light paper the default white ink shows near-black (spec §13), and so
  // does its swatch, wherever the toolbar draws one (its title is the colour).
  const lightBoard = useSyncExternalStore(
    engine.subscribeBoard,
    () => isLightColor(engine.background.color),
    () => false
  );

  return (
    <div className={styles.root} data-light-board={lightBoard || undefined} ref={rootRef}>
      {lightBoard ? (
        <style>{`button[title="#ffffff" i] { background: ${LIGHT_BOARD_INK} !important; }`}</style>
      ) : null}
      <div className={styles.surface} data-board-surface="" data-tool={extras.tool ?? ui.tool} ref={surfaceRef}>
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
        {/* 7a. Comment pins, on every board (collaboration §7.6.5). */}
        <CommentLayer engine={engine} lang={lang} writable={!readOnly} />
        {/* 7b. Laser trails, pings, follow chips (render only, §7.1–7.5). */}
        {share?.people ? <TeachingLayer engine={engine} /> : null}
        {/* 7c. Other people: cursors, views, boxes they type in (render only). */}
        {share?.people ? <PresenceLayer engine={engine} /> : null}
        {/* 8. Notice cards. */}
        <BoardNotices engine={engine} ui={ui} />
      </div>
      <Toolbar
        engine={engine}
        extra={
          share?.people ? (
            <>
              <PeopleStack engine={engine} target={share.people} />
              {share.extra}
            </>
          ) : (
            share?.extra
          )
        }
        libraryHref={libraryHref}
        notice={share?.notice}
        readOnly={readOnly}
        readOnlyLabel={share?.readOnlyLabel}
        ui={ui}
        unsynced={unsynced}
      />
    </div>
  );
}
