// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * Facts and switches for Altu's public site (landing + legal pages).
 *
 * The (site) pages are Altu's own: they render only on Altu's hosted
 * instance (ALTU_HOSTED=1). A self-hosted copy gets a 404 for them, except
 * /open-source, so nobody else's server shows Altu's terms as its own.
 */

export type Lang = "en" | "sv";

export const SITE_ORIGIN = "https://draw.altu.se";

export const COMPANY = {
  address: "Kungsgatan 4, 411 19 Göteborg, Sweden",
  addressSv: "Kungsgatan 4, 411 19 Göteborg",
  email: "gustav.brochmann@altu.se",
  name: "Altu Group AB",
  orgNr: "559546-5823",
} as const;

/** Read at build/request time on the server only. */
export function isAltuHosted(): boolean {
  return process.env.ALTU_HOSTED === "1";
}

/** Public source repository; undefined until one exists (link hidden). */
export function sourceUrl(): string | undefined {
  return process.env.ALTU_SOURCE_URL || undefined;
}

/**
 * Whether the web app is live for the public. SALES' [WEB] strings (browser
 * CTA, "in the browser") show only when this is on.
 */
export function webAppLive(): boolean {
  return process.env.ALTU_WEB_APP_LIVE === "1";
}

/** App Store link; undefined until the app is live ("Coming to iPad"). */
export function appStoreUrl(): string | undefined {
  return process.env.ALTU_APP_STORE_URL || undefined;
}

/** Variant switches for <!-- IF flag --> blocks in docs/legal/public. */
export function legalFlags(): Record<string, boolean> {
  return {
    ...LEGAL_FLAGS,
    // Source repository published: on as soon as ALTU_SOURCE_URL is set.
    "repo-public": Boolean(sourceUrl()),
  };
}

const LEGAL_FLAGS: Record<string, boolean> = {
  // Stripe Managed Payments (Link is the seller): Altu is not the seller.
  "altu-seller": false,
  // Terms §12 inactivity closure: pending the user's decision.
  "inactivity-closure": false,
};

export const LEGAL_DOCS = {
  cookies: { file: "cookies", path: "/cookies" },
  "open-source": { file: "open-source-notice", path: "/open-source" },
  privacy: { file: "privacy-policy", path: "/privacy" },
  support: { file: "support", path: "/support" },
  terms: { file: "terms", path: "/terms" },
} as const;

export type LegalDoc = keyof typeof LEGAL_DOCS;

export function legalPath(doc: LegalDoc, lang: Lang): string {
  return lang === "sv" ? `/sv${LEGAL_DOCS[doc].path}` : LEGAL_DOCS[doc].path;
}

export const LABELS = {
  en: {
    cookies: "Cookies",
    draftBanner: "Draft for legal review. This text is not final and may change before launch.",
    emailProvider: "Our email delivery provider (EU)",
    footerContact: "Contact",
    home: "Altu Draw home",
    onThisPage: "On this page",
    openSource: "Open source",
    orgNr: "Org. no.",
    privacy: "Privacy",
    sourceCode: "Source code",
    support: "Support",
    switchLanguage: "På svenska",
    terms: "Terms",
  },
  sv: {
    cookies: "Cookies",
    draftBanner: "Utkast för juridisk granskning. Texten är inte slutgiltig och kan ändras före lansering.",
    emailProvider: "Vår leverantör av e-postutskick (EU)",
    footerContact: "Kontakt",
    home: "Altu Draw startsida",
    onThisPage: "På den här sidan",
    openSource: "Öppen källkod",
    orgNr: "Org.nr",
    privacy: "Integritet",
    sourceCode: "Källkod",
    support: "Support",
    switchLanguage: "In English",
    terms: "Villkor",
  },
} as const;
