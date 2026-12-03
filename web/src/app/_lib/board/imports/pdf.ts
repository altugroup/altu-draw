// SPDX-License-Identifier: AGPL-3.0-or-later

import {
  ImportError,
  messages,
  pdfScale,
  PDF_PAGE_LIMIT,
  type ImportedPage,
} from "./files";

import { storeCanvas } from "./images";

/**
 * PDF pages as pictures, with pdf.js (spec §10.2), loaded only when a PDF
 * arrives, in the browser.
 *
 * pdf.js ships as a pre-built ES module that webpack must not re-bundle
 * (its own webpack runtime collides with the app's, failing with "defineProperty
 * called on non-object"). So both the library and its worker are emitted
 * as static assets with `new URL(…, import.meta.url)` — copied unchanged,
 * served from the app's origin, versions locked by the package — and the
 * library is imported at run time with webpack told to leave that import
 * alone.
 *
 * PDF scripting stays off: nothing here creates a scripting sandbox, and
 * eval-based font code is disabled.
 */

type PdfJs = typeof import("pdfjs-dist");
let loading: Promise<PdfJs> | null = null;

function loadPdfJs(): Promise<PdfJs> {
  loading ??= (async () => {
    const libraryUrl = new URL("pdfjs-dist/build/pdf.min.mjs", import.meta.url).href;
    const workerUrl = new URL("pdfjs-dist/build/pdf.worker.min.mjs", import.meta.url).href;
    const pdfjs = (await import(/* webpackIgnore: true */ libraryUrl)) as PdfJs;
    pdfjs.GlobalWorkerOptions.workerSrc = workerUrl;
    return pdfjs;
  })();
  loading.catch(() => {
    loading = null;
  });
  return loading;
}

export type PdfResult = { pages: ImportedPage[]; warnings: string[] };

export async function importPdf(
  file: File,
  onProgress: (message: string) => void
): Promise<PdfResult> {
  const pdfjs = await loadPdfJs();
  const data = new Uint8Array(await file.arrayBuffer());
  const task = pdfjs.getDocument({
    data,
    enableXfa: false,
    isEvalSupported: false,
  });
  const doc = await task.promise.catch(() => {
    throw new ImportError(`${file.name} could not be read as a PDF.`);
  });
  try {
    const total = doc.numPages;
    if (total === 0) throw new ImportError(messages.noPages(file.name));
    const count = Math.min(total, PDF_PAGE_LIMIT);
    const warnings = total > PDF_PAGE_LIMIT ? [messages.pageLimit(PDF_PAGE_LIMIT, total)] : [];
    const pages: ImportedPage[] = [];
    for (let number = 1; number <= count; number += 1) {
      onProgress(messages.rendering(number, count));
      const page = await doc.getPage(number);
      const base = page.getViewport({ scale: 1 });
      const viewport = page.getViewport({ scale: pdfScale(base.width, base.height) });
      const canvas = document.createElement("canvas");
      canvas.width = Math.max(1, Math.round(viewport.width));
      canvas.height = Math.max(1, Math.round(viewport.height));
      const ctx = canvas.getContext("2d");
      if (!ctx) throw new ImportError(messages.noPages(file.name));
      // On white: transparent PDF backgrounds would show the black board.
      ctx.fillStyle = "#ffffff";
      ctx.fillRect(0, 0, canvas.width, canvas.height);
      await page.render({ canvas, canvasContext: ctx, viewport }).promise;
      pages.push({
        file: await storeCanvas(canvas, "jpeg"),
        height: canvas.height,
        width: canvas.width,
      });
      page.cleanup();
    }
    return { pages, warnings };
  } finally {
    void doc.destroy();
  }
}
