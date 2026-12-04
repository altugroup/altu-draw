// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { Palette, Plus, Trash2 } from "lucide-react";
import {
  useEffect,
  useMemo,
  useRef,
  useState,
  type MouseEvent as ReactMouseEvent,
  type PointerEvent as ReactPointerEvent,
} from "react";
import { createPortal } from "react-dom";
import type { BoardEngine } from "../../../_lib/board/engine/BoardEngine";
import type { BoardUiState } from "../../../_lib/board/engine/uiState";
import { isPalmTouch } from "../../../_lib/board/input/palmGuard";
import { pointerKind } from "../../../_lib/board/input/pointers";
import {
  addCustomColour,
  colourIndex,
  CUSTOM_COLOURS_MAX,
  dropQuickColour,
  editCustomColour,
  parseHexColour,
  quickColoursFull,
  quickDropTarget,
  removeCustomColour,
  removeQuickColour,
  sameColour,
  type ColourPrefs,
  type QuickDropTarget,
} from "../../../_lib/board/quickColours";
import { STICKER_DRAG_HOLD_MS, StickerDrag } from "../../../_lib/board/stickerDrag";
import { PALETTE } from "../../../_lib/board/tools";
import type { Point } from "../../../_lib/board/types";
import { setColourPrefs, useColourPrefs } from "../../../_lib/colours";
import { useStrings, type Strings } from "../../../_lib/i18n";
import stickerStyles from "../../stickers.module.css";
import { Popover } from "../../ui/Popover";
import styles from "./colours.module.css";
import toolbarStyles from "./toolbar.module.css";

/**
 * The toolbar's colours (spec §9.3, §14.2 items 7–8): the quick colours and
 * the "More colours" palette with "My colours".
 *
 * Every swatch can be dragged. A press becomes a drag the way a sticker
 * leaves its drawer (`StickerDrag`, spec §11): a mouse drags at once, a
 * finger or the Pencil holds still for 300 ms first (a quick swipe scrolls
 * the toolbar instead). A palette colour dropped on the quick colours is
 * added where it is dropped (at the cap of 8 it replaces the swatch it is
 * dropped on); a quick colour dragged along the group moves, and dropped on
 * the trash target under the toolbar or back on the palette it is removed
 * (the last one stays). The rules are `quickColours.ts`.
 */

/** Where a drag started. */
type Source = { colour: string; from: "palette" } | { colour: string; from: "quick" };

/** What a release would do. */
type Over = { kind: "quick"; target: QuickDropTarget } | { kind: "remove" } | null;

type Carried = { at: Point; dragging: boolean; source: Source };

/** The quick colours as the drag began: the drop targets are measured once. */
type Geometry = { centres: number[]; group: DOMRect; trash: Point };

/** Around the quick-colour group, in px, that still counts as on it (the toolbar's height). */
const GROUP_SLOP = 14;
const TRASH_SIZE = 40;

const QUICK_GROUP = "[data-quick-colours]";
const PALETTE_PANEL = "[data-colour-palette]";

type DragApi = {
  carry: (carried: Carried | null) => void;
  /** Whether a release at `at` would drop the colour somewhere. */
  drops: (source: Source, at: Point) => boolean;
  drop: (source: Source, at: Point) => void;
};

function measure(): Geometry | null {
  const group = document.querySelector<HTMLElement>(QUICK_GROUP);
  if (!group) return null;
  const rect = group.getBoundingClientRect();
  const centres = [...group.querySelectorAll<HTMLElement>("[data-quick-colour]")].map((swatch) => {
    const box = swatch.getBoundingClientRect();
    return box.left + box.width / 2;
  });
  const toolbar = group.closest("[role=toolbar]")?.getBoundingClientRect() ?? rect;
  return { centres, group: rect, trash: { x: rect.left + rect.width / 2, y: toolbar.bottom + 12 + TRASH_SIZE / 2 } };
}

function overAt(source: Source, at: Point, geometry: Geometry | null, quick: string[]): Over {
  if (!geometry) return null;
  const { group, trash } = geometry;
  if (
    at.x >= group.left - GROUP_SLOP &&
    at.x <= group.right + GROUP_SLOP &&
    at.y >= group.top - GROUP_SLOP &&
    at.y <= group.bottom + GROUP_SLOP
  ) {
    const full = source.from === "palette" && quickColoursFull(quick, source.colour);
    return { kind: "quick", target: quickDropTarget(geometry.centres, at.x, full) };
  }
  if (source.from !== "quick") return null;
  if (Math.hypot(at.x - trash.x, at.y - trash.y) <= TRASH_SIZE / 2 + 8) return { kind: "remove" };
  const palette = document.querySelector(PALETTE_PANEL)?.closest("[role=dialog]")?.getBoundingClientRect();
  if (palette && at.x >= palette.left && at.x <= palette.right && at.y >= palette.top && at.y <= palette.bottom) {
    return { kind: "remove" };
  }
  return null;
}

