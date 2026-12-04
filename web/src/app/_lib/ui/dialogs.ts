// SPDX-License-Identifier: AGPL-3.0-or-later

import { useSyncExternalStore } from "react";

/**
 * Which app-wide dialog is open: Settings, or the paywall sheet. Opened from
 * the account menu, from the library (a plan limit) and by the store (the
 * server refused a change because of a plan limit).
 */

export type SettingsSection = "account" | "export" | "subscription" | "delete";
/** "sharing": an owner without Plus pressed Share (spec/collaboration.md §3.1). */
export type PaywallReason = "canvases" | "bytes" | "settings" | "sharing";

export type DialogState = {
  paywall: PaywallReason | null;
  settings: SettingsSection | null;
};

let state: DialogState = { paywall: null, settings: null };
const listeners = new Set<() => void>();

function set(next: DialogState) {
  state = next;
  for (const listener of listeners) listener();
}

export const openSettings = (section: SettingsSection = "account") => set({ ...state, settings: section });
export const closeSettings = () => set({ ...state, settings: null });
export const openPaywall = (reason: PaywallReason) => set({ ...state, paywall: reason });
export const closePaywall = () => set({ ...state, paywall: null });

const subscribe = (listener: () => void) => {
  listeners.add(listener);
  return () => {
    listeners.delete(listener);
  };
};
const initial: DialogState = { paywall: null, settings: null };

export function useDialogs(): DialogState {
  return useSyncExternalStore(subscribe, () => state, () => initial);
}
