// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { Ellipsis, Grid3x3, Keyboard, LocateFixed, PencilLine, Sigma, Trash2 } from "lucide-react";
import { useSyncExternalStore, type ReactNode } from "react";
import {
  formatZoom,
  sliderToZoom,
  ZOOM_SLIDER,
  zoomToSlider,
} from "../../../_lib/board/camera";
import type { BoardEngine } from "../../../_lib/board/engine/BoardEngine";
import type { BoardUiState } from "../../../_lib/board/engine/uiState";
import { pencilOnlyStore } from "../../../_lib/board/pencilOnly";
import { OPACITY, SIZE } from "../../../_lib/board/tools";
import { Popover } from "../../ui/Popover";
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
    <Popover
      ariaLabel="More tools"
      panelClassName={styles.morePanel}
      title="More tools"
      trigger={<Ellipsis aria-hidden="true" size={18} strokeWidth={2.6} />}
      triggerClassName={styles.iconButton}
    >
      {(close) => (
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
            <Tile
              icon={<Grid3x3 aria-hidden="true" size={18} />}
              label="Grid"
              onClick={() => engine.toggleGrid()}
              pressed={ui.grid}
            />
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
    </Popover>
  );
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
  title,
}: {
  danger?: boolean;
  hint?: string;
  icon: ReactNode;
  label: string;
  onClick: () => void;
  pressed?: boolean;
  title?: string;
}) {
  return (
    <button
      aria-pressed={pressed}
      className={styles.tile}
      data-danger={danger || undefined}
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
