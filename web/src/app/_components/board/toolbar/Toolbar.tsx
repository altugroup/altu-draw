// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { useStrings } from "../../../_lib/i18n";
import { openPaywall, openSettings } from "../../../_lib/ui/dialogs";
import {
  Eraser,
  LayoutGrid,
  Lightbulb,
  MousePointer2,
  PaintBucket,
  Palette,
  Pen,
  Redo,
  Sticker,
  Trash2,
  Type,
  Undo,
} from "lucide-react";
import Link from "next/link";
import { useState, type PointerEvent as ReactPointerEvent, type ReactNode } from "react";
import { toBoard } from "../../../_lib/board/camera";
import type { BoardEngine } from "../../../_lib/board/engine/BoardEngine";
import {
  deleteActive,
  moveActiveImageLayer,
  placeSticker,
  saveSelectionAsSticker,
} from "../../../_lib/board/engine/contentOps";
import type { BoardUiState } from "../../../_lib/board/engine/uiState";
import { canMoveLayer } from "../../../_lib/board/layers";
import { PALETTE, QUICK_COLOURS } from "../../../_lib/board/tools";
import { StickerPanel } from "../../StickerPanel";
import { AccountButton } from "../../AccountButton";
import { Popover } from "../../ui/Popover";
import { useLiveBoard } from "../useEngineState";
import { MoreMenu } from "./MoreMenu";
import { ShapePicker } from "./ShapePicker";
import styles from "./toolbar.module.css";

/**
 * The floating toolbar (spec §14): All boards, undo, redo, the tools
 * group, the shape dropdown, quick colours, more colours, Delete, the layer
 * buttons, stickers, the account menu and the "⋯" menu.
 *
 * The whole toolbar is a palm-guarded zone (spec §4.5).
 */
export function Toolbar({
  engine,
  libraryHref,
  readOnly = false,
  ui,
  unsynced = false,
}: {
  /** Read-only on the free plan (spec §17.8): the tools give way to a notice. */
  readOnly?: boolean;
  engine: BoardEngine;
  libraryHref: string;
  ui: BoardUiState;
  /** The board has changes the server refused because it is read-only. */
  unsynced?: boolean;
}) {
  const { t } = useStrings();
  const [confirmClear, setConfirmClear] = useState(false);
  const drawing = ui.tool === "draw";
  const showDelete =
    ui.activeImageId !== null || ui.editingTextId !== null || ui.selection.length > 0;

  return (
    <div className={styles.dock} data-palm-guard="">
      <div aria-label="Board tools" className={styles.toolbar} role="toolbar">
        <Link
          aria-label="All boards"
          className={styles.iconButton}
          href={libraryHref}
          title="All boards"
        >
          <LayoutGrid aria-hidden="true" size={18} strokeWidth={2.6} />
        </Link>
        <Divider />
        {readOnly ? (
          <span className={styles.readOnlyChip} data-testid="read-only-chip">
            {t.readOnlyBadge}
          </span>
        ) : (
          <>
        <button
          aria-label="Undo"
          className={styles.iconButton}
          disabled={!ui.canUndo}
          onClick={() => engine.undo()}
          title="Undo"
          type="button"
        >
          <Undo aria-hidden="true" size={18} strokeWidth={2.6} />
        </button>
        <button
          aria-label="Redo"
          className={styles.iconButton}
          disabled={!ui.canRedo}
          onClick={() => engine.redo()}
          title="Redo"
          type="button"
        >
          <Redo aria-hidden="true" size={18} strokeWidth={2.6} />
        </button>
        <Divider />

        <div aria-label="Tools" className={styles.toolGroup} role="group">
          <ToolButton
            active={ui.tool === "select"}
            hints={ui.hints}
            icon={<MousePointer2 aria-hidden="true" size={14} strokeWidth={2.6} />}
            keyName="V"
            label="Select"
            onClick={() => engine.setTool("select")}
            title="Select — drag an area, then move or resize it"
          />
          <ToolButton
            active={drawing && ui.brush === "pen"}
            hints={ui.hints}
            icon={<Pen aria-hidden="true" size={14} strokeWidth={2.6} />}
            keyName="P"
            label="Pen"
            onClick={() => engine.setBrush("pen")}
          />
          <ToolButton
            active={drawing && ui.brush === "neon"}
            hints={ui.hints}
            icon={<Lightbulb aria-hidden="true" size={14} strokeWidth={2.6} />}
            keyName="N"
            label="Neon"
            onClick={() => engine.setBrush("neon")}
          />
          <ToolButton
            active={drawing && ui.brush === "eraser"}
            hints={ui.hints}
            icon={<Eraser aria-hidden="true" size={14} strokeWidth={2.6} />}
            keyName="X"
            label="Stroke eraser"
            onClick={() => engine.setBrush("eraser")}
          />
          <ToolButton
            active={ui.tool === "fill"}
            hints={ui.hints}
            icon={<PaintBucket aria-hidden="true" size={14} strokeWidth={2.6} />}
            keyName="K"
            label="Fill"
            onClick={() => engine.setTool("fill")}
            title="Fill — tap inside a closed shape to colour it in"
          />
          <ToolButton
            active={ui.tool === "text"}
            hints={ui.hints}
            icon={<Type aria-hidden="true" size={14} strokeWidth={2.6} />}
            keyName="T"
            label="Text"
            onClick={() => engine.setTool("text")}
          />
        </div>

        <ShapePicker hints={ui.hints} onChange={(shape) => engine.setShape(shape)} value={ui.shape} />

        <div aria-label="Quick colours" className={styles.swatches} role="group">
          {QUICK_COLOURS.map((colour) => (
            <button
              aria-label={`Use ${colour}`}
              aria-pressed={ui.color.toLowerCase() === colour.toLowerCase()}
              className={styles.swatch}
              key={colour}
              onClick={() => engine.setColor(colour)}
              onPointerDown={keepTextFocus}
              style={{ background: colour }}
              title={colour}
              type="button"
            />
          ))}
        </div>

        <Popover
          ariaLabel="More colours"
          panelClassName={styles.palettePanel}
          title="More colours"
          trigger={<Palette aria-hidden="true" size={18} strokeWidth={2.6} />}
          triggerClassName={styles.iconButton}
        >
          <div className={styles.palette} role="group" aria-label="Colours">
            {PALETTE.map((colour) => (
              <button
                aria-label={`Use ${colour}`}
                aria-pressed={ui.color.toLowerCase() === colour.toLowerCase()}
                className={styles.paletteSwatch}
                key={colour}
                onClick={() => engine.setColor(colour)}
                onPointerDown={keepTextFocus}
                style={{ background: colour }}
                title={colour}
                type="button"
              />
            ))}
          </div>
        </Popover>

        {showDelete ? (
          <button
            aria-label="Delete"
            className={styles.iconButton}
            onClick={() => deleteActive(engine)}
            title="Delete (⌫)"
            type="button"
          >
            <Trash2 aria-hidden="true" size={18} strokeWidth={2.6} />
          </button>
        ) : null}

        {ui.activeImageId ? (
          <LayerButtons engine={engine} hints={ui.hints} imageId={ui.activeImageId} />
        ) : null}

        <Popover
          ariaLabel="Stickers"
          panelClassName={styles.stickerDrawer}
          title="Stickers"
          trigger={<Sticker aria-hidden="true" size={18} strokeWidth={2.6} />}
          triggerClassName={styles.iconButton}
        >
          {(close) => (
            <StickerPanel
              canSave={ui.selection.length > 0}
              onPlace={(sticker) => {
                placeSticker(engine, sticker, toBoard(engine.camera, engine.viewCenterScreen()));
                close();
              }}
              onSave={() => void saveSelectionAsSticker(engine)}
            />
          )}
        </Popover>

          </>
        )}

        <AccountButton triggerClassName={styles.iconButton} />
        <MoreMenu engine={engine} onAskClear={() => setConfirmClear(true)} readOnly={readOnly} ui={ui} />
      </div>

      {readOnly || unsynced ? (
        <div className={styles.readOnly} data-testid="read-only-banner" role="status">
          {readOnly ? <p>{t.readOnlyBanner}</p> : null}
          {unsynced ? <p data-testid="read-only-unsynced">{t.readOnlyUnsynced}</p> : null}
          <div className={styles.readOnlyActions}>
            <button className={styles.confirmDanger} data-testid="read-only-subscribe" onClick={() => openPaywall("settings")} type="button">
              {t.readOnlySubscribe}
            </button>
            <button className={styles.textButton} data-testid="read-only-export" onClick={() => openSettings("export")} type="button">
              {t.readOnlyExport}
            </button>
          </div>
        </div>
      ) : null}

      {confirmClear && !readOnly ? (
        <div className={styles.confirm} role="alertdialog" aria-label="Clear the whole board?">
          <span>Clear the whole board?</span>
          <button
            className={styles.confirmDanger}
            onClick={() => {
              setConfirmClear(false);
              engine.clearBoard();
            }}
            type="button"
          >
            Clear
          </button>
          <button
            className={styles.textButton}
            onClick={() => setConfirmClear(false)}
            type="button"
          >
            Cancel
          </button>
        </div>
      ) : null}
    </div>
  );
}

