// SPDX-License-Identifier: AGPL-3.0-or-later

import { describe, expect, it } from "vitest";

import { addDays, easterSunday, holidayName, isNonWorkingDay, isoDay, nextWorkingDay, swedishHolidays, weekday, type Day } from "./holidays";

const day = (iso: string): Day => {
  const [year, month, date] = iso.split("-").map(Number);
  return { day: date, month, year };
};
const table = (year: number) => Object.fromEntries(swedishHolidays(year).map((holiday) => [holiday.name, isoDay(holiday.date)]));

describe("Swedish holidays", () => {
  it("finds Easter Sunday by the Gregorian computus", () => {
    const known: Record<number, string> = {
      2008: "2008-03-23",
      2011: "2011-04-24",
      2019: "2019-04-21",
      2024: "2024-03-31",
      2025: "2025-04-20",
      2026: "2026-04-05",
      2027: "2027-03-28",
      2028: "2028-04-16",
      2029: "2029-04-01",
      2030: "2030-04-21",
      // The earliest and the latest Easter there is.
      2285: "2285-03-22",
      2038: "2038-04-25",
    };
    for (const [year, date] of Object.entries(known)) expect(isoDay(easterSunday(Number(year))), year).toBe(date);
    for (let year = 2020; year <= 2100; year += 1) expect(weekday(easterSunday(year)), String(year)).toBe(0);
  });

  it("lists the holidays and the three eves of 2027", () => {
    expect(table(2027)).toEqual({
      "All Saints' Day": "2027-11-06",
      "Ascension Day": "2027-05-06",
      "Boxing Day": "2027-12-26",
      "Christmas Day": "2027-12-25",
      "Christmas Eve": "2027-12-24",
      "Easter Monday": "2027-03-29",
      "Easter Sunday": "2027-03-28",
      Epiphany: "2027-01-06",
      "First of May": "2027-05-01",
      "Good Friday": "2027-03-26",
      "Midsummer Day": "2027-06-26",
      "Midsummer Eve": "2027-06-25",
      "National Day": "2027-06-06",
      "New Year's Day": "2027-01-01",
      "New Year's Eve": "2027-12-31",
      "Pentecost Sunday": "2027-05-16",
    });
    expect(swedishHolidays(2027).map((holiday) => isoDay(holiday.date))).toEqual([...swedishHolidays(2027).map((holiday) => isoDay(holiday.date))].sort());
  });

  it("moves the movable ones: 2026 and 2028", () => {
    expect(table(2026)).toMatchObject({
      "All Saints' Day": "2026-10-31",
      "Ascension Day": "2026-05-14",
      "Easter Monday": "2026-04-06",
      "Good Friday": "2026-04-03",
      "Midsummer Day": "2026-06-20",
      "Midsummer Eve": "2026-06-19",
      "Pentecost Sunday": "2026-05-24",
    });
    expect(table(2028)).toMatchObject({
      "All Saints' Day": "2028-11-04",
      "Ascension Day": "2028-05-25",
      "Easter Monday": "2028-04-17",
      "Good Friday": "2028-04-14",
      "Midsummer Day": "2028-06-24",
      "Midsummer Eve": "2028-06-23",
      "Pentecost Sunday": "2028-06-04",
    });
  });

  it("keeps Midsummer and All Saints' Day inside their weeks, on the right weekday, every year", () => {
    for (let year = 2024; year <= 2060; year += 1) {
      const dates = table(year);
      const eve = day(dates["Midsummer Eve"]);
      const midsummer = day(dates["Midsummer Day"]);
      const saints = day(dates["All Saints' Day"]);
      expect(weekday(eve), `${year} eve`).toBe(5);
      expect(eve.month === 6 && eve.day >= 19 && eve.day <= 25, `${year} eve`).toBe(true);
      expect(weekday(midsummer), `${year} midsummer`).toBe(6);
      expect(midsummer.month === 6 && midsummer.day >= 20 && midsummer.day <= 26, `${year} midsummer`).toBe(true);
      expect(weekday(saints), `${year} saints`).toBe(6);
      expect(dates["All Saints' Day"] >= `${year}-10-31` && dates["All Saints' Day"] <= `${year}-11-06`, `${year} saints`).toBe(true);
      expect(weekday(day(dates["Good Friday"])), `${year} good friday`).toBe(5);
      expect(weekday(day(dates["Ascension Day"])), `${year} ascension`).toBe(4);
    }
  });

  it("tells working days from the others", () => {
    expect(holidayName(day("2026-12-24"))).toBe("Christmas Eve");
    expect(holidayName(day("2027-03-26"))).toBe("Good Friday");
    expect(holidayName(day("2026-12-23"))).toBeNull();
    // Ascension Day fell on 1 May in 2008: one day, one name.
    expect(holidayName(day("2008-05-01"))).not.toBeNull();

    expect(isNonWorkingDay(day("2026-12-02"))).toBe(false); // a Wednesday
    expect(isNonWorkingDay(day("2026-12-05"))).toBe(true); // Saturday
    expect(isNonWorkingDay(day("2026-12-06"))).toBe(true); // Sunday
    expect(isNonWorkingDay(day("2027-01-06"))).toBe(true); // Epiphany, a Wednesday
    expect(isNonWorkingDay(day("2027-05-06"))).toBe(true); // Ascension Day, a Thursday
    expect(isNonWorkingDay(day("2027-05-07"))).toBe(false); // the Friday after it is an ordinary day
    expect(isNonWorkingDay(day("2028-06-06"))).toBe(true); // National Day, a Tuesday
    expect(isNonWorkingDay(day("2027-04-30"))).toBe(false); // Walpurgis Eve is not one of the three eves
  });

  it("steps to the next working day, over months and years", () => {
    expect(isoDay(nextWorkingDay(day("2026-12-02")))).toBe("2026-12-02");
    expect(isoDay(nextWorkingDay(day("2027-03-26")))).toBe("2027-03-30");
    expect(isoDay(nextWorkingDay(day("2026-12-24")))).toBe("2026-12-28");
    expect(isoDay(nextWorkingDay(day("2026-12-31")))).toBe("2027-01-04");
    expect(isoDay(nextWorkingDay(day("2027-10-30")))).toBe("2027-11-01");
    expect(isoDay(addDays(day("2028-02-15"), 14))).toBe("2028-02-29");
    expect(isoDay(addDays(day("2026-12-25"), 14))).toBe("2027-01-08");
  });
});
