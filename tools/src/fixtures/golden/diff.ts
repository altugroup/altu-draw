// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * Compares two PNG images pixel by pixel (fixtures/golden/README.md).
 *
 *   pnpm fixtures:golden:diff <a.png> <b.png> [--threshold 0] [--max-ratio 0] [--out diff.png]
 *
 * A pixel differs when any of its R, G, B, A channels differs by more than
 * `threshold` (0–255). The images match when the share of differing pixels
 * is at most `max-ratio` (0–1). Exit code 0 on a match, 1 otherwise.
 * `--out` writes a picture of the differences: differing pixels in red over
 * a dimmed grey copy of the first image.
 */

import { readFileSync, writeFileSync } from "node:fs";
import { resolve } from "node:path";
import { decodePng, encodePng, type Image } from "./png.ts";

export type DiffOptions = { maxRatio: number; threshold: number };

export type DiffResult = {
  /** Number of pixels whose largest channel difference exceeds the threshold. */
  different: number;
  /** A picture of the differences, or null when the sizes differ. */
  image: Image | null;
  match: boolean;
  /** The largest channel difference of any pixel. */
  maxDelta: number;
  /** Mean of the per-pixel largest channel difference. */
  meanDelta: number;
  pixels: number;
  ratio: number;
  sizeMismatch: boolean;
};

/** Tolerances proposed in fixtures/golden/README.md. */
export const SAME_RENDERER: DiffOptions = { maxRatio: 0, threshold: 0 };
export const CROSS_RENDERER: DiffOptions = { maxRatio: 0.01, threshold: 48 };

export function diffImages(a: Image, b: Image, options: DiffOptions): DiffResult {
  if (a.width !== b.width || a.height !== b.height) {
    return { different: 0, image: null, match: false, maxDelta: 255, meanDelta: 255, pixels: a.width * a.height, ratio: 1, sizeMismatch: true };
  }
  const pixels = a.width * a.height;
  const out = new Uint8Array(pixels * 4);
  let different = 0;
  let maxDelta = 0;
  let sum = 0;
  for (let index = 0; index < pixels; index += 1) {
    const at = index * 4;
    const delta = Math.max(
      Math.abs(a.data[at] - b.data[at]),
      Math.abs(a.data[at + 1] - b.data[at + 1]),
      Math.abs(a.data[at + 2] - b.data[at + 2]),
      Math.abs(a.data[at + 3] - b.data[at + 3])
    );
    sum += delta;
    if (delta > maxDelta) maxDelta = delta;
    if (delta > options.threshold) {
      different += 1;
      out[at] = 255;
      out[at + 1] = 0;
      out[at + 2] = 0;
    } else {
      // Rec. 601 luma of the first image, dimmed.
      const grey = Math.round((a.data[at] * 0.299 + a.data[at + 1] * 0.587 + a.data[at + 2] * 0.114) * 0.35);
      out[at] = out[at + 1] = out[at + 2] = grey;
    }
    out[at + 3] = 255;
  }
  const ratio = pixels === 0 ? 0 : different / pixels;
  return {
    different,
    image: { data: out, height: a.height, width: a.width },
    match: ratio <= options.maxRatio,
    maxDelta,
    meanDelta: pixels === 0 ? 0 : sum / pixels,
    pixels,
    ratio,
    sizeMismatch: false,
  };
}

export function diffFiles(a: string, b: string, options: DiffOptions, out?: string): DiffResult {
  const result = diffImages(decodePng(readFileSync(a)), decodePng(readFileSync(b)), options);
  if (out && result.image) writeFileSync(out, encodePng(result.image));
  return result;
}

export const describeDiff = (result: DiffResult) =>
  result.sizeMismatch
    ? "sizes differ"
    : `${result.different} of ${result.pixels} pixels differ (${(result.ratio * 100).toFixed(4)}%), max delta ${result.maxDelta}, mean delta ${result.meanDelta.toFixed(4)}`;

if (process.argv[1] && import.meta.url === new URL(`file://${resolve(process.argv[1])}`).href) {
  const args = process.argv.slice(2);
  const value = (flag: string) => {
    const index = args.indexOf(flag);
    return index >= 0 ? args.splice(index, 2)[1] : undefined;
  };
  const threshold = Number(value("--threshold") ?? 0);
  const maxRatio = Number(value("--max-ratio") ?? 0);
  const out = value("--out");
  // Paths are relative to where the command was typed (pnpm sets INIT_CWD).
  const from = process.env.INIT_CWD ?? process.cwd();
  if (args.length !== 2 || Number.isNaN(threshold) || Number.isNaN(maxRatio)) {
    console.error("usage: diff <a.png> <b.png> [--threshold 0..255] [--max-ratio 0..1] [--out diff.png]");
    process.exit(2);
  }
  const result = diffFiles(resolve(from, args[0]), resolve(from, args[1]), { maxRatio, threshold }, out ? resolve(from, out) : undefined);
  console.log(`${result.match ? "match" : "DIFFERENT"}: ${describeDiff(result)} (threshold ${threshold}, max ratio ${maxRatio})`);
  process.exit(result.match ? 0 : 1);
}
