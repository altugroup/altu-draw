// SPDX-License-Identifier: AGPL-3.0-or-later

import { fitRect, INITIAL_CAMERA, type Camera } from "../../_lib/board/camera";
import { contentBounds } from "../../_lib/board/content";
import { geometryBounds } from "../../_lib/board/geometry";
import type { Board } from "../../_lib/board/types";

/**
 * The cameras of the golden renders (fixtures/golden/README.md § Views).
 * Pure: the same board, view and size always give the same camera.
 */

export const GOLDEN_VIEWS = ["fit", "home", "zoom"] as const;
export type GoldenView = (typeof GOLDEN_VIEWS)[number];

export const GOLDEN_FIT_MARGIN = 0.08;
export const GOLDEN_FIT_MAX_ZOOM = 4;
export const GOLDEN_ZOOM = 2.5;

export type GoldenShot = { camera: Camera; grid: boolean };

/** The centre of the first item on the board (strokes, then texts, then images). */
function firstItemCentre(board: Board): { x: number; y: number } | null {
  const stroke = board.strokes[0];
  if (stroke) {
    const b = geometryBounds(stroke.geometry);
    return { x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2 };
  }
  const box = board.texts[0] ?? board.images[0];
  return box ? { x: box.x + box.width / 2, y: box.y + box.height / 2 } : null;
}

export function goldenShot(board: Board, view: GoldenView, width: number, height: number): GoldenShot {
  switch (view) {
    case "home":
      return { camera: INITIAL_CAMERA, grid: true };
    case "fit": {
      const bounds = contentBounds(board);
      return {
        camera: bounds ? fitRect(bounds, width, height, GOLDEN_FIT_MARGIN, GOLDEN_FIT_MAX_ZOOM) : INITIAL_CAMERA,
        grid: true,
      };
    }
    case "zoom": {
      const centre = firstItemCentre(board) ?? { x: 0, y: 0 };
      return {
        camera: { x: width / 2 - centre.x * GOLDEN_ZOOM, y: height / 2 - centre.y * GOLDEN_ZOOM, zoom: GOLDEN_ZOOM },
        grid: false,
      };
    }
  }
}
