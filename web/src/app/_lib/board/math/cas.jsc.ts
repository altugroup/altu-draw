// SPDX-License-Identifier: AGPL-3.0-or-later

import { autocompleteOptions } from "./cas";

/**
 * The iPad app's entry to the computer algebra (spec §9.7): `cas.ts` as one
 * script for JavaScriptCore, bundled by `ios/cas-sync.mjs`. The app calls
 * `altuAutocomplete(latex)` and gets the results as JSON (`null` when the
 * LaTeX can't be read as math), so both apps offer the same results.
 */
(globalThis as { altuAutocomplete?: (latex: string) => string }).altuAutocomplete = (latex) =>
  JSON.stringify(autocompleteOptions(latex));
