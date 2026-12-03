// SPDX-License-Identifier: AGPL-3.0-or-later

import "server-only";

/**
 * Swedish non-working days, by algorithm (no table to keep up to date).
 *
 * Used for the end of the withdrawal period: under Regulation (EEC, Euratom)
 * No 1182/71, Article 3(4), a period whose last day is a Saturday, a Sunday
 * or a public holiday runs to the end of the next working day.
 *
 * The public holidays are those of lagen (1989:253) om allmänna helgdagar.
 * Midsummer Eve, Christmas Eve and New Year's Eve are not public holidays,
 * but lagen (1930:173) om beräkning av lagstadgad tid treats them the same
 * way, and counting them can only lengthen the customer's period.
 *
 * Everything here is calendar arithmetic on civil dates; no time zone is
 * involved (`Date.UTC` is used as a day counter only).
 */

/** A calendar day (`month` 1–12). */
export type Day = { day: number; month: number; year: number };

const serial = (day: Day) => Date.UTC(day.year, day.month - 1, day.day);

const fromSerial = (ms: number): Day => {
  const date = new Date(ms);
  return { day: date.getUTCDate(), month: date.getUTCMonth() + 1, year: date.getUTCFullYear() };
};

/** The day `count` days after `day` (negative: before). Months and years roll over. */
export function addDays(day: Day, count: number): Day {
  return fromSerial(Date.UTC(day.year, day.month - 1, day.day + count));
}

/** 0 = Sunday … 6 = Saturday. */
export function weekday(day: Day): number {
  return new Date(serial(day)).getUTCDay();
}

/** "2026-12-24". */
export function isoDay(day: Day): string {
  return `${String(day.year).padStart(4, "0")}-${String(day.month).padStart(2, "0")}-${String(day.day).padStart(2, "0")}`;
}

/** Easter Sunday in the Gregorian calendar (the anonymous "Meeus/Jones/Butcher" computus). */
export function easterSunday(year: number): Day {
  const a = year % 19;
  const b = Math.floor(year / 100);
  const c = year % 100;
  const d = Math.floor(b / 4);
  const e = b % 4;
  const f = Math.floor((b + 8) / 25);
  const g = Math.floor((b - f + 1) / 3);
  const h = (19 * a + b - d - g + 15) % 30;
  const i = Math.floor(c / 4);
  const k = c % 4;
  const l = (32 + 2 * e + 2 * i - h - k) % 7;
  const m = Math.floor((a + 11 * h + 22 * l) / 451);
  const month = Math.floor((h + l - 7 * m + 114) / 31);
  const day = ((h + l - 7 * m + 114) % 31) + 1;
  return { day, month, year };
}

/** The first day on or after `from` that falls on `target` (0 = Sunday … 6 = Saturday). */
function onOrAfter(from: Day, target: number): Day {
  return addDays(from, (target - weekday(from) + 7) % 7);
}

export type Holiday = { date: Day; name: string };

/** The Swedish holidays and the three eves of one year, in calendar order. */
export function swedishHolidays(year: number): Holiday[] {
  const easter = easterSunday(year);
  const midsummerDay = onOrAfter({ day: 20, month: 6, year }, 6);
  const list: Holiday[] = [
    { date: { day: 1, month: 1, year }, name: "New Year's Day" },
    { date: { day: 6, month: 1, year }, name: "Epiphany" },
    { date: addDays(easter, -2), name: "Good Friday" },
    { date: easter, name: "Easter Sunday" },
    { date: addDays(easter, 1), name: "Easter Monday" },
    { date: { day: 1, month: 5, year }, name: "First of May" },
    { date: addDays(easter, 39), name: "Ascension Day" },
    { date: addDays(easter, 49), name: "Pentecost Sunday" },
    { date: { day: 6, month: 6, year }, name: "National Day" },
    // The Friday between 19 and 25 June, and the Saturday between 20 and 26 June.
    { date: addDays(midsummerDay, -1), name: "Midsummer Eve" },
    { date: midsummerDay, name: "Midsummer Day" },
    // The Saturday between 31 October and 6 November.
    { date: onOrAfter({ day: 31, month: 10, year }, 6), name: "All Saints' Day" },
    { date: { day: 24, month: 12, year }, name: "Christmas Eve" },
    { date: { day: 25, month: 12, year }, name: "Christmas Day" },
    { date: { day: 26, month: 12, year }, name: "Boxing Day" },
    { date: { day: 31, month: 12, year }, name: "New Year's Eve" },
  ];
  return list.sort((x, y) => serial(x.date) - serial(y.date));
}

const cache = new Map<number, Map<string, string>>();

/** The holiday's name when `day` is a Swedish public holiday or one of the three eves, else null. */
export function holidayName(day: Day): string | null {
  let year = cache.get(day.year);
  if (!year) {
    year = new Map();
    // First name wins when two fall on one day (Ascension Day on 1 May, as in 2008).
    for (const holiday of swedishHolidays(day.year)) if (!year.has(isoDay(holiday.date))) year.set(isoDay(holiday.date), holiday.name);
    cache.set(day.year, year);
  }
  return year.get(isoDay(day)) ?? null;
}

/** A Saturday, a Sunday, a public holiday or one of the three eves. */
export function isNonWorkingDay(day: Day): boolean {
  const dow = weekday(day);
  return dow === 0 || dow === 6 || holidayName(day) !== null;
}

/** `day` itself when it is a working day, else the next working day. */
export function nextWorkingDay(day: Day): Day {
  let at = day;
  while (isNonWorkingDay(at)) at = addDays(at, 1);
  return at;
}
