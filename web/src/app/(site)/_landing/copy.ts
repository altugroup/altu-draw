// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * Landing-page copy from ALTU DRAW SALES (draft, 2026-12-02), checked
 * against the legal guardrails: prices include VAT, the yearly plan shows a
 * per-month figure, auto-renewal and the yearly-only trial are stated, no
 * "for kids", no "end-to-end encrypted", no "AI" beyond "no AI on your notes".
 *
 * Strings tagged `web` only show once the web app is public
 * (ALTU_WEB_APP_LIVE=1).
 */

import type { Lang } from "../_lib/site";

export interface Benefit {
  body: string;
  image?: { alt: string; src: string };
  title: string;
  web?: boolean;
}

export interface Faq {
  a: string;
  /** Replaces `a` when the web app is live. */
  aWeb?: string;
  q: string;
}

export interface LandingCopy {
  benefits: Benefit[];
  comingToIpad: string;
  ctaAppStore: string;
  ctaBrowser: string;
  faq: Faq[];
  faqTitle: string;
  heroImageAlt: string;
  heroSub: string;
  heroSubWeb: string;
  heroTitle: string;
  metaDescription: string;
  navFaq: string;
  navPricing: string;
  pricing: {
    free: { features: string; name: string; price: string };
    note: string;
    otherCurrencies?: string;
    plus: {
      features: string;
      monthly: string;
      name: string;
      yearly: string;
      yearlyPerMonth: string;
      yearlyTrial: string;
    };
    title: string;
    vat: string;
  };
  privacy: { body: string; link: string; title: string };
}

