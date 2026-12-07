// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { CheckCheck, Ellipsis, Flag, Grid3x3, Keyboard, LocateFixed, MessageSquare, MessageSquarePlus, PencilLine, Sigma, Trash2, Wallpaper, Zap } from "lucide-react";
import { useState, useSyncExternalStore, type ReactNode } from "react";
import {
  formatZoom,
  sliderToZoom,
  ZOOM_SLIDER,
  zoomToSlider,
} from "../../../_lib/board/camera";
import type { BoardEngine } from "../../../_lib/board/engine/BoardEngine";
import type { BoardUiState } from "../../../_lib/board/engine/uiState";
import { rememberBackground } from "../../../_lib/board/lastBackground";
import { pencilOnlyStore } from "../../../_lib/board/pencilOnly";
import { useStrings } from "../../../_lib/i18n";
import { useSafetyStrings } from "../../../_lib/share/safetyStrings";
import { useTeachingStrings } from "../../../_lib/share/teachingStrings";
import { getApp } from "../../../_lib/store/account";
import { boardExtras } from "../../../_lib/store/boardExtras";
import { useLiveBoard, useSharing } from "../../../_lib/store/useShare";
import { OPACITY, SIZE } from "../../../_lib/board/tools";
import { useSafety } from "../../share/Safety";
import { Popover } from "../../ui/Popover";
import { BackgroundPanel } from "./BackgroundPanel";
import styles from "./toolbar.module.css";

const subscribeNothing = () => () => {};

/** The "⋯" menu (spec §14.4): Size, Opacity and Zoom sliders, then tiles. */
export function MoreMenu({
  engine,
  onAskClear,
  readOnly = false,
  ui,
}: {
  readOnly?: boolean;
  engine: BoardEngine;
  onAskClear: () => void;
  ui: BoardUiState;
}) {
  const { t } = useStrings();
  const tt = useTeachingStrings();
  const extras = useSyncExternalStore(boardExtras.subscribe, boardExtras.get, boardExtras.get);
  const live = useLiveBoard();
  const sharing = useSharing();
  const safety = useSafety();
  const ss = useSafetyStrings();
  // Report board… (collaboration §13.1): on a board someone else shares with this account.
  const boardId = getApp().account?.comments.boardId ?? null;
  const reportable = boardId !== null && sharing?.enabled === true && sharing.isShared(boardId);
  // The Laser (collaboration §7.3): owner or editor on a shared, joined board with teaching on.
  const laser = live?.teaching?.canLead === true;
  const pencilOnly = useSyncExternalStore(
    pencilOnlyStore.subscribe,
    pencilOnlyStore.getSnapshot,
    pencilOnlyStore.getServerSnapshot
  ).enabled;
  // The Shortcuts tile is hidden on coarse-pointer (touch) devices.
  const finePointer = useSyncExternalStore(
    subscribeNothing,
    () => !window.matchMedia("(pointer: coarse)").matches,
    () => true
  );

  /** Show the brush preview at the view centre while a slider is dragged. */
  const previewWhileDragging = {
    onBlur: () => engine.setSliderPreview(false),
    onPointerCancel: () => engine.setSliderPreview(false),
    onPointerDown: () => {
      engine.setSliderPreview(true);
      const release = () => {
        engine.setSliderPreview(false);
        window.removeEventListener("pointerup", release, true);
        window.removeEventListener("pointercancel", release, true);
      };
      window.addEventListener("pointerup", release, true);
      window.addEventListener("pointercancel", release, true);
    },
  };

  return (
    <>
    <Popover
      ariaLabel="More tools"
      panelClassName={styles.morePanel}
      title="More tools"
      trigger={<Ellipsis aria-hidden="true" size={18} strokeWidth={2.6} />}
      triggerClassName={styles.iconButton}
    >
      {(close) => (
        <MorePanels engine={engine}>
          {(showBackground) => (
        <>
          {readOnly ? null : (
            <>
          <SliderRow
            hint={ui.hints ? "⌥ scroll" : undefined}
            label="Size"
            name="Brush size"
            value={String(ui.size)}
          >
            <input
              aria-label="Brush size"
              max={SIZE.max}
              min={SIZE.min}
              onChange={(event) => engine.setSize(Number(event.target.value))}
              step={SIZE.step}
              type="range"
              value={ui.size}
              {...previewWhileDragging}
            />
          </SliderRow>
          <SliderRow label="Opacity" name="Brush opacity" value={`${Math.round(ui.opacity * 100)}%`}>
            <input
              aria-label="Brush opacity"
              max={OPACITY.max * 100}
              min={OPACITY.min * 100}
              onChange={(event) => engine.setOpacity(Number(event.target.value) / 100)}
              step={OPACITY.step * 100}
              type="range"
              value={Math.round(ui.opacity * 100)}
              {...previewWhileDragging}
            />
          </SliderRow>
            </>
          )}
          <SliderRow label="Zoom" name="Board zoom" value={formatZoom(ui.zoom)}>
            <input
              aria-label="Board zoom"
              max={ZOOM_SLIDER.max}
              min={ZOOM_SLIDER.min}
              onChange={(event) => engine.zoomAtCenter(sliderToZoom(Number(event.target.value)))}
              step={ZOOM_SLIDER.step}
              type="range"
              value={zoomToSlider(ui.zoom)}
            />
          </SliderRow>

          <div className={styles.tiles}>
            <Tile
              hint={ui.hints ? "O" : undefined}
              icon={<LocateFixed aria-hidden="true" size={18} />}
              label="Back to start"
              onClick={() => engine.resetCamera()}
            />
            {readOnly ? null : (
              <Tile
                icon={<Grid3x3 aria-hidden="true" size={18} />}
                label="Grid"
                onClick={() => {
                  engine.toggleGrid();
                  rememberBackground(engine.background);
                }}
                pressed={ui.grid}
              />
            )}
            {readOnly ? null : (
              <Tile
                icon={<Wallpaper aria-hidden="true" size={18} />}
                label={t.background}
                onClick={showBackground}
              />
            )}
            <Tile
              icon={<Sigma aria-hidden="true" size={18} />}
              label="LaTeX"
              onClick={() => engine.toggleLatex()}
              pressed={ui.latex}
              title="Show LaTeX as formulas"
            />
            <Tile
              icon={<PencilLine aria-hidden="true" size={18} />}
              label="Pencil only"
              onClick={() => pencilOnlyStore.setByUser(!pencilOnly)}
              pressed={pencilOnly}
              title="Only an Apple Pencil draws — one finger pans the board, two fingers zoom"
            />
            {readOnly ? null : (
              <Tile
                icon={<MessageSquarePlus aria-hidden="true" size={18} />}
                label={tt.comment}
                onClick={() => {
                  boardExtras.setTool(extras.tool === "comment" ? null : "comment");
                  close();
                }}
                pressed={extras.tool === "comment"}
              />
            )}
            {laser ? (
              <Tile
                icon={<Zap aria-hidden="true" size={18} />}
                label={tt.laser}
                onClick={() => {
                  boardExtras.setTool(extras.tool === "laser" ? null : "laser");
                  close();
                }}
                pressed={extras.tool === "laser"}
              />
            ) : null}
            <Tile
              icon={<MessageSquare aria-hidden="true" size={18} />}
              label={tt.showComments}
              onClick={() => boardExtras.setShowComments(!extras.showComments)}
              pressed={extras.showComments}
            />
            <Tile
              icon={<CheckCheck aria-hidden="true" size={18} />}
              label={tt.showResolved}
              onClick={() => boardExtras.setShowResolved(!extras.showResolved)}
              pressed={extras.showResolved}
            />
            {finePointer ? (
              <Tile
                icon={<Keyboard aria-hidden="true" size={18} />}
                label="Shortcuts"
                onClick={() => {
                  close();
                  engine.toggleHints();
                }}
                pressed={ui.hints}
              />
            ) : null}
            {reportable ? (
              <Tile
                icon={<Flag aria-hidden="true" size={18} />}
                label={ss.reportBoard}
                onClick={() => {
                  close();
                  safety.report({ boardId: boardId!, kind: "board" });
                }}
                testId="report-board"
              />
            ) : null}
            {readOnly ? null : (
              <Tile
                danger
                icon={<Trash2 aria-hidden="true" size={18} />}
                label="Clear board"
                onClick={() => {
                  close();
                  onAskClear();
                }}
              />
            )}
          </div>
        </>
          )}
        </MorePanels>
      )}
    </Popover>
    {safety.dialogs}
    </>
  );
}

