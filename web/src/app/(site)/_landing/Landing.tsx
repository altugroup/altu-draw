// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Metadata } from "next";
import Link from "next/link";

import { SiteShell } from "../_components/SiteShell";
import { SITE_ORIGIN, appStoreUrl, legalPath, webAppLive, type Lang } from "../_lib/site";
import { COPY } from "./copy";
import styles from "./landing.module.css";

/**
 * Altu's landing page. Not mounted here: ALTU DRAW mounts it at "/" when
 * ALTU_HOSTED=1 (the library moves to /app). Static, no cookies, no
 * third-party requests: fonts are self-hosted by next/font, images are ours.
 */

/** The app icon's stroke, drawn once across the hero. */
const SQUIGGLE = "M224 692 C 328 456, 464 320, 586 372 C 698 420, 558 638, 640 650 C 704 659, 760 560, 800 516";

export function landingMetadata(lang: Lang): Metadata {
  const t = COPY[lang];
  return {
    alternates: { canonical: lang === "sv" ? `${SITE_ORIGIN}/sv` : SITE_ORIGIN, languages: { en: "/", sv: "/sv" } },
    description: t.metaDescription,
    metadataBase: new URL(SITE_ORIGIN),
    // The app's root layout is noindex; the public landing page is not.
    robots: { follow: true, index: true },
    openGraph: {
      description: t.metaDescription,
      images: [{ height: 630, url: "/site/og.png", width: 1200 }],
      locale: lang === "sv" ? "sv_SE" : "en_GB",
      siteName: "Altu Draw",
      title: `Altu Draw: ${t.heroTitle}`,
      type: "website",
    },
    title: `Altu Draw: ${t.heroTitle}`,
  };
}

function Screen({ alt, priority, src }: { alt: string; priority?: boolean; src: string }) {
  return (
    <div className={styles.device}>
      {/* eslint-disable-next-line @next/next/no-img-element -- static asset, sized by CSS */}
      <img alt={alt} decoding="async" height={1200} loading={priority ? "eager" : "lazy"} src={src} width={1600} />
    </div>
  );
}

export function Landing({ lang }: { lang: Lang }) {
  const t = COPY[lang];
  const web = webAppLive();
  const store = appStoreUrl();
  const [statement, ...features] = t.benefits.filter((b) => web || !b.web);

  return (
    <SiteShell
      altHref={lang === "sv" ? "/" : "/sv"}
      lang={lang}
      nav={
        <>
          <a className={styles.navLink} href="#pricing">
            {t.navPricing}
          </a>
          <a className={styles.navLink} href="#faq">
            {t.navFaq}
          </a>
        </>
      }
      tone="dark"
    >
      <main>
        <section className={styles.hero}>
          <div className={styles.heroText}>
            <h1 className={styles.heroTitle}>
              {t.heroTitle}
              <svg aria-hidden="true" className={styles.squiggle} viewBox="200 300 620 420">
                <path d={SQUIGGLE} pathLength={1} />
              </svg>
            </h1>
            <p className={styles.heroSub}>{web ? t.heroSubWeb : t.heroSub}</p>
            <div className={styles.ctas}>
              {store ? (
                // TODO(launch): swap for Apple's official badge artwork, self-hosted.
                <a className={styles.ctaPrimary} href={store} rel="noopener noreferrer">
                  {t.ctaAppStore}
                </a>
              ) : (
                <span className={styles.coming}>{t.comingToIpad}</span>
              )}
              {web ? (
                <Link className={styles.ctaSecondary} href="/app">
                  {t.ctaBrowser}
                </Link>
              ) : null}
            </div>
          </div>
          <div className={styles.heroScreen}>
            <Screen alt={t.heroImageAlt} priority src="/site/screen-01-infinite-canvas.webp" />
          </div>
        </section>

        <section className={styles.statement}>
          <h2>{statement.title}</h2>
          <p>{statement.body}</p>
        </section>

        <section className={styles.features}>
          {features.map((b) => (
            <article className={styles.feature} key={b.title}>
              <div className={styles.featureText}>
                <h2>{b.title}</h2>
                <p>{b.body}</p>
              </div>
              {b.image ? <Screen alt={b.image.alt} src={b.image.src} /> : null}
            </article>
          ))}
        </section>

        <section className={styles.private}>
          <div className={styles.privateText}>
            <h2>{t.privacy.title}</h2>
            <p>{t.privacy.body}</p>
            <Link className={styles.textLink} href={legalPath("open-source", lang)}>
              {t.privacy.link}
            </Link>
          </div>
          <Screen
            alt={lang === "sv" ? "Altu Draw-tavla om integritet och öppen källkod" : "An Altu Draw board about privacy and open source"}
            src="/site/screen-06-private-open-source.webp"
          />
        </section>

        <section aria-labelledby="pricing-title" className={styles.pricing} id="pricing">
          <h2 id="pricing-title">{t.pricing.title}</h2>
          <div className={styles.plans}>
            <div className={styles.plan}>
              <h3>{t.pricing.free.name}</h3>
              <p className={styles.price}>{t.pricing.free.price}</p>
              <p>{t.pricing.free.features}</p>
            </div>
            <div className={`${styles.plan} ${styles.planPlus}`}>
              <h3>{t.pricing.plus.name}</h3>
              <p>{t.pricing.plus.features}</p>
              <dl className={styles.options}>
                <div>
                  <dt className={styles.price}>{t.pricing.plus.monthly}</dt>
                </div>
                <div>
                  <dt className={styles.price}>{t.pricing.plus.yearly}</dt>
                  <dd>
                    ({t.pricing.plus.yearlyPerMonth})
                    <br />
                    {t.pricing.plus.yearlyTrial}
                  </dd>
                </div>
              </dl>
            </div>
          </div>
          <p className={styles.terms}>
            {t.pricing.vat} {t.pricing.note}
            {t.pricing.otherCurrencies ? (
              <>
                <br />
                {t.pricing.otherCurrencies}
              </>
            ) : null}
          </p>
        </section>

        <section aria-labelledby="faq-title" className={styles.faq} id="faq">
          <h2 id="faq-title">{t.faqTitle}</h2>
          <div className={styles.faqList}>
            {t.faq.map((f) => (
              <details key={f.q}>
                <summary>{f.q}</summary>
                <p>{web && f.aWeb ? f.aWeb : f.a}</p>
              </details>
            ))}
          </div>
        </section>
      </main>
    </SiteShell>
  );
}