export const COPY: Record<Lang, LandingCopy> = {
  en: {
    benefits: [
      {
        body: "Zoom out to see a whole course on one board. Zoom in to work through a proof. The page never runs out.",
        title: "Room to think",
      },
      {
        body: "Type an equation in LaTeX and it renders right beside your ink.",
        image: { alt: "A board with handwritten notes next to a typeset Fourier series", src: "/site/screen-02-latex.webp" },
        title: "Handwriting meets LaTeX",
      },
      {
        body: "Import lecture PDFs and images and write straight on top of them with pen and highlighter.",
        image: { alt: "A lecture PDF page with handwritten notes and highlights on top", src: "/site/screen-03-pdf-markup.webp" },
        title: "Write on your slides",
      },
      {
        body: "Palm rejection, a Pencil-only mode, double-tap, and lines and shapes that snap straight when you hold.",
        image: { alt: "Hand-drawn shapes snapped into clean lines, circles and rectangles", src: "/site/screen-04-shapes.webp" },
        title: "Made for Apple Pencil",
      },
      {
        body: "Your boards and folders are the same on iPad and in the browser.",
        image: { alt: "The same library of boards on an iPad and in a web browser", src: "/site/screen-05-library-sync.webp" },
        title: "iPad and laptop, one library",
        web: true,
      },
    ],
    comingToIpad: "Coming to iPad",
    ctaAppStore: "Download on the App Store",
    ctaBrowser: "Open in browser",
    faq: [
      { a: "Yes. You get 3 boards with every tool. Altu Draw Plus removes the limit.", q: "Is Altu Draw free?" },
      {
        a: "You keep all your boards and can still open, export and delete them. The 3 boards you edited last before Plus ended stay editable. The others are read-only until you subscribe again or delete boards to get back to 3. While you have more than 3 boards, you can't add new ones.",
        q: "What happens if I cancel Plus?",
      },
      {
        a: "Boards you've opened work offline and sync when you're back online. Signing in needs a connection.",
        q: "Does it work offline?",
      },
      {
        a: "iPad with iPadOS 17 or later. There's no iPhone or Android app yet.",
        aWeb: "iPad with iPadOS 17 or later, and a modern browser on your computer. There's no iPhone or Android app yet.",
        q: "Which devices does it run on?",
      },
      { a: "No. There's no tracking, no ads and no AI on your notes.", q: "Do you use my notes for ads or AI?" },
      {
        a: "Yes, under the AGPL-3.0. The source code and a self-hosting guide are linked at the bottom of this page.",
        q: "Is it really open source?",
      },
    ],
    faqTitle: "Questions",
    heroImageAlt: "An Altu Draw board with handwriting, a graph, a formula and a PDF page side by side",
    heroSub: "An infinite canvas for handwriting, maths and diagrams, with Apple Pencil on iPad.",
    heroSubWeb: "An infinite canvas for handwriting, maths and diagrams, with Apple Pencil on iPad and your boards in the browser.",
    heroTitle: "Notes without page edges",
    metaDescription:
      "Altu Draw is an infinite canvas for handwriting, maths and diagrams, with Apple Pencil on iPad. No tracking, no ads, no AI on your notes.",
    navFaq: "Questions",
    navPricing: "Pricing",
    pricing: {
      free: { features: "3 boards, every tool.", name: "Free", price: "0 kr" },
      note: "The yearly plan starts with a 1-week free trial; the monthly plan has no trial. Plans renew automatically until you cancel. If you stop paying, you keep every board. You can still open, export and delete all of them, and the 3 boards you edited last stay editable. The rest are read-only until you subscribe again or delete boards to get back to 3. While you have more than 3 boards, you can't add new ones.",
      otherCurrencies: "Also $3.99/month or $29.99/year · €3.99 / €29.99 · £3.99 / £27.99.",
      plus: {
        features: "Unlimited boards.",
        monthly: "49 kr/month",
        name: "Altu Draw Plus",
        yearly: "349 kr/year",
        yearlyPerMonth: "about 29 kr/month",
        yearlyTrial: "1-week free trial",
      },
      title: "Pricing",
      vat: "Prices include VAT.",
    },
    privacy: {
      body: "No tracking, no ads, no AI on your notes. The code is open under the AGPL, and you can run Altu Draw on your own server.",
      link: "Open source and self-hosting",
      title: "Private and open source",
    },
  },
  sv: {
    benefits: [
      {
        body: "Zooma ut och se en hel kurs på en tavla. Zooma in och räkna dig igenom ett bevis. Sidan tar aldrig slut.",
        title: "Plats att tänka",
      },
      {
        body: "Skriv en formel i LaTeX så visas den snyggt satt direkt bredvid det du skrivit för hand.",
        image: { alt: "En tavla med handskrivna anteckningar bredvid en typsatt Fourierserie", src: "/site/screen-02-latex.webp" },
        title: "Handskrift möter LaTeX",
      },
      {
        body: "Importera föreläsnings-PDF:er och bilder och skriv direkt på dem med penna och överstrykningspenna.",
        image: { alt: "En föreläsningssida som PDF med handskrivna anteckningar och markeringar", src: "/site/screen-03-pdf-markup.webp" },
        title: "Skriv direkt på föreläsningen",
      },
      {
        body: "Appen ignorerar handflatan, har ett läge för bara Pencil och dubbeltryck, och linjer och former rätas upp när du håller kvar pennan.",
        image: { alt: "Handritade former som rätats upp till raka linjer, cirklar och rektanglar", src: "/site/screen-04-shapes.webp" },
        title: "Byggd för Apple Pencil",
      },
      {
        body: "Dina tavlor och mappar är desamma på iPad och i webbläsaren.",
        image: { alt: "Samma bibliotek med tavlor på en iPad och i en webbläsare", src: "/site/screen-05-library-sync.webp" },
        title: "iPad och dator, ett bibliotek",
        web: true,
      },
    ],
    comingToIpad: "Kommer snart till iPad",
    ctaAppStore: "Hämta i App Store",
    ctaBrowser: "Öppna i webbläsaren",
    faq: [
      { a: "Ja. Du får 3 tavlor med alla verktyg. Altu Draw Plus tar bort gränsen.", q: "Är Altu Draw gratis?" },
      {
        a: "Du behåller alla tavlor och kan fortfarande öppna, exportera och radera dem. De 3 tavlor du senast redigerade innan Plus tog slut går fortfarande att redigera. Resten blir skrivskyddade tills du tecknar Plus igen eller raderar tavlor så att du har högst 3. Så länge du har fler än 3 tavlor kan du inte lägga till nya.",
        q: "Vad händer om jag säger upp Plus?",
      },
      {
        a: "Tavlor du har öppnat fungerar offline och synkas när du är online igen. För att logga in behöver du uppkoppling.",
        q: "Fungerar det offline?",
      },
      {
        a: "iPad med iPadOS 17 eller senare. Det finns ingen app för iPhone eller Android än.",
        aWeb: "iPad med iPadOS 17 eller senare och en modern webbläsare på datorn. Det finns ingen app för iPhone eller Android än.",
        q: "Vilka enheter fungerar det på?",
      },
      {
        a: "Nej. Ingen spårning, inga annonser och ingen AI på dina anteckningar.",
        q: "Använder ni mina anteckningar till annonser eller AI?",
      },
      {
        a: "Ja, under AGPL-3.0. Källkoden och en guide för att köra en egen server finns längst ner på sidan.",
        q: "Är det verkligen öppen källkod?",
      },
    ],
    faqTitle: "Vanliga frågor",
    heroImageAlt: "En tavla i Altu Draw med handskrift, en graf, en formel och en PDF-sida bredvid varandra",
    heroSub: "En oändlig yta för handskrift, matte och diagram, med Apple Pencil på iPad.",
    heroSubWeb: "En oändlig yta för handskrift, matte och diagram, med Apple Pencil på iPad och dina tavlor i webbläsaren.",
    heroTitle: "Anteckningar utan sidkanter",
    metaDescription:
      "Altu Draw är en oändlig yta för handskrift, matte och diagram, med Apple Pencil på iPad. Ingen spårning, inga annonser, ingen AI på dina anteckningar.",
    navFaq: "Frågor",
    navPricing: "Priser",
    pricing: {
      free: { features: "3 tavlor, alla verktyg.", name: "Gratis", price: "0 kr" },
      note: "Årsplanen börjar med en veckas gratis provperiod; månadsplanen har ingen provperiod. Planerna förnyas automatiskt tills du säger upp dem. Om du slutar betala behåller du alla tavlor. Du kan fortfarande öppna, exportera och radera dem alla, och de 3 tavlor du senast redigerade går fortfarande att redigera. Resten blir skrivskyddade tills du tecknar Plus igen eller raderar tavlor så att du har högst 3. Så länge du har fler än 3 tavlor kan du inte lägga till nya.",
      plus: {
        features: "Obegränsat antal tavlor.",
        monthly: "49 kr/mån",
        name: "Altu Draw Plus",
        yearly: "349 kr/år",
        yearlyPerMonth: "cirka 29 kr/mån",
        yearlyTrial: "En veckas gratis provperiod",
      },
      title: "Priser",
      vat: "Priserna inkluderar moms.",
    },
    privacy: {
      body: "Ingen spårning, inga annonser, ingen AI på dina anteckningar. Koden är öppen under AGPL och du kan köra Altu Draw på din egen server.",
      link: "Öppen källkod och egen server",
      title: "Privat och öppen källkod",
    },
  },
};
