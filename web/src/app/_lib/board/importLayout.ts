// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Camera } from "./camera";
import { strokeInkBounds } from "./geometry";
import type { Board } from "./types";

/**
 * Where imported pages go (spec §10.3). Pure: sizes in, board rectangles out.
 */

export type PageSize = { height: number; width: number };
export type Placed = { height: number; width: number; x: number; y: number };
/**
 * How a file's pages are arranged (spec §10.3): "horizontal" is the grid up
 * to 4 wide, "vertical" one column, top to bottom.
 */
export type PageLayout = "horizontal" | "vertical";

export const GRID_COLUMNS = 4;
/** The person's choice, per device and browser (spec §20). */
export const IMPORT_LAYOUT_STORAGE_KEY = "canvas.importLayout";
export const GAP_RATIO = 0.06;
/** A dropped file after the first moves this far down and right (screen px). */
export const DROP_STEP_PX = 48;
const ASSUMED_VIEW_WIDTH = 900;

/** Page width for a fresh column: clamp(0.8 × view width, 360, 1000) px at this zoom. */
export function defaultPageWidth(viewWidth: number | null, zoom: number): number {
  const view = viewWidth && viewWidth > 0 ? viewWidth : ASSUMED_VIEW_WIDTH;
  return Math.min(1000, Math.max(360, 0.8 * view)) / zoom;
}

/** The stored choice; anything else (nothing stored yet) is null. */
export const parsePageLayout = (raw: string | null): PageLayout | null =>
  raw === "horizontal" || raw === "vertical" ? raw : null;

/** Columns of the grid: 4 for horizontal, 1 for vertical. */
export const layoutColumns = (layout: PageLayout): number => (layout === "vertical" ? 1 : GRID_COLUMNS);

/**
 * Lay pages out in a grid up to 4 wide (horizontal) or 1 wide (vertical),
 * left to right then wrapping down, every page `pageWidth` wide with its own
 * aspect ratio. Rows are as tall as their tallest page, pages top-aligned,
 * with a 6% gap. Relative to (0, 0).
 */
export function gridLayout(
  pages: PageSize[],
  pageWidth: number,
  layout: PageLayout = "horizontal"
): { height: number; pages: Placed[]; width: number } {
  const columns = layoutColumns(layout);
  const gap = GAP_RATIO * pageWidth;
  const placed: Placed[] = [];
  let y = 0;
  let width = 0;
  for (let row = 0; row * columns < pages.length; row += 1) {
    const slice = pages.slice(row * columns, (row + 1) * columns);
    let rowHeight = 0;
    slice.forEach((page, column) => {
      const height = page.width > 0 ? (pageWidth * page.height) / page.width : pageWidth;
      const x = column * (pageWidth + gap);
      placed.push({ height, width: pageWidth, x, y });
      rowHeight = Math.max(rowHeight, height);
      width = Math.max(width, x + pageWidth);
    });
    y += rowHeight + gap;
  }
  return { height: Math.max(0, y - gap), pages: placed, width };
}

export const offsetPlaced = (pages: Placed[], dx: number, dy: number): Placed[] =>
  pages.map((page) => ({ ...page, x: page.x + dx, y: page.y + dy }));

/** A dropped file's pages: the grid centred on the drop point (board units). */
export function placeDropped(
  pages: PageSize[],
  pageWidth: number,
  center: { x: number; y: number },
  layout: PageLayout = "horizontal"
): Placed[] {
  const grid = gridLayout(pages, pageWidth, layout);
  return offsetPlaced(grid.pages, center.x - grid.width / 2, center.y - grid.height / 2);
}

/**
 * Where pasted content continues the column (spec §10.3): below the lowest
 * edge of any content, aligned with the image whose bottom is lowest.
 * Returns the first file's top-left and the page width to use.
 */
export function pasteColumn(board: Board, fallbackWidth: number): { pageWidth: number; x: number; y: number } {
  let lowest = -Infinity;
  for (const box of [...board.images, ...board.texts]) lowest = Math.max(lowest, box.y + box.height);
  for (const stroke of board.strokes) {
    // The geometry plus half the line width.
    lowest = Math.max(lowest, strokeInkBounds(stroke).maxY);
  }
  if (lowest === -Infinity) return { pageWidth: fallbackWidth, x: 0, y: 0 };

  let column: { width: number; x: number } | null = null;
  let columnBottom = -Infinity;
  for (const image of board.images) {
    const bottom = image.y + image.height;
    if (bottom > columnBottom) {
      columnBottom = bottom;
      column = { width: image.width, x: image.x };
    }
  }
  const pageWidth = column?.width ?? fallbackWidth;
  return { pageWidth, x: column?.x ?? 0, y: lowest + GAP_RATIO * pageWidth };
}

/**
 * Room kept above a pasted page's top edge, in screen px: the floating
 * toolbar (12–24 px from the top, 46 px tall), then the page's move grip
 * 28 px above its corner, with a little air.
 */
export const IMPORT_TOP_MARGIN_PX = 104;

/**
 * The camera after a paste (spec §10.3), keeping the zoom: centred on the
 * first new page, except that its top edge stays at least
 * IMPORT_TOP_MARGIN_PX below the top of the view. A page taller than the
 * view is shown from its top, where its grip is (issue #9).
 */
export function importCamera(page: Placed, view: { height: number; width: number }, zoom: number): Camera {
  const top = Math.max(IMPORT_TOP_MARGIN_PX, (view.height - page.height * zoom) / 2);
  return { x: view.width / 2 - (page.x + page.width / 2) * zoom, y: top - page.y * zoom, zoom };
}
