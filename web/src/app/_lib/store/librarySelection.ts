// SPDX-License-Identifier: AGPL-3.0-or-later

import { resolveParent, type LibraryItem } from "./library";

/**
 * Selecting several folders and boards in the library, and moving or
 * deleting them together (spec §17.2 "Selecting several"). Pure: the same
 * rules run on the iPad (CanvasEngine/LibrarySelection.swift), checked by
 * the vectors in fixtures/logic/library.
 */

/** What dropping (or "Move to…") the selection on a folder does. */
export type DropVerdict =
  /** At least one item moves. */
  | "move"
  /** Everything is already there: nothing changes, nothing is refused. */
  | "none"
  /** A folder would go into itself or into a folder inside it: refused (the gentle shake). */
  | "invalid";

/** Tap or ⌘/Ctrl-click: `id` leaves the selection, or joins it at the end. */
export function toggleSelected(selected: readonly string[], id: string): string[] {
  return selected.includes(id) ? selected.filter((other) => other !== id) : [...selected, id];
}

/**
 * Shift-click: everything from the anchor (the last item clicked without
 * Shift) to `target`, in the page's order, joins the selection. Without an
 * anchor on the page only `target` joins. The result is in page order;
 * ids not on the page are dropped (a selection belongs to one page).
 */
export function selectRange(order: readonly string[], selected: readonly string[], anchor: string | null, target: string): string[] {
  const end = order.indexOf(target);
  if (end < 0) return order.filter((id) => selected.includes(id));
  const start = anchor === null ? -1 : order.indexOf(anchor);
  const from = start < 0 ? end : Math.min(start, end);
  const to = start < 0 ? end : Math.max(start, end);
  const keep = new Set(selected);
  for (let index = from; index <= to; index += 1) keep.add(order[index]);
  return order.filter((id) => keep.has(id));
}

const mapOf = (items: readonly LibraryItem[]) => new Map(items.map((item) => [item.id, item]));

/**
 * The selected items that are not inside another selected folder, in the
 * order given, each once. A folder carries what is in it, so these are what
 * a move or a delete acts on, and what the counts ("5 items") count.
 * Ids that are not (or no longer) in the library are left out.
 */
export function selectionRoots(ids: readonly string[], items: readonly LibraryItem[]): string[] {
  const byId = mapOf(items);
  const chosen = new Set(ids.filter((id) => byId.has(id)));
  const out: string[] = [];
  for (const id of ids) {
    if (!chosen.has(id) || out.includes(id)) continue;
    let inside = false;
    const seen = new Set<string>([id]);
    for (let at = resolveParent(byId.get(id)!, byId); at && !seen.has(at); at = resolveParent(byId.get(at)!, byId)) {
      if (chosen.has(at)) {
        inside = true;
        break;
      }
      seen.add(at);
    }
    if (!inside) out.push(id);
  }
  return out;
}

/**
 * Moving the selection into `target` (a folder id, or null for the top
 * level): the ids that actually change folder, or null when the move is
 * refused — `target` is not a folder of the library, or it is one of the
 * selected folders or inside one.
 */
export function movePlan(ids: readonly string[], target: string | null, items: readonly LibraryItem[]): string[] | null {
  const byId = mapOf(items);
  if (target !== null && byId.get(target)?.kind !== "folder") return null;
  const roots = selectionRoots(ids, items);
  // The target and every folder above it, by the stored parents (so a loop
  // two devices made counts all its folders); none of them may go into it.
  const above = new Set<string>();
  for (let at: string | null = target; at && !above.has(at); at = byId.get(at)?.parentId ?? null) above.add(at);
  if (roots.some((id) => above.has(id))) return null;
  return roots.filter((id) => resolveParent(byId.get(id)!, byId) !== target);
}

/** {@link movePlan} as one word: what a drop on `target` does. */
export function dropVerdict(ids: readonly string[], target: string | null, items: readonly LibraryItem[]): DropVerdict {
  const plan = movePlan(ids, target, items);
  return plan === null ? "invalid" : plan.length === 0 ? "none" : "move";
}
