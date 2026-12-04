// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Group } from "../samples.ts";

/** The sign-in code field (spec §17.1): typing, paste and autofill. */
export const SIGN_IN_GROUPS: Group[] = [
  {
    fn: "signIn.codeAfterInput",
    cases: [
      { name: "a first digit", input: { previous: "", typed: "4" } },
      { name: "one more digit", input: { previous: "48", typed: "482" } },
      { name: "Backspace", input: { previous: "482", typed: "48" } },
      { name: "a letter is dropped", input: { previous: "48", typed: "48x" } },
      { name: "a seventh digit is not taken", input: { previous: "482913", typed: "4829135" } },
      { name: "a pasted code with a space", input: { previous: "", typed: "482 913" } },
      { name: "a pasted sentence", input: { previous: "", typed: "Your code: 482913." } },
      { name: "pasted over a half-typed code: the pasted code wins", input: { previous: "1", typed: "1Your code: 482 913." } },
      { name: "pasted over a whole code", input: { previous: "123456", typed: "123456654321" } },
      { name: "a pasted text with more digits: the first six", input: { previous: "", typed: "482913 is valid for 15 minutes" } },
      { name: "everything cleared", input: { previous: "482913", typed: "" } },
      { name: "full-width digits are not digits", input: { previous: "", typed: "４８２" } },
    ],
  },
];
