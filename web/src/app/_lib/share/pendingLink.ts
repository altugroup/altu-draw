// SPDX-License-Identifier: AGPL-3.0-or-later

import { parseItemUrl, type ItemLink } from "./logic";

/**
 * The board or folder link the page was opened with (spec/collaboration.md
 * §1.2, §1.4). The key in `#k=` is taken out of the address bar at once
 * (`history.replaceState`) and kept in `sessionStorage` under
 * `altu.pendingBoard` (this tab only) until the link has been opened —
 * across signing in, also with Apple or Google, which come back without
 * the fragment.
 */

export const PENDING_KEY = "altu.pendingBoard";
/** A kept link is forgotten after this long. */
const PENDING_MS = 60 * 60 * 1000;

type Stored = ItemLink & { at: number };

function read(): Stored | null {
  try {
    const raw = window.sessionStorage.getItem(PENDING_KEY);
    if (!raw) return null;
    const value = JSON.parse(raw) as Stored;
    if (typeof value?.id !== "string" || Date.now() - value.at > PENDING_MS) return null;
    return value;
  } catch {
    return null;
  }
}

/**
 * Look at the address: an item link is remembered, and its key removed
 * from the address bar. Returns the link the page is for (the remembered
 * key included), or null when the address is not an item link.
 */
export function captureLink(): ItemLink | null {
  if (typeof window === "undefined") return null;
  const link = parseItemUrl(window.location.href);
  if (!link) return null;
  const hadFragment = /(^#|&)k=/.test(window.location.hash);
  const kept = read();
  const key = link.key ?? (kept && kept.id === link.id ? kept.key : null);
  try {
    if (link.key || !kept || kept.id !== link.id) {
      window.sessionStorage.setItem(PENDING_KEY, JSON.stringify({ ...link, at: Date.now(), key } satisfies Stored));
    }
  } catch {
    // Blocked storage: the key works for this page load only.
  }
  if (hadFragment) {
    const url = new URL(window.location.href);
    url.hash = "";
    window.history.replaceState(window.history.state, "", url.toString().replace(/#$/, ""));
  }
  return { ...link, key };
}

/** The key kept for this item, if any. */
export function pendingKey(id: string): string | null {
  if (typeof window === "undefined") return null;
  const kept = read();
  return kept && kept.id === id.toLowerCase() ? kept.key : null;
}

/** Whether a link to someone's item is waiting (the sign-in page says so). */
export function hasPendingLink(): boolean {
  return typeof window !== "undefined" && read() !== null;
}

/** The link has been opened (or refused): forget it. */
export function clearPendingLink() {
  try {
    window.sessionStorage.removeItem(PENDING_KEY);
  } catch {
    // Nothing kept.
  }
}
