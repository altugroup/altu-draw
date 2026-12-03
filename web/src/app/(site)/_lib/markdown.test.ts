// SPDX-License-Identifier: AGPL-3.0-or-later

import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";

import { applyConditionals, renderInline, renderMarkdown } from "./markdown";

describe("renderInline", () => {
  it("escapes HTML and formats bold, italic and code", () => {
    expect(renderInline("a <b> **c** *d* `e_f`")).toBe(
      "a &lt;b&gt; <strong>c</strong> <em>d</em> <code>e_f</code>",
    );
  });

  it("links URLs, e-mail and bare domains without trailing punctuation", () => {
    const html = renderInline("See https://draw.altu.se/terms, mail a@b.se or imy.se.");
    expect(html).toContain('<a href="https://draw.altu.se/terms" rel="noopener noreferrer">https://draw.altu.se/terms</a>,');
    expect(html).toContain('<a href="mailto:a@b.se">a@b.se</a>');
    expect(html).toContain('<a href="https://imy.se" rel="noopener noreferrer">imy.se</a>.');
  });

  it("leaves file names alone", () => {
    expect(renderInline("THIRD_PARTY_NOTICES.md and selfhost/README.md")).toBe(
      "THIRD_PARTY_NOTICES.md and selfhost/README.md",
    );
  });

  it("fills placeholders and marks unknown ones", () => {
    expect(renderInline("{{A}} {{B}}", { placeholders: { A: "x&y" } })).toBe(
      'x&amp;y <mark class="placeholder">[B]</mark>',
    );
  });
});

describe("conditionals", () => {
  it("keeps or drops blocks, including negated flags", () => {
    const text = "a<!-- IF x -->X<!-- ENDIF --><!-- IF !x -->Y<!-- ENDIF -->b";
    expect(applyConditionals(text, { x: true })).toBe("aXb");
    expect(applyConditionals(text, {})).toBe("aYb");
  });
});

describe("blocks", () => {
  it("renders lists with nesting and continuation lines", () => {
    const { html } = renderMarkdown("- one\n  more\n  - inner\n- two\n\n1. a\n2. b\n");
    expect(html).toBe("<ul><li>one more<ul><li>inner</li></ul></li><li>two</li></ul>\n<ol><li>a</li><li>b</li></ol>");
  });

  it("keeps a list together across a comment between items", () => {
    const { html } = renderMarkdown("- one\n<!-- IF x -->\n- two\n<!-- ENDIF -->\n- three\n");
    expect(html).toBe("<ul><li>one</li><li>three</li></ul>");
  });

  it("renders tables, rules, headings and takes the h1 as title", () => {
    const r = renderMarkdown("---\ntitle: T\n---\n# Title\n\n## Sec\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n---\n");
    expect(r.title).toBe("Title");
    expect(r.frontMatter.title).toBe("T");
    expect(r.html).toContain('<h2 id="sec">Sec</h2>');
    expect(r.html).toContain("<td>1</td><td>2</td>");
    expect(r.html).toContain("<hr>");
  });
});

describe("docs/legal/public", () => {
  const dir = join(__dirname, "../../../../../docs/legal/public");
  for (const file of readdirSync(dir).filter((f) => f.endsWith(".md"))) {
    it(`${file} renders without leftovers`, () => {
      const { html, title } = renderMarkdown(readFileSync(join(dir, file), "utf8"), {
        flags: {},
        placeholders: { EMAIL_PROVIDER: "Provider", REPO_URL: "" },
      });
      expect(title).toBeTruthy();
      expect(html).not.toMatch(/<!--|-->|\{\{|DECIDE|\*\*|placeholder/);
      if (process.env.DUMP_LEGAL) console.log(`\n===== ${file}\n${html}`);
    });
  }
});
