// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * Pencil-only mode settings (spec §5.2–§5.4), per device and browser.
 *
 * Three flags in one localStorage entry, all off by default:
 * - `enabled`: only `pointerType: "pen"` draws; fingers navigate.
 * - `penSeen`: a pen has pressed the canvas on this device.
 * - `userChose`: the user toggled the setting, so auto-arming never
 *   overrides it again.
 *
 * Storage errors (Safari private mode) or a malformed value fall back to the
 * defaults, with changes kept in memory for the session. Every open tab
 * follows `storage` events for the entry (or a cleared store).
 *
 * The store starts at the defaults and only reads storage in `hydrate()`,
 * which components call after mounting, so the server render and the first
 * client render are always "off".
 */

export type PencilOnlyState = { enabled: boolean; penSeen: boolean; userChose: boolean };

const STORAGE_KEY = "canvas.pencilOnly";
const DEFAULTS: PencilOnlyState = { enabled: false, penSeen: false, userChose: false };

let state: PencilOnlyState = DEFAULTS;
let hydrated = false;
const listeners = new Set<() => void>();

/** The stored entry as flags; anything malformed or missing is the defaults. */
export function parsePencilOnly(raw: string | null): PencilOnlyState {
  if (!raw) return DEFAULTS;
  try {
    const value = JSON.parse(raw) as Partial<PencilOnlyState>;
    if (typeof value !== "object" || value === null) return DEFAULTS;
    return {
      enabled: value.enabled === true,
      penSeen: value.penSeen === true,
      userChose: value.userChose === true,
    };
  } catch {
    return DEFAULTS;
  }
}

function read(): PencilOnlyState {
  try {
    return parsePencilOnly(window.localStorage.getItem(STORAGE_KEY));
  } catch {
    return state;
  }
}

function write(next: PencilOnlyState) {
  state = next;
  try {
    window.localStorage.setItem(STORAGE_KEY, JSON.stringify(next));
  } catch {
    // Kept in memory for this session.
  }
  emit();
}

function emit() {
  for (const listener of listeners) listener();
}

function onStorage(event: StorageEvent) {
  if (event.key !== null && event.key !== STORAGE_KEY) return;
  const next = read();
  if (
    next.enabled !== state.enabled ||
    next.penSeen !== state.penSeen ||
    next.userChose !== state.userChose
  ) {
    state = next;
    emit();
  }
}

export const pencilOnlyStore = {
  getSnapshot: () => state,
  getServerSnapshot: () => DEFAULTS,

  /** Read the stored flags and follow other tabs. Safe to call repeatedly. */
  hydrate() {
    if (hydrated || typeof window === "undefined") return;
    hydrated = true;
    window.addEventListener("storage", onStorage);
    const next = read();
    if (next !== state) {
      state = next;
      emit();
    }
  },

  subscribe(listener: () => void) {
    listeners.add(listener);
    return () => listeners.delete(listener);
  },

  /** The toolbar toggle: sets the value and records that the user chose. */
  setByUser(enabled: boolean) {
    write({ ...state, enabled, userChose: true });
  },

  /**
   * A pen pressed the canvas (any tool, any modifiers). Returns true the
   * first time this turns Pencil-only on, so the caller shows the notice.
   */
  notePen(): boolean {
    const next = afterPenPress(state);
    if (next.state === state) return false;
    write(next.state);
    return next.armed;
  },
};

/**
 * The flags after a pen press (spec §5.3), as a pure rule: the first pen
 * ever seen is remembered and arms Pencil-only unless the user already
 * chose. `armed` is true when this press turned the mode on. A pen seen
 * before changes nothing (the same state object comes back).
 */
export function afterPenPress(state: PencilOnlyState): { armed: boolean; state: PencilOnlyState } {
  if (state.penSeen) return { armed: false, state };
  const arm = !state.userChose;
  return { armed: arm, state: { ...state, enabled: arm ? true : state.enabled, penSeen: true } };
}