/** The quick colours after the drop `over` describes; the same list when nothing would change. */
function afterDrop(quick: string[], source: Source, over: Over): string[] {
  if (!over) return quick;
  if (over.kind === "remove") return removeQuickColour(quick, colourIndex(quick, source.colour));
  return dropQuickColour(quick, source.colour, over.target);
}

/**
 * A swatch that is tapped to choose its colour and pressed to drag it. A
 * held press that is let go without moving is a tap too, or `onHold` (a
 * custom colour: edit it).
 */
function DragSwatch({
  api,
  className,
  colour,
  extra,
  label,
  onHold,
  onTap,
  pressed,
  source,
  testId,
}: {
  api: DragApi;
  className: string;
  colour: string;
  extra?: Record<string, string | undefined>;
  label: string;
  onHold?: () => void;
  onTap: () => void;
  pressed: boolean;
  source: Source;
  testId?: string;
}) {
  const buttonRef = useRef<HTMLButtonElement | null>(null);
  const press = useRef<{ drag: StickerDrag; pointerId: number; timer: number } | null>(null);
  /** The click after a drag, a scroll or a hold is not a tap. */
  const swallowClick = useRef(false);
  const apiRef = useRef(api);
  apiRef.current = api;
  const sourceRef = useRef(source);
  sourceRef.current = source;

  const endRef = useRef(() => {
    const current = press.current;
    if (!current) return;
    window.clearTimeout(current.timer);
    press.current = null;
    apiRef.current.carry(null);
  });
  const end = () => endRef.current();

  const carry = (drag: StickerDrag, at: Point) => {
    apiRef.current.carry(drag.showsPreview ? { at, dragging: drag.phase === "dragging", source: sourceRef.current } : null);
  };

  useEffect(() => {
    const button = buttonRef.current;
    if (!button) return;
    // A finger that drags (after holding) must not scroll the toolbar or the page.
    const onTouchMove = (event: TouchEvent) => {
      const current = press.current?.drag;
      if (current && (!current.waitsForHold || current.showsPreview) && event.cancelable) event.preventDefault();
    };
    const stop = endRef.current;
    const onKey = (event: KeyboardEvent) => {
      if (event.key !== "Escape" || !press.current) return;
      if (press.current.drag.cancel() === "cancel") swallowClick.current = true;
      stop();
    };
    button.addEventListener("touchmove", onTouchMove, { passive: false });
    window.addEventListener("keydown", onKey, true);
    return () => {
      button.removeEventListener("touchmove", onTouchMove);
      window.removeEventListener("keydown", onKey, true);
      stop();
    };
  }, []);

  const onPointerDown = (event: ReactPointerEvent<HTMLButtonElement>) => {
    // Colour swatches don't take focus: a text box being edited keeps its caret.
    event.preventDefault();
    swallowClick.current = false;
    if (press.current || (event.pointerType === "mouse" && event.button !== 0)) return;
    // A resting hand drags nothing (spec §4.5).
    if (event.pointerType === "touch" && isPalmTouch()) return;
    const at = { x: event.clientX, y: event.clientY };
    // Always "scrollable": a finger or the Pencil holds first (a tap chooses the colour).
    const drag = new StickerDrag(pointerKind(event), true, at, performance.now());
    let timer = 0;
    if (drag.waitsForHold) {
      timer = window.setTimeout(() => {
        if (press.current?.drag !== drag) return;
        drag.wait(performance.now() + 1);
        carry(drag, at);
      }, STICKER_DRAG_HOLD_MS);
    }
    press.current = { drag, pointerId: event.pointerId, timer };
    event.currentTarget.setPointerCapture?.(event.pointerId);
  };

  const onPointerMove = (event: ReactPointerEvent<HTMLButtonElement>) => {
    const current = press.current;
    if (!current || current.pointerId !== event.pointerId) return;
    const at = { x: event.clientX, y: event.clientY };
    if (current.drag.move(at, performance.now()) === "scrolling") {
      swallowClick.current = true;
      end();
      return;
    }
    carry(current.drag, at);
  };

  const onPointerUp = (event: ReactPointerEvent<HTMLButtonElement>) => {
    const current = press.current;
    if (!current || current.pointerId !== event.pointerId) return;
    const at = { x: event.clientX, y: event.clientY };
    const held = current.drag.phase === "held";
    const drops = apiRef.current.drops(sourceRef.current, at);
    end();
    const outcome = current.drag.release(at, performance.now(), drops);
    // A quick tap: the click that follows chooses the colour.
    if (outcome === "tap" && !held) return;
    swallowClick.current = true;
    if (outcome === "tap") (onHold ?? onTap)();
    if (outcome === "place") apiRef.current.drop(sourceRef.current, at);
  };

  const onPointerCancel = (event: ReactPointerEvent<HTMLButtonElement>) => {
    const current = press.current;
    if (!current || current.pointerId !== event.pointerId) return;
    current.drag.cancel();
    swallowClick.current = true;
    end();
  };

  return (
    <button
      aria-label={label}
      aria-pressed={pressed}
      className={`${className} ${styles.draggable}`}
      data-testid={testId}
      {...extra}
      onClick={() => {
        if (swallowClick.current) {
          swallowClick.current = false;
          return;
        }
        onTap();
      }}
      onContextMenu={(event: ReactMouseEvent) => {
        // A long press on a touch screen, or a right click: the hold action.
        event.preventDefault();
        if (onHold && !press.current) onHold();
      }}
      onPointerCancel={onPointerCancel}
      onPointerDown={onPointerDown}
      onPointerMove={onPointerMove}
      onPointerUp={onPointerUp}
      ref={buttonRef}
      style={{ background: colour }}
      title={colour}
      type="button"
    />
  );
}

