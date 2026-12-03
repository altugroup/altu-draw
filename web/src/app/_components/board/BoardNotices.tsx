// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import type { BoardEngine } from "../../_lib/board/engine/BoardEngine";
import type { BoardUiState } from "../../_lib/board/engine/uiState";
import styles from "./board.module.css";

/**
 * The notice card stack at the bottom-left of the board (spec §19), top to
 * bottom: the board notice, import progress, the latest import error, and
 * import warnings.
 */
export function BoardNotices({ engine, ui }: { engine: BoardEngine; ui: BoardUiState }) {
  const { importError, importProgress, importWarnings, notice } = ui;
  if (!notice && !importProgress && !importError && importWarnings.length === 0) return null;
  return (
    <div className={styles.notices} data-board-ui="">
      {notice ? (
        <div className={styles.card} role="status">
          <span className={styles.cardText}>{notice}</span>
          <Dismiss onClick={() => engine.dismissNotice()} />
        </div>
      ) : null}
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

function Dismiss({ onClick }: { onClick: () => void }) {
  return (
    <button aria-label="Dismiss" className={styles.dismiss} onClick={onClick} type="button">
      ×
    </button>
  );
}
