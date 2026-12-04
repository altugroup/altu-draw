// SPDX-License-Identifier: AGPL-3.0-or-later

import { createItemId } from "../../createId";
import { toBoard } from "../camera";
import {
  defaultPageWidth,
  DROP_STEP_PX,
  GAP_RATIO,
  gridLayout,
  importCamera,
  offsetPlaced,
  pasteColumn,
  placeDropped,
  type PageLayout,
  type Placed,
} from "../importLayout";
import { importLayoutStore } from "../importLayoutSetting";
import { fileKind, ImportError, messages, type ImportedPage } from "../imports/files";
import { importImage } from "../imports/images";
import { importPdf } from "../imports/pdf";
import { backOrder } from "../layers";
import type { BoardImage, Point } from "../types";
import type { BoardEngine } from "./BoardEngine";

/**
 * Adding pictures and PDFs to the board (spec §10, §19): read each file,
 * place its pages, record each file as one undo step, and report progress,
 * errors and warnings on the notice cards.
 */

export type ImportTarget =
  /** Dropped at this point (screen px, relative to the board). */
  | { at: Point; type: "drop" }
  /** Pasted: continue the column below the existing content. */
  | { type: "paste" };

/** Only one import runs at a time; later ones wait their turn. */
let queue: Promise<void> = Promise.resolve();

export function importFiles(engine: BoardEngine, files: File[], target: ImportTarget): Promise<void> {
  const run = queue.then(() => runImport(engine, files, target));
  queue = run.catch(() => {});
  return run;
}

async function runImport(engine: BoardEngine, files: File[], target: ImportTarget) {
  if (files.length === 0) return;
  // A new import clears errors and warnings.
  engine.ui.set({ importError: null, importWarnings: [] });
  const warnings: string[] = [];
  let dropIndex = 0;
  let pasteCursor: { pageWidth: number; x: number; y: number } | null = null;
  let firstPage: BoardImage | null = null;

  for (const file of files) {
    engine.ui.set({ importProgress: messages.reading(file.name) });
    try {
      const pages = await readFile(file, (message) => engine.ui.set({ importProgress: message }));
      if (pages.pages.length === 0) throw new ImportError(messages.noPages(file.name));
      warnings.push(...pages.warnings);
      const layout = await layoutFor(engine, pages.pages.length);

      const zoom = engine.camera.zoom;
      const fallbackWidth = defaultPageWidth(engine.viewport?.width ?? null, zoom);
      let placed: Placed[];
      if (target.type === "drop") {
        const step = (DROP_STEP_PX * dropIndex) / zoom;
        const center = toBoard(engine.camera, target.at);
        placed = placeDropped(pages.pages, fallbackWidth, { x: center.x + step, y: center.y + step }, layout);
        dropIndex += 1;
      } else {
        const cursor: { pageWidth: number; x: number; y: number } =
          pasteCursor ?? pasteColumn(engine.board, fallbackWidth);
        const grid = gridLayout(pages.pages, cursor.pageWidth, layout);
        placed = offsetPlaced(grid.pages, cursor.x, cursor.y);
        pasteCursor = {
          ...cursor,
          y: cursor.y + grid.height + GAP_RATIO * cursor.pageWidth,
        };
      }

      const images = addPages(engine, pages.pages, placed, (index, count) =>
        engine.ui.set({
          importProgress: count === 1 ? messages.adding(file.name) : messages.addingPage(index, count),
        })
      );
      firstPage ??= images[0];
      engine.setEditingText(null);
      engine.ui.set({ activeImageId: images[0].id });
    } catch (error) {
      const message =
        error instanceof ImportError ? error.message : messages.notDecodable(file.name);
      if (!(error instanceof ImportError)) console.error("[import]", error);
      engine.ui.set({ importError: message });
    }
  }

  engine.ui.set({ importProgress: null, importWarnings: warnings });
  if (target.type === "paste" && firstPage) {
    // Centred on the first page, its top edge (and grip) kept in view.
    const view = engine.viewport;
    if (view) engine.setCamera(importCamera(firstPage, view, engine.camera.zoom));
    else engine.centerOn({ x: firstPage.x + firstPage.width / 2, y: firstPage.y + firstPage.height / 2 });
  }
}

/**
 * The page layout for a file (spec §10.3): only a file of several pages
 * needs one, so only such a file asks before the first choice is stored.
 */
async function layoutFor(engine: BoardEngine, pageCount: number): Promise<PageLayout> {
  if (pageCount < 2) return importLayoutStore.getSnapshot().layout ?? "horizontal";
  const answer = importLayoutStore.layoutForImport();
  if (!importLayoutStore.getSnapshot().asking) return answer;
  // The question takes the progress card's place while it is open.
  const progress = engine.ui.get().importProgress;
  engine.ui.set({ importProgress: null });
  const layout = await answer;
  engine.ui.set({ importProgress: progress });
  return layout;
}

async function readFile(
  file: File,
  onProgress: (message: string) => void
): Promise<{ pages: ImportedPage[]; warnings: string[] }> {
  const kind = fileKind(file);
  if (kind === "pdf") return importPdf(file, onProgress);
  if (kind === "image") return { pages: [await importImage(file)], warnings: [] };
  throw new ImportError(messages.unsupported(file.name));
}

/**
 * One image box per page, behind the ink: each new page goes to the back
 * of that group, so later pages sit behind earlier ones. One undo step.
 */
function addPages(
  engine: BoardEngine,
  pages: ImportedPage[],
  placed: Placed[],
  onProgress: (index: number, count: number) => void
): BoardImage[] {
  const existing = [...engine.board.images];
  const added: BoardImage[] = [];
  pages.forEach((page, index) => {
    onProgress(index + 1, pages.length);
    const box = placed[index];
    const image: BoardImage = {
      height: box.height,
      file: page.file,
      id: createItemId(),
      layer: "behind",
      order: backOrder(existing, "behind"),
      width: box.width,
      x: box.x,
      y: box.y,
    };
    existing.push(image);
    added.push(image);
  });
  engine.commit({ ...engine.board, images: [...engine.board.images, ...added] });
  return added;
}
