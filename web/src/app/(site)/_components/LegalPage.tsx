// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Metadata } from "next";
import { notFound } from "next/navigation";

import { loadLegal } from "../_lib/legal";
import { LABELS, SITE_ORIGIN, isAltuHosted, legalPath, type Lang, type LegalDoc } from "../_lib/site";
import { SiteShell } from "./SiteShell";
import styles from "./site.module.css";

/** Altu's own texts exist only on Altu's instance; /open-source everywhere. */
function assertVisible(doc: LegalDoc): void {
  if (doc !== "open-source" && !isAltuHosted()) notFound();
}

export function legalMetadata(doc: LegalDoc, lang: Lang): Metadata {
  if (doc !== "open-source" && !isAltuHosted()) return {};
  const text = loadLegal(doc, lang);
  return {
    alternates: {
      canonical: `${SITE_ORIGIN}${legalPath(doc, lang)}`,
      languages: { en: legalPath(doc, "en"), sv: legalPath(doc, "sv") },
    },
    // Drafts stay out of search engines until the user approves publication.
    robots: text.draft ? { follow: false, index: false } : { follow: true, index: true },
    title: `${text.title ?? text.frontMatter.title} · Altu Draw`,
  };
}

export function LegalPage({ doc, lang }: { doc: LegalDoc; lang: Lang }) {
  assertVisible(doc);
  const text = loadLegal(doc, lang);
  const t = LABELS[lang];
  const sections = text.headings.filter((h) => h.depth === 2);

  return (
    <SiteShell altHref={legalPath(doc, lang === "sv" ? "en" : "sv")} lang={lang}>
      <main className={styles.legalMain}>
        {text.draft ? (
          <p className={styles.draft} role="note">
            {t.draftBanner}
          </p>
        ) : null}
        <h1 className={styles.legalTitle}>{text.title}</h1>
        <div className={styles.legalGrid}>
          {sections.length > 3 ? (
            <nav aria-label={t.onThisPage} className={styles.toc}>
              <p className={styles.tocTitle}>{t.onThisPage}</p>
              <ol>
                {sections.map((h) => (
                  <li key={h.id}>
                    <a href={`#${h.id}`}>{h.text.replace(/\*\*/g, "")}</a>
                  </li>
                ))}
              </ol>
            </nav>
          ) : null}
          {/* Trusted: rendered from docs/legal/public in this repository. */}
          <article className={styles.prose} dangerouslySetInnerHTML={{ __html: text.html }} />
        </div>
      </main>
    </SiteShell>
  );
}
