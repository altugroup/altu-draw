// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * Placing stickers with the number keys (spec §11).
 *
 * Digits build up a number. While the digits so far could still grow into a
 * longer existing number, wait 600 ms for the next digit; otherwise place at
 * once. A digit that doesn't continue any existing number starts a new
 * number on its own (a number that was waiting is placed first). An unknown
 * number does nothing.
 *
 * DOM-free: the clock is injected so the rules can be tested directly.
 */

export const STICKER_DIGIT_WAIT_MS = 600;

type Clock = {
  clear(handle: unknown): void;
  set(run: () => void, ms: number): unknown;
};

const realClock: Clock = {
  clear: (handle) => clearTimeout(handle as ReturnType<typeof setTimeout>),
  set: (run, ms) => setTimeout(run, ms),
};

export class StickerDigits {
  private buffer = "";
  private timer: unknown = null;

  constructor(
    /** The sticker numbers that exist right now. */
    private readonly numbers: () => readonly number[],
    private readonly place: (number: number) => void,
    private readonly clock: Clock = realClock
  ) {}

  /** A digit key was pressed. */
  press(digit: number) {
    const names = this.numbers().map(String);
    const continues = (prefix: string) => names.some((name) => name.startsWith(prefix));
    const longer = (prefix: string) => names.some((name) => name.length > prefix.length && name.startsWith(prefix));

    this.stopTimer();
    let next = this.buffer + String(digit);
    if (!continues(next)) {
      // Doesn't continue: what was waiting is placed, and this digit starts over.
      this.commit();
      next = String(digit);
      if (!continues(next)) return;
    }
    this.buffer = next;
    if (longer(next)) {
      this.timer = this.clock.set(() => {
        this.timer = null;
        this.commit();
      }, STICKER_DIGIT_WAIT_MS);
    } else {
      this.commit();
    }
  }

  /** Forget any digits typed so far. */
  reset() {
    this.stopTimer();
    this.buffer = "";
  }

  private commit() {
    const value = this.buffer;
    this.buffer = "";
    if (!value) return;
    const number = Number(value);
    if (this.numbers().includes(number)) this.place(number);
  }

  private stopTimer() {
    if (this.timer !== null) this.clock.clear(this.timer);
    this.timer = null;
  }
}
