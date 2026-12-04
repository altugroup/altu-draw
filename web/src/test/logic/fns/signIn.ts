// SPDX-License-Identifier: AGPL-3.0-or-later

import { codeAfterInput } from "../../../app/_lib/signInCode";
import { area, type FnSpec, type In } from "../harness";

/** The sign-in code field (spec §17.1). */
export const SIGN_IN_FNS: FnSpec[] = [
  ...area("signIn", "_lib/signInCode.ts", {
    "signIn.codeAfterInput": {
      input: { previous: "string (the code the field held)", typed: "string (the field's whole new text)" },
      notes: "Only ASCII digits count, at most six; a change that brings in a whole code at once replaces what was there.",
      output: "string (0–6 digits)",
      run: (i: In) => codeAfterInput(i.previous, i.typed),
    },
  }),
];
