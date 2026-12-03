// SPDX-License-Identifier: AGPL-3.0-or-later

import "server-only";

import { readFileSync } from "node:fs";
import { join } from "node:path";

import { renderMarkdown, type Rendered } from "./markdown";
import { LABELS, LEGAL_DOCS, legalFlags, SITE_ORIGIN, legalPath, sourceUrl, type Lang, type LegalDoc } from "./site";

/**
 * docs/legal/public is the single source for the legal texts. The pages are
 * static, so the files are read at build time (cwd = web/).
 */
const LEGAL_DIR = join(process.cwd(), "..", "docs", "legal", "public");

const PATH_TO_DOC = new Map<string, LegalDoc>(
  (Object.keys(LEGAL_DOCS) as LegalDoc[]).map((doc) => [LEGAL_DOCS[doc].path, doc]),
);

/** Links to our own site become relative, and stay in the page's language. */
function rewriteHref(lang: Lang) {
  return (href: string): string => {
    if (!href.startsWith(SITE_ORIGIN)) return href;
    const path = href.slice(SITE_ORIGIN.length) || "/";
    const doc = PATH_TO_DOC.get(path.replace(/\/$/, ""));
    return doc ? legalPath(doc, lang) : path;
  };
}

export interface LegalText extends Rendered {
  draft: boolean;
  lastUpdated: string | undefined;
  version: string | undefined;
}

export function loadLegal(doc: LegalDoc, lang: Lang): LegalText {
  const source = readFileSync(join(LEGAL_DIR, `${LEGAL_DOCS[doc].file}.${lang}.md`), "utf8");
  const repo = sourceUrl();
  const rendered = renderMarkdown(source, {
    flags: legalFlags(),
    placeholders: {
      EMAIL_PROVIDER: LABELS[lang].emailProvider,
      // Only used inside <!-- IF repo-public --> blocks.
      REPO_URL: repo ?? "",
    },
    rewriteHref: rewriteHref(lang),
  });
  const version = rendered.frontMatter.version;
  return {
    ...rendered,
    draft: /draft|utkast/i.test(version ?? ""),
    lastUpdated: rendered.frontMatter.last_updated,
    version,
  };
}
