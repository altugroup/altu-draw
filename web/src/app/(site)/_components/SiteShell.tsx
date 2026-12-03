// SPDX-License-Identifier: AGPL-3.0-or-later

import Link from "next/link";

import { COMPANY, LABELS, isAltuHosted, legalPath, sourceUrl, type Lang } from "../_lib/site";
import styles from "./site.module.css";

/** The app icon's squiggle on navy, as an inline mark (no network request). */
export function Mark({ size = 28 }: { size?: number }) {
  return (
    <svg aria-hidden="true" className={styles.mark} height={size} viewBox="0 0 1024 1024" width={size}>
      <rect fill="var(--t-color-brand-navy)" height="1024" rx="224" width="1024" />
      <path
        d="M224 692 C 328 456, 464 320, 586 372 C 698 420, 558 638, 640 650 C 704 659, 760 560, 800 516"
        fill="none"
        stroke="var(--t-color-brand-yellow)"
        strokeLinecap="round"
        strokeLinejoin="round"
        strokeWidth="96"
      />
    </svg>
  );
}

interface ShellProps {
  /** The same page in the other language; omitted where there is none. */
  altHref?: string;
  children: React.ReactNode;
  /** Extra header links (the landing page's section anchors). */
  nav?: React.ReactNode;
  lang: Lang;
  /** Dark header over the landing hero. */
  tone?: "light" | "dark";
}

export function SiteShell({ altHref, children, lang, nav, tone = "light" }: ShellProps) {
  const t = LABELS[lang];
  return (
    <div className={styles.site} data-tone={tone} lang={lang}>
      <header className={styles.header}>
        <Link aria-label={t.home} className={styles.brand} href={lang === "sv" ? "/sv" : "/"}>
          <Mark />
          <span>Altu Draw</span>
        </Link>
        <nav className={styles.nav}>
          {nav}
          {altHref ? (
            <Link className={styles.lang} href={altHref} hrefLang={lang === "sv" ? "en" : "sv"}>
              {t.switchLanguage}
            </Link>
          ) : null}
        </nav>
      </header>
      {children}
      <SiteFooter lang={lang} />
    </div>
  );
}

export function SiteFooter({ lang }: { lang: Lang }) {
  const t = LABELS[lang];
  const hosted = isAltuHosted();
  const repo = sourceUrl();
  return (
    <footer className={styles.footer}>
      <div className={styles.footerInner}>
        <div className={styles.footerBrand}>
          <Mark size={24} />
          <span>Altu Draw</span>
        </div>
        <nav aria-label="Legal" className={styles.footerLinks}>
          {hosted ? (
            <>
              <Link href={legalPath("privacy", lang)}>{t.privacy}</Link>
              <Link href={legalPath("terms", lang)}>{t.terms}</Link>
              <Link href={legalPath("cookies", lang)}>{t.cookies}</Link>
              <Link href={legalPath("support", lang)}>{t.support}</Link>
            </>
          ) : null}
          <Link href={legalPath("open-source", lang)}>{t.openSource}</Link>
          {repo ? (
            <a href={repo} rel="noopener noreferrer">
              {t.sourceCode}
            </a>
          ) : null}
        </nav>
        {hosted ? (
          <address className={styles.company}>
            {COMPANY.name} · {t.orgNr} {COMPANY.orgNr} · {lang === "sv" ? COMPANY.addressSv : COMPANY.address}
            <br />
            {t.footerContact}: <a href={`mailto:${COMPANY.email}`}>{COMPANY.email}</a>
          </address>
        ) : null}
      </div>
    </footer>
  );
}
