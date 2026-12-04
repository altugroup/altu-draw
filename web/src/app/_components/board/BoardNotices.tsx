// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { useEffect, useSyncExternalStore } from "react";
import type { BoardEngine } from "../../_lib/board/engine/BoardEngine";
import type { BoardUiState } from "../../_lib/board/engine/uiState";
import type { PageLayout } from "../../_lib/board/importLayout";
import { importLayoutStore } from "../../_lib/board/importLayoutSetting";
import styles from "./board.module.css";

/**
 * The notice card stack at the bottom-left of the board (spec §19), top to
 * bottom: the board notice, the page layout question (§10.3), import
 * progress, the latest import error, and import warnings.
 */
export function BoardNotices({ engine, ui }: { engine: BoardEngine; ui: BoardUiState }) {
  const { importError, importProgress, importWarnings, notice } = ui;
  const { asking } = useSyncExternalStore(
    importLayoutStore.subscribe,
    importLayoutStore.getSnapshot,
    importLayoutStore.getServerSnapshot
  );
  useEffect(() => {
    importLayoutStore.hydrate();
    // Leaving the board while asking: the import goes on without storing a choice.
    return () => importLayoutStore.cancelAsk();
  }, []);
  if (!notice && !asking && !importProgress && !importError && importWarnings.length === 0) return null;
  return (
    <div className={styles.notices} data-board-ui="">
      {notice ? (
        <div className={styles.card} role="status">
          <span className={styles.cardText}>{notice}</span>
          <Dismiss onClick={() => engine.dismissNotice()} />
        </div>
      ) : null}
      {asking ? <LayoutQuestion /> : null}
      {importProgress ? (
        <div className={styles.card} data-kind="progress" role="status">
          <span aria-hidden="true" className={styles.spinner} />
          <span className={styles.cardText}>{importProgress}</span>
        </div>
      ) : null}
      {importError ? (
        <div className={styles.card} data-kind="error" role="alert">
          <span className={styles.cardText}>{importError}</span>
          <Dismiss onClick={() => engine.ui.set({ importError: null })} />
        </div>
      ) : null}
      {importWarnings.length > 0 ? (
        <div className={styles.card} data-kind="warning" role="status">
          <div className={styles.cardText}>
            <strong className={styles.cardTitle}>Added, with some parts missing</strong>
            <ul className={styles.cardList}>
              {importWarnings.map((warning, index) => (
                <li key={index}>{warning}</li>
              ))}
            </ul>
          </div>
          <Dismiss onClick={() => engine.ui.set({ importWarnings: [] })} />
        </div>
      ) : null}
    </div>
  );
}

/**
 * "How should pages be laid out?", asked once, at the first import with more
 * than one page; the answer is kept on this device and changes in Settings.
 */
function LayoutQuestion() {
  return (
    <div aria-labelledby="import-layout-title" className={styles.card} data-testid="import-layout-prompt" role="group">
      <div className={styles.cardText}>
        <strong className={styles.cardTitle} id="import-layout-title">
          How should pages be laid out?
        </strong>
        <div className={styles.layoutChoices}>
          {(["horizontal", "vertical"] as const).map((layout) => (
            <button
              className={styles.layoutChoice}
              data-testid={`import-layout-${layout}`}
              key={layout}
              onClick={() => importLayoutStore.set(layout)}
              type="button"
            >
              <LayoutPreview layout={layout} />
              {layout === "horizontal" ? "Horizontal" : "Vertical"}
            </button>
          ))}
        </div>
        <span className={styles.layoutNote}>Used for every import from now on. You can change it in Settings.</span>
      </div>
    </div>
  );
}

/** Three little pages side by side or stacked. */
export function LayoutPreview({ layout }: { layout: PageLayout }) {
  return (
    <span aria-hidden="true" className={styles.layoutPreview} data-layout={layout}>
      <span />
      <span />
      <span />
    </span>
  );
}

function Dismiss({ onClick }: { onClick: () => void }) {
  return (
    <button aria-label="Dismiss" className={styles.dismiss} onClick={onClick} type="button">
      ×
    </button>
  );
}