/** Layer down / up for the active image (spec §14.2 item 10). */
function LayerButtons({ engine, hints, imageId }: { engine: BoardEngine; hints: boolean; imageId: string }) {
  const images = useLiveBoard(engine).images;
  return (
    <>
      <button
        className={styles.textButton}
        disabled={!canMoveLayer(images, imageId, -1)}
        onClick={() => moveActiveImageLayer(engine, -1)}
        title="Send back ([)"
        type="button"
      >
        Layer down
        {hints ? <kbd className={styles.keyCap}>[</kbd> : null}
      </button>
      <button
        className={styles.textButton}
        disabled={!canMoveLayer(images, imageId, 1)}
        onClick={() => moveActiveImageLayer(engine, 1)}
        title="Bring forward (])"
        type="button"
      >
        Layer up
        {hints ? <kbd className={styles.keyCap}>]</kbd> : null}
      </button>
    </>
  );
}

/**
 * Colour swatches don't take focus, so a text box being edited keeps its
 * caret while it is recoloured (the click still fires).
 */
const keepTextFocus = (event: ReactPointerEvent) => event.preventDefault();

function Divider() {
  return <span aria-hidden="true" className={styles.divider} />;
}

function ToolButton({
  active,
  hints,
  icon,
  keyName,
  label,
  onClick,
  title,
}: {
  active: boolean;
  hints: boolean;
  icon: ReactNode;
  keyName: string;
  label: string;
  onClick: () => void;
  title?: string;
}) {
  return (
    <button
      aria-label={label}
      aria-pressed={active}
      className={styles.toolButton}
      onClick={onClick}
      title={title ?? `${label} (${keyName})`}
      type="button"
    >
      {icon}
      {hints ? <kbd className={styles.keyCap}>{keyName}</kbd> : null}
    </button>
  );
}
