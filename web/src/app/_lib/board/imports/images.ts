// SPDX-License-Identifier: AGPL-3.0-or-later

import { fileStore } from "../files";
import type { FileRef } from "../types";
import {
  fitWithin,
  ImportError,
  JPEG_QUALITY,
  keepsOriginal,
  messages,
  REENCODE_MAX_EDGE,
  storedFormat,
  type ImportedPage,
} from "./files";

/**
 * Picture files in the browser (spec §10.2). Every stored picture is a JPEG,
 * or a PNG when it has transparency, at most 1600 px on its longest edge:
 * a small JPEG (or transparent PNG) is kept as it is; everything else (WebP,
 * SVG, HEIC, large files, opaque PNGs) is decoded through an image element
 * and re-encoded. The bytes go to the file store; the board gets a reference.
 */

function decode(url: string): Promise<HTMLImageElement> {
  return new Promise((resolve, reject) => {
    const image = new Image();
    image.decoding = "async";
    image.onload = () => (image.naturalWidth > 0 ? resolve(image) : reject(new Error("empty image")));
    image.onerror = () => reject(new Error("decode failed"));
    image.src = url;
  });
}

/** Whether any pixel of the canvas is not fully opaque. */
export function hasTransparency(ctx: CanvasRenderingContext2D, width: number, height: number): boolean {
  const data = ctx.getImageData(0, 0, width, height).data;
  for (let index = 3; index < data.length; index += 4) {
    if (data[index] < 255) return true;
  }
  return false;
}

/** Encode a canvas as the stored format and hand it to the file store. */
export async function storeCanvas(canvas: HTMLCanvasElement, format: FileRef["format"]): Promise<FileRef> {
  const blob = await new Promise<Blob | null>((resolve) =>
    format === "png" ? canvas.toBlob(resolve, "image/png") : canvas.toBlob(resolve, "image/jpeg", JPEG_QUALITY)
  );
  if (!blob) throw new Error("could not encode the picture");
  return fileStore().put(blob, format, canvas.width, canvas.height);
}

export async function importImage(file: File): Promise<ImportedPage> {
  const objectUrl = URL.createObjectURL(file);
  let image: HTMLImageElement;
  try {
    image = await decode(objectUrl);
  } catch {
    URL.revokeObjectURL(objectUrl);
    throw new ImportError(messages.notDecodable(file.name));
  }
  try {
    const width = image.naturalWidth;
    const height = image.naturalHeight;
    const size = fitWithin(width, height, REENCODE_MAX_EDGE);
    const canvas = document.createElement("canvas");
    canvas.width = size.width;
    canvas.height = size.height;
    const ctx = canvas.getContext("2d", { willReadFrequently: true });
    if (!ctx) throw new ImportError(messages.notDecodable(file.name));
    ctx.drawImage(image, 0, 0, size.width, size.height);
    // A JPEG has no alpha channel; anything else is looked at.
    const transparent = file.type !== "image/jpeg" && hasTransparency(ctx, size.width, size.height);
    if (keepsOriginal(file.type, file.size, width, height, transparent)) {
      const format = file.type === "image/png" ? "png" : "jpeg";
      return { file: await fileStore().put(file, format, width, height), height, width };
    }
    const format = storedFormat(transparent);
    if (format === "jpeg") {
      // On white, as PDF pages are: JPEG has no transparency to keep.
      ctx.globalCompositeOperation = "destination-over";
      ctx.fillStyle = "#ffffff";
      ctx.fillRect(0, 0, size.width, size.height);
    }
    return { file: await storeCanvas(canvas, format), height: size.height, width: size.width };
  } finally {
    URL.revokeObjectURL(objectUrl);
  }
}