/** The colour under the pointer while it is carried. */
function DragPreview({ carried }: { carried: Carried }) {
  const size = 32;
  return createPortal(
    <div
      aria-hidden="true"
      className={`${stickerStyles.stickerPreview} ${styles.preview}`}
      data-dragging={carried.dragging ? "" : undefined}
      data-testid="colour-drag-preview"
      style={{ transform: `translate(${carried.at.x - size / 2}px, ${carried.at.y - size / 2}px)` }}
    >
      <span className={styles.previewSwatch} style={{ background: carried.source.colour }} />
    </div>,
    document.body
  );
}

/** The trash target under the toolbar while a quick colour is dragged. */
function TrashTarget({ at, disabled, over, t }: { at: Point; disabled: boolean; over: boolean; t: Strings }) {
  return createPortal(
    <div
      aria-label={disabled ? t.lastQuickColour : t.removeQuickColour}
      className={styles.trash}
      data-disabled={disabled ? "" : undefined}
      data-over={over && !disabled ? "" : undefined}
      data-testid="quick-colour-trash"
      role="img"
      style={{ left: at.x - TRASH_SIZE / 2, top: at.y - TRASH_SIZE / 2 }}
      title={disabled ? t.lastQuickColour : t.removeQuickColour}
    >
      <Trash2 aria-hidden="true" size={18} strokeWidth={2.6} />
    </div>,
    document.body
  );
}

