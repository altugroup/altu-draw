// SPDX-License-Identifier: AGPL-3.0-or-later

import "server-only";

/**
 * Dates as the customer reads them: Swedish time, written out. Built from
 * parts so the result does not depend on the runtime's ICU punctuation.
 */

export type Lang = "en" | "sv";

const ZONE = "Europe/Stockholm";
export const DAY_MS = 86_400_000;

const MONTHS: Record<Lang, string[]> = {
  en: ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"],
  sv: ["januari", "februari", "mars", "april", "maj", "juni", "juli", "augusti", "september", "oktober", "november", "december"],
};

const partsFormat = new Intl.DateTimeFormat("en-GB", {
  day: "numeric",
  hour: "2-digit",
  hourCycle: "h23",
  minute: "2-digit",
  month: "numeric",
  second: "2-digit",
  timeZone: ZONE,
  year: "numeric",
});

type Wall = { day: number; hour: number; minute: number; month: number; second: number; year: number };

/** The wall-clock reading in Sweden at an instant. */
export function stockholm(at: Date): Wall {
  const out: Record<string, number> = {};
  for (const part of partsFormat.formatToParts(at)) if (part.type !== "literal") out[part.type] = Number(part.value);
  return { day: out.day, hour: out.hour, minute: out.minute, month: out.month, second: out.second, year: out.year };
}

/** "15 januari 2027" / "15 January 2027". */
export function formatDate(at: Date, lang: Lang): string {
  const wall = stockholm(at);
  return `${wall.day} ${MONTHS[lang][wall.month - 1]} ${wall.year}`;
}

/** "2 december 2026 kl. 14:05 (svensk tid)" / "2 December 2026 at 14:05 (Swedish time)". */
export function formatDateTime(at: Date, lang: Lang): string {
  const wall = stockholm(at);
  const time = `${String(wall.hour).padStart(2, "0")}:${String(wall.minute).padStart(2, "0")}`;
  return lang === "sv" ? `${formatDate(at, lang)} kl. ${time} (svensk tid)` : `${formatDate(at, lang)} at ${time} (Swedish time)`;
}

/** The instant a Swedish calendar day begins (`month` 1–12; days overflow like `Date.UTC`). */
export function stockholmMidnight(year: number, month: number, day: number): Date {
  const target = Date.UTC(year, month - 1, day);
  let guess = target;
  // Two rounds settle the offset, also across a daylight-saving change.
  for (let i = 0; i < 2; i += 1) {
    const wall = stockholm(new Date(guess));
    const shown = Date.UTC(wall.year, wall.month - 1, wall.day, wall.hour, wall.minute, wall.second);
    guess -= shown - target;
  }
  return new Date(guess);
}

/** "349 kr", "174,50 kr" / "174.50 kr"; other currencies as "12.00 EUR". Amounts are in the smallest unit. */
export function formatMoney(minor: number, currency: string, lang: Lang): string {
  const whole = Math.trunc(minor / 100);
  const cents = Math.abs(minor % 100);
  const number = cents === 0 ? String(whole) : `${whole}${lang === "sv" ? "," : "."}${String(cents).padStart(2, "0")}`;
  return currency.toLowerCase() === "sek" ? `${number} kr` : `${number} ${currency.toUpperCase()}`;
}
