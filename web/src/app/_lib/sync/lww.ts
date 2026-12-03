// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * Last writer wins (spec/board-format.md §9.1): a write is stamped with a
 * Lamport clock and the device that made it, and the higher stamp wins (the
 * device id breaks ties so every device picks the same winner).
 */

export type Stamp = { c: number; p: string };

export const isNewer = (a: Stamp, b: Stamp) =>
  a.c > b.c || (a.c === b.c && a.p > b.p);