export function ColourControls({ engine, ui }: { engine: BoardEngine; ui: BoardUiState }) {
  const { t } = useStrings();
  const prefs = useColourPrefs();
  const [carried, setCarried] = useState<Carried | null>(null);
  const geometry = useRef<Geometry | null>(null);
  const prefsRef = useRef(prefs);
  prefsRef.current = prefs;

  const api = useMemo<DragApi>(
    () => ({
      carry: (next) => {
        if (next && !geometry.current) geometry.current = measure();
        if (!next) geometry.current = null;
        setCarried(next);
      },
      drops: (source, at) => {
        const geo = geometry.current ?? measure();
        const quick = prefsRef.current.quick;
        return afterDrop(quick, source, overAt(source, at, geo, quick)) !== quick;
      },
      drop: (source, at) => {
        const geo = geometry.current ?? measure();
        const current = prefsRef.current;
        const quick = afterDrop(current.quick, source, overAt(source, at, geo, current.quick));
        if (quick !== current.quick) setColourPrefs({ ...current, quick });
      },
    }),
    []
  );

  const over = carried?.dragging ? overAt(carried.source, carried.at, geometry.current, prefs.quick) : null;
  const changes = carried !== null && afterDrop(prefs.quick, carried.source, over) !== prefs.quick;
  const gapAt = changes && over?.kind === "quick" && over.target.kind === "insert" ? over.target.index : -1;
  const replaceAt = changes && over?.kind === "quick" && over.target.kind === "replace" ? over.target.index : -1;
  const lifted = carried?.dragging && carried.source.from === "quick" ? carried.source.colour : null;
  const choose = (colour: string) => engine.setColor(colour);
  const gap = carried ? (
    <span aria-hidden="true" className={styles.gap} data-testid="quick-colour-gap" key="gap" style={{ background: carried.source.colour }} />
  ) : null;

  return (
    <>
      <div aria-label="Quick colours" className={toolbarStyles.swatches} data-quick-colours="" role="group">
        {prefs.quick.flatMap((colour, index) => [
          index === gapAt ? gap : null,
          <DragSwatch
            api={api}
            className={`${toolbarStyles.swatch} ${index === replaceAt ? styles.swatchReplace : ""}`}
            colour={colour}
            extra={{
              "data-lifted": lifted !== null && sameColour(lifted, colour) ? "" : undefined,
              "data-quick-colour": "",
              "data-replace": index === replaceAt ? "" : undefined,
            }}
            key={colour.toLowerCase()}
            label={`Use ${colour}`}
            onTap={() => choose(colour)}
            pressed={ui.color.toLowerCase() === colour.toLowerCase()}
            source={{ colour, from: "quick" }}
          />,
        ])}
        {gapAt === prefs.quick.length ? gap : null}
      </div>

      <Popover
        ariaLabel="More colours"
        keepOpenWithin={QUICK_GROUP}
        panelClassName={toolbarStyles.palettePanel}
        title="More colours"
        trigger={<Palette aria-hidden="true" size={18} strokeWidth={2.6} />}
        triggerClassName={toolbarStyles.iconButton}
      >
        <PalettePanel api={api} choose={choose} current={ui.color} prefs={prefs} t={t} />
      </Popover>

      {carried ? <DragPreview carried={carried} /> : null}
      {carried?.dragging && carried.source.from === "quick" && geometry.current ? (
        <TrashTarget
          at={geometry.current.trash}
          disabled={prefs.quick.length <= 1}
          over={over?.kind === "remove"}
          t={t}
        />
      ) : null}
    </>
  );
}

type Editor = { colour: string; index: number | null };

/** The palette: the fifteen built-in colours, then My colours with its "+". */
function PalettePanel({
  api,
  choose,
  current,
  prefs,
  t,
}: {
  api: DragApi;
  choose: (colour: string) => void;
  current: string;
  prefs: ColourPrefs;
  t: Strings;
}) {
  const [editor, setEditor] = useState<Editor | null>(null);
  const save = (next: ColourPrefs) => setColourPrefs(next);

  return (
    <div data-colour-palette="">
      <div aria-label="Colours" className={toolbarStyles.palette} role="group">
        {PALETTE.map((colour) => (
          <DragSwatch
            api={api}
            className={toolbarStyles.paletteSwatch}
            colour={colour}
            key={colour}
            label={`Use ${colour}`}
            onTap={() => choose(colour)}
            pressed={current.toLowerCase() === colour.toLowerCase()}
            source={{ colour, from: "palette" }}
          />
        ))}
      </div>
      <p className={styles.title} id="my-colours-title">
        {t.myColours}
      </p>
      <div aria-labelledby="my-colours-title" className={toolbarStyles.palette} data-testid="my-colours" role="group">
        {prefs.custom.map((colour, index) => (
          <DragSwatch
            api={api}
            className={toolbarStyles.paletteSwatch}
            colour={colour}
            extra={{ "data-custom-colour": "" }}
            key={colour.toLowerCase()}
            label={`Use ${colour}`}
            onHold={() => setEditor({ colour, index })}
            onTap={() => choose(colour)}
            pressed={current.toLowerCase() === colour.toLowerCase()}
            source={{ colour, from: "palette" }}
          />
        ))}
        <button
          aria-label={t.addColour}
          className={styles.add}
          data-testid="add-colour"
          disabled={prefs.custom.length >= CUSTOM_COLOURS_MAX}
          onClick={() => setEditor({ colour: parseHexColour(current) ?? "#ffffff", index: null })}
          onPointerDown={(event) => event.preventDefault()}
          title={t.addColour}
          type="button"
        >
          <Plus aria-hidden="true" size={14} strokeWidth={2.8} />
        </button>
      </div>
      {editor ? (
        <ColourEditor
          editor={editor}
          key={`${editor.index}:${editor.colour}`}
          onCancel={() => setEditor(null)}
          onDelete={() => {
            if (editor.index !== null) save({ ...prefs, custom: removeCustomColour(prefs.custom, editor.index) });
            setEditor(null);
          }}
          onDone={(colour) => {
            if (editor.index === null) save({ ...prefs, custom: addCustomColour(prefs.custom, colour) });
            else save({ ...prefs, custom: editCustomColour(prefs.custom, editor.index, colour) });
            choose(colour);
            setEditor(null);
          }}
          t={t}
        />
      ) : (
        <p className={styles.hint}>{t.paletteHint}</p>
      )}
    </div>
  );
}

