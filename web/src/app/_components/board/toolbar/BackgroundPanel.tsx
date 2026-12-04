// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { ChevronLeft, Plus } from "lucide-react";
import { useEffect, useRef, useState } from "react";
import {
  BACKGROUND_PATTERNS,
  BACKGROUND_PRESETS,
  BACKGROUND_SPACINGS,
  backgroundOf,
  backgroundRgb,
  LINE_OPACITY_STEPS,
  patternSpacing,
  type BackgroundPattern,
  type BoardBackground,
} from "../../../_lib/board/background";
import type { BoardEngine } from "../../../_lib/board/engine/BoardEngine";
import { rememberBackground } from "../../../_lib/board/lastBackground";
import { drawGrid } from "../../../_lib/board/render/grid";
import { useStrings, type Strings } from "../../../_lib/i18n";
import { useLiveBoard } from "../useEngineState";
import styles from "./background.module.css";

/** The paper choices, in panel order: Blank, then the patterns. */
type PaperChoice = "blank" | BackgroundPattern;
const PAPERS: PaperChoice[] = ["blank", ...BACKGROUND_PATTERNS];

const paperLabel = (t: Strings, paper: PaperChoice) =>
  ({
    blank: t.backgroundBlank,
    dot: t.backgroundDot,
    graph: t.backgroundGraph,
    isometric: t.backgroundIsometric,
    lined: t.backgroundLined,
    square: t.backgroundSquare,
  })[paper];

const presetLabel = (t: Strings, index: number) =>
  [t.backgroundBlack, t.backgroundNavy, t.backgroundWhite, t.backgroundCream][index] ?? BACKGROUND_PRESETS[index];

const spacingLabel = (t: Strings, index: number) => [t.backgroundSmall, t.backgroundMedium, t.backgroundLarge][index];
const linesLabel = (t: Strings, index: number) => [t.backgroundFaint, t.backgroundNormal, t.backgroundStrong][index];

/** `#rgb` / `#rrggbb` (with or without `#`) → lower-case `#rrggbb`, else null. */
export function normalizeHex(input: string): string | null {
  const text = input.trim();
  const rgb = backgroundRgb(text.startsWith("#") ? text : `#${text}`);
  return rgb ? `#${rgb.map((c) => c.toString(16).padStart(2, "0")).join("")}` : null;
}

/**
 * The Background panel (spec §14.4): the paper, its colour and the grid
 * controls. Every change goes to the board at once (saved and synced, not
 * an undo step) and becomes this device's choice for new boards.
 */
