// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * Keeping the screen awake while a board is showing (spec §17.9).
 *
 * The rule, without the platform: the screen is kept awake while the board
 * is showing and there has been input on it in the last
 * `KEEP_AWAKE_IDLE_MS`. `apply` is told each time that answer changes; the
 * web holds a Screen Wake Lock for it (`_components/board/useKeepAwake.ts`),
 * the iPad app sets `isIdleTimerDisabled` (`KeepAwake.swift`).
 */

/** No input on the board for this long lets the screen lock again. */
export const KEEP_AWAKE_IDLE_MS = 15 * 60 * 1000;

export class KeepAwake {
  /** Whether the screen is being kept awake (the last value given to `apply`). */
  awake = false;
  private showing = false;
  private lastInput = 0;
  private timer: ReturnType<typeof setTimeout> | null = null;

  constructor(private readonly apply: (awake: boolean) => void) {}

  /**
   * The board is open, in the front and not covered (or no longer). Coming
   * on screen counts as input.
   */
  setShowing(showing: boolean) {
    if (showing && !this.showing) this.lastInput = Date.now();
    this.showing = showing;
    this.update();
  }

  /** A press or a key on the board screen. */
  input() {
    this.lastInput = Date.now();
    this.update();
  }

  /** Lets go for good (the board is closed). */
  dispose() {
    this.setShowing(false);
  }

  private update() {
    if (this.timer !== null) {
      clearTimeout(this.timer);
      this.timer = null;
    }
    const left = this.lastInput + KEEP_AWAKE_IDLE_MS - Date.now();
    const awake = this.showing && left > 0;
    if (awake) {
      this.timer = setTimeout(() => {
        this.timer = null;
        this.update();
      }, left);
    }
    if (awake !== this.awake) {
      this.awake = awake;
      this.apply(awake);
    }
  }
}