// ── The picker: hex, hue, saturation and lightness ─────────────────────

type Hsl = { h: number; l: number; s: number };

function hexToHsl(hex: string): Hsl {
  const value = parseInt(hex.slice(1), 16);
  const r = ((value >> 16) & 255) / 255;
  const g = ((value >> 8) & 255) / 255;
  const b = (value & 255) / 255;
  const max = Math.max(r, g, b);
  const min = Math.min(r, g, b);
  const l = (max + min) / 2;
  const d = max - min;
  if (d === 0) return { h: 0, l: Math.round(l * 100), s: 0 };
  const s = d / (1 - Math.abs(2 * l - 1));
  const h = max === r ? ((g - b) / d) % 6 : max === g ? (b - r) / d + 2 : (r - g) / d + 4;
  return { h: Math.round((h * 60 + 360) % 360), l: Math.round(l * 100), s: Math.round(s * 100) };
}

function hslToHex({ h, l, s }: Hsl): string {
  const sat = s / 100;
  const light = l / 100;
  const k = (n: number) => (n + h / 30) % 12;
  const a = sat * Math.min(light, 1 - light);
  const f = (n: number) => light - a * Math.max(-1, Math.min(k(n) - 3, Math.min(9 - k(n), 1)));
  return `#${[f(0), f(8), f(4)].map((x) => Math.round(x * 255).toString(16).padStart(2, "0")).join("")}`;
}

function ColourEditor({
  editor,
  onCancel,
  onDelete,
  onDone,
  t,
}: {
  editor: Editor;
  onCancel: () => void;
  onDelete: () => void;
  onDone: (colour: string) => void;
  t: Strings;
}) {
  const [text, setText] = useState(editor.colour);
  const [hsl, setHsl] = useState(() => hexToHsl(parseHexColour(editor.colour) ?? "#ffffff"));
  const colour = parseHexColour(text);
  const setFromHsl = (next: Hsl) => {
    setHsl(next);
    setText(hslToHex(next));
  };
  const slider = (key: keyof Hsl, label: string, max: number) => (
    <label className={styles.slider}>
      <span>{label}</span>
      <input
        aria-label={label}
        max={max}
        min={0}
        onChange={(event) => setFromHsl({ ...hsl, [key]: Number(event.target.value) })}
        type="range"
        value={hsl[key]}
      />
    </label>
  );

  return (
    <div aria-label={editor.index === null ? t.addColour : t.editColour} className={styles.editor} data-testid="colour-editor" role="group">
      <div className={styles.editorTop}>
        <span aria-hidden="true" className={styles.editorSwatch} style={{ background: colour ?? "transparent" }} />
        <input
          aria-invalid={colour === null}
          aria-label={t.colourHex}
          className={styles.hex}
          data-testid="colour-hex"
          onChange={(event) => {
            setText(event.target.value);
            const parsed = parseHexColour(event.target.value);
            if (parsed) setHsl(hexToHsl(parsed));
          }}
          onKeyDown={(event) => {
            if (event.key === "Enter" && colour) onDone(colour);
          }}
          spellCheck={false}
          value={text}
        />
      </div>
      {slider("h", t.colourHue, 360)}
      {slider("s", t.colourSaturation, 100)}
      {slider("l", t.colourLightness, 100)}
      <div className={styles.editorActions}>
        <button
          className={styles.editorPrimary}
          data-testid="colour-save"
          disabled={colour === null}
          onClick={() => colour && onDone(colour)}
          type="button"
        >
          {editor.index === null ? t.colourAdd : t.colourSave}
        </button>
        {editor.index !== null ? (
          <button className={styles.editorDanger} data-testid="colour-delete" onClick={onDelete} type="button">
            {t.colourDelete}
          </button>
        ) : null}
        <button className={styles.editorButton} data-testid="colour-cancel" onClick={onCancel} type="button">
          {t.colourCancel}
        </button>
      </div>
    </div>
  );
}
