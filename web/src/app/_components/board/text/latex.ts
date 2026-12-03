// SPDX-License-Identifier: AGPL-3.0-or-later

import katex from "katex";
import { splitLatex } from "../../../_lib/board/text";

/**
 * A text box's text as HTML with its math rendered by KaTeX (spec §9.6).
 * Bad input never throws: KaTeX shows its own inline error rendering.
 */

const escapeHtml = (text: string) =>
  text.replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);

const cache = new Map<string, string>();

export function latexToHtml(source: string): string {
  const hit = cache.get(source);
  if (hit !== undefined) return hit;
  const html = splitLatex(source)
    .map((part) =>
      part.type === "text"
        ? escapeHtml(part.text)
        : katex.renderToString(part.tex, {
            displayMode: part.display,
            output: "htmlAndMathml",
            throwOnError: false,
          })
    )
    .join("");
  if (cache.size > 500) cache.clear();
  cache.set(source, html);
  return html;
}
