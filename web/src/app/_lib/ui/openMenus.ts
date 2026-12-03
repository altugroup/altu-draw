// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * Which dropdowns and popovers are open, page-wide. The board's keyboard
 * handler consults it so that Escape with a menu open only closes the menu
 * (spec §14.8, §15).
 */

const open = new Set<symbol>();

export function registerOpenMenu(token: symbol): () => void {
  open.add(token);
  return () => {
    open.delete(token);
  };
}

export const isAnyMenuOpen = () => open.size > 0;