/**
 * The menu's two faces: the tools, or the Background panel in their place
 * (opened from its tile, "‹" goes back). Opens on the tools every time.
 */
function MorePanels({
  children,
  engine,
}: {
  children: (showBackground: () => void) => ReactNode;
  engine: BoardEngine;
}) {
  const [panel, setPanel] = useState<"tools" | "background">("tools");
  if (panel === "background") return <BackgroundPanel engine={engine} onBack={() => setPanel("tools")} />;
  return <>{children(() => setPanel("background"))}</>;
}

function SliderRow({
  children,
  hint,
  label,
  name,
  value,
}: {
  children: ReactNode;
  hint?: string;
  label: string;
  name: string;
  value: string;
}) {
  return (
    <label className={styles.sliderRow} title={name}>
      <span className={styles.sliderLabel}>{label}</span>
      {children}
      <span className={styles.sliderValue}>{value}</span>
      {hint ? <kbd className={styles.keyCap}>{hint}</kbd> : null}
    </label>
  );
}

function Tile({
  danger = false,
  hint,
  icon,
  label,
  onClick,
  pressed,
  testId,
  title,
}: {
  danger?: boolean;
  hint?: string;
  icon: ReactNode;
  label: string;
  onClick: () => void;
  pressed?: boolean;
  testId?: string;
  title?: string;
}) {
  return (
    <button
      aria-pressed={pressed}
      className={styles.tile}
      data-danger={danger || undefined}
      data-testid={testId}
      onClick={onClick}
      title={title ?? label}
      type="button"
    >
      {icon}
      <span>{label}</span>
      {hint ? <kbd className={styles.keyCap}>{hint}</kbd> : null}
    </button>
  );
}
