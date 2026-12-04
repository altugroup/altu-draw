// SPDX-License-Identifier: AGPL-3.0-or-later

/// The sign-in code field (spec §17.1): six digits, typed one by one, pasted
/// or filled in by the keyboard's suggestion. The twin of
/// web/src/app/_lib/signInCode.ts, checked by the vectors in
/// fixtures/logic/signIn.

/// How many digits a code has (supabase/config.toml `otp_length`).
public let signInCodeLength = 6

/// The code after a change to the field: `previous` is the code it held,
/// `typed` the field's whole new text.
///
/// - Only digits count, and at most six: "123 456" and "Your code:
///   123456." both give 123456; a letter is dropped.
/// - When one change brings in a whole code at once (a paste or an
///   autofill), that code replaces what was there, so pasting over a
///   half-typed code works.
public func codeAfterInput(_ previous: String, _ typed: String) -> String {
    let digits = String(typed.unicodeScalars.filter { $0.value >= 0x30 && $0.value <= 0x39 }.map(Character.init))
    if digits.count - previous.count >= signInCodeLength, digits.hasPrefix(previous) {
        return String(digits.dropFirst(previous.count).prefix(signInCodeLength))
    }
    return String(digits.prefix(signInCodeLength))
}
