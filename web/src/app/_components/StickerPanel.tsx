// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { useMemo } from "react";
import { Plus, X } from "lucide-react";
import { BoardThumbnail } from "./BoardThumbnail";
import { removeSticker, type Sticker, useStickers } from "../_lib/stickers";
import styles from "./stickers.module.css";

type StickerPanelProps = {
  /** Whether something is selected that could become a sticker. */
  canSave: boolean;
  onPlace: (sticker: Sticker) => void;
  onSave: () => void;
};

function StickerTile({
  onPlace,
  sticker,
}: {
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

  return (
    <div className={styles.stickerTile}>
      <button
        aria-label={`Place sticker ${sticker.number} on the board`}
        className={styles.stickerPlace}
        onClick={() => onPlace(sticker)}
        title={`Place on the board — or press ${sticker.number}`}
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

/** The toolbar's sticker drawer: save the selection, or drop a saved one. */
export function StickerPanel({ canSave, onPlace, onSave }: StickerPanelProps) {
  const stickers = useStickers();

  return (
    <div className={styles.stickerPanel}>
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
          <div className={styles.stickerGrid}>
            {stickers.map((sticker) => (
              <StickerTile
                key={sticker.id}
                onPlace={onPlace}
                sticker={sticker}
              />
            ))}
          </div>
        </>
      )}
    </div>
  );
}