export function BackgroundPanel({ engine, onBack }: { engine: BoardEngine; onBack: () => void }) {
  const { t } = useStrings();
  const background = backgroundOf(useLiveBoard(engine));
  const apply = (patch: Partial<BoardBackground>) => {
    if (engine.setBackground({ ...engine.background, ...patch })) rememberBackground(engine.background);
  };
  const color = background.color.toLowerCase();
  const presetIndex = BACKGROUND_PRESETS.findIndex((preset) => preset.toLowerCase() === color);
  const [hex, setHex] = useState(color);
  useEffect(() => setHex(color), [color]);
  const commitHex = () => {
    const next = normalizeHex(hex);
    if (next) apply({ color: next });
    else setHex(color);
  };

  return (
    <div className={styles.panel} data-testid="background-panel">
      <div className={styles.header}>
        <button aria-label={t.backgroundBack} className={styles.back} onClick={onBack} title={t.backgroundBack} type="button">
          <ChevronLeft aria-hidden="true" size={18} strokeWidth={2.6} />
        </button>
        <span>{t.background}</span>
      </div>

      <span className={styles.label}>{t.backgroundPaper}</span>
      <div aria-label={t.backgroundPaper} className={styles.types} role="group">
        {PAPERS.map((paper) => {
          const pressed = paper === "blank" ? !background.grid : background.grid && background.pattern === paper;
          const shown: BoardBackground =
            paper === "blank" ? { ...background, grid: false } : { ...background, grid: true, pattern: paper };
          return (
            <button
              aria-label={paperLabel(t, paper)}
              aria-pressed={pressed}
              className={styles.type}
              data-paper={paper}
              key={paper}
              onClick={() => apply(paper === "blank" ? { grid: false } : { grid: true, pattern: paper })}
              title={paperLabel(t, paper)}
              type="button"
            >
              <PaperPreview background={shown} />
              <span>{paperLabel(t, paper)}</span>
            </button>
          );
        })}
      </div>

      <span className={styles.label}>{t.backgroundColour}</span>
      <div aria-label={t.backgroundColour} className={styles.swatches} role="group">
        {BACKGROUND_PRESETS.map((preset, index) => (
          <button
            aria-label={presetLabel(t, index)}
            aria-pressed={index === presetIndex}
            className={styles.swatch}
            key={preset}
            onClick={() => apply({ color: preset })}
            style={{ background: preset }}
            title={presetLabel(t, index)}
            type="button"
          />
        ))}
        <label
          className={styles.custom}
          data-active={presetIndex < 0 || undefined}
          style={presetIndex < 0 ? { background: color } : undefined}
          title={t.backgroundCustom}
        >
          {presetIndex < 0 ? null : <Plus aria-hidden="true" size={14} strokeWidth={2.6} />}
          <input
            aria-label={t.backgroundCustom}
            onChange={(event) => {
              const next = normalizeHex(event.target.value);
              if (next) apply({ color: next });
            }}
            type="color"
            value={normalizeHex(color) ?? "#000000"}
          />
        </label>
        <input
          aria-label={t.backgroundHex}
          className={styles.hex}
          maxLength={7}
          onBlur={commitHex}
          onChange={(event) => setHex(event.target.value)}
          onKeyDown={(event) => {
            if (event.key === "Enter") commitHex();
          }}
          spellCheck={false}
          value={hex}
        />
      </div>

      {background.grid ? (
        <>
          <div className={styles.row}>
            <span className={styles.rowLabel}>{t.backgroundSpacing}</span>
            <div aria-label={t.backgroundSpacing} className={styles.segments} role="group">
              {BACKGROUND_SPACINGS.map((spacing, index) => (
                <button
                  aria-pressed={background.spacing === spacing}
                  className={styles.segment}
                  data-spacing={spacing}
                  key={spacing}
                  onClick={() => apply({ spacing })}
                  type="button"
                >
                  {spacingLabel(t, index)}
                </button>
              ))}
            </div>
          </div>
          <div className={styles.row}>
            <span className={styles.rowLabel}>{t.backgroundLines}</span>
            <div aria-label={t.backgroundLines} className={styles.segments} role="group">
              {LINE_OPACITY_STEPS.map((opacity, index) => (
                <button
                  aria-pressed={background.lineOpacity === opacity}
                  className={styles.segment}
                  data-lines={index}
                  key={opacity}
                  onClick={() => apply({ lineOpacity: opacity })}
                  type="button"
                >
                  {linesLabel(t, index)}
                </button>
              ))}
            </div>
          </div>
          <div className={styles.row}>
            {background.pattern === "lined" ? (
              <button
                aria-pressed={background.margin}
                className={styles.toggle}
                onClick={() => apply({ margin: !background.margin })}
                type="button"
              >
                {t.backgroundMargin}
              </button>
            ) : (
              <button
                aria-pressed={background.major}
                className={styles.toggle}
                onClick={() => apply({ major: !background.major })}
                type="button"
              >
                {t.backgroundMajor}
              </button>
            )}
          </div>
        </>
      ) : null}

      <p className={styles.note}>{t.backgroundNote}</p>
    </div>
  );
}

/** A small picture of a paper, drawn by the board's own pattern code. */
function PaperPreview({ background }: { background: BoardBackground }) {
  const ref = useRef<HTMLCanvasElement | null>(null);
  const key = JSON.stringify(background);
  useEffect(() => {
    const canvas = ref.current;
    if (!canvas) return;
    const rect = canvas.getBoundingClientRect();
    const width = Math.max(1, rect.width);
    const height = Math.max(1, rect.height);
    const dpr = window.devicePixelRatio || 1;
    canvas.width = Math.round(width * dpr);
    canvas.height = Math.round(height * dpr);
    const ctx = canvas.getContext("2d");
    if (!ctx) return;
    const shown = JSON.parse(key) as BoardBackground;
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.fillStyle = shown.color;
    ctx.fillRect(0, 0, width, height);
    // About 14 px between the finest lines, whatever the spacing.
    const zoom = 14 / patternSpacing(shown);
    drawGrid(ctx, { x: 0.5, y: 0.5, zoom }, width, height, shown);
  }, [key]);
  return <canvas aria-hidden="true" className={styles.preview} ref={ref} />;
}
