// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * The sign-in code field (spec §17.1): six digits, typed one by one,
 * pasted or filled in by the keyboard's suggestion. The twin of
 * ios/CanvasEngine/Sources/CanvasEngine/SignInCode.swift, checked by the
 * vectors in fixtures/logic/signIn.
 */

/** How many digits a code has (supabase/config.toml `otp_length`). */
export const CODE_LENGTH = 6;

/**
 * The code after a change to the field: `previous` is the code it held,
 * `typed` the field's whole new text.
 *
 * - Only digits count, and at most six: "123 456" and "Your code:
 *   123456." both give 123456; a letter is dropped.
 * - When one change brings in a whole code at once (a paste or an
 *   autofill), that code replaces what was there, so pasting over a
 *   half-typed code works.
 */
export function codeAfterInput(previous: string, typed: string): string {
  const digits = typed.replace(/[^0-9]/g, "");
  if (digits.length - previous.length >= CODE_LENGTH && digits.startsWith(previous)) {
    return digits.slice(previous.length, previous.length + CODE_LENGTH);
  }
  return digits.slice(0, CODE_LENGTH);
}
