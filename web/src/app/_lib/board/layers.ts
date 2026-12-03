// SPDX-License-Identifier: AGPL-3.0-or-later

import type { BoardImage, ImageLayer } from "./types";

/**
 * Image stacking (spec §10.4): every image is behind or in front of the ink,
 * with an explicit order inside its group.
 */

const byOrder = (a: BoardImage, b: BoardImage) =>
  a.order - b.order || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0);

/** The images of one layer, back first. */
export const imagesInLayer = (images: BoardImage[], layer: ImageLayer) =>
  images.filter((image) => image.layer === layer).sort(byOrder);

/** Every image, back first: behind-ink images, then front images. */
export const imagesBackToFront = (images: BoardImage[]) => [
  ...imagesInLayer(images, "behind"),
  ...imagesInLayer(images, "front"),
];

/** An order value that puts a new image at the back of `layer`. */
export function backOrder(images: BoardImage[], layer: ImageLayer): number {
  const group = imagesInLayer(images, layer);
  return group.length > 0 ? group[0].order - 1 : 0;
}

/** An order value that puts a new image at the front of `layer`. */
export function frontOrder(images: BoardImage[], layer: ImageLayer): number {
  const group = imagesInLayer(images, layer);
  return group.length > 0 ? group[group.length - 1].order + 1 : 0;
}

/**
 * Whether the image can move one step back (−1) or forward (+1). Only the
 * backmost behind-ink image can't go back, and only the frontmost front
 * image can't come forward: any other image at the edge of its group can
 * still cross the ink.
 */
export function canMoveLayer(images: BoardImage[], id: string, direction: -1 | 1): boolean {
  const image = images.find((item) => item.id === id);
  if (!image) return false;
  const group = imagesInLayer(images, image.layer);
  const index = group.findIndex((item) => item.id === id);
  if (direction < 0) return image.layer === "front" || index > 0;
  return image.layer === "behind" || index < group.length - 1;
}

/**
 * The image moved one step back (−1) or forward (+1) through the stack
 * (spec §10.4). Inside a group it passes its neighbour; at the edge of a
 * group it crosses the ink: the backmost front image becomes the frontmost
 * behind-ink image, and the other way round. Only the moved image changes.
 * Returns null when it can't move further that way.
 */
export function moveLayer(images: BoardImage[], id: string, direction: -1 | 1): BoardImage | null {
  const image = images.find((item) => item.id === id);
  if (!image || !canMoveLayer(images, id, direction)) return null;
  const group = imagesInLayer(images, image.layer);
  const index = group.findIndex((item) => item.id === id);
  const next = index + direction;
  if (next < 0 || next >= group.length) {
    // Cross the ink into the other group.
    const layer: ImageLayer = image.layer === "front" ? "behind" : "front";
    const others = images.filter((item) => item.id !== id);
    const order = direction < 0 ? frontOrder(others, layer) : backOrder(others, layer);
    return { ...image, layer, order };
  }
  const neighbour = group[next];
  const beyond = group[next + direction];
  const order = beyond ? (neighbour.order + beyond.order) / 2 : neighbour.order + direction;
  // Equal orders can't be split; step a whole unit instead (ties break by id).
  const safe = beyond && (order === neighbour.order || order === beyond.order)
    ? neighbour.order + direction * 0.5
    : order;
  return { ...image, order: safe };
}
