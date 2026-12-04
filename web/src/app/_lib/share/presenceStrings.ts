// SPDX-License-Identifier: AGPL-3.0-or-later

import { useStrings, type Lang } from "../i18n";

/**
 * The texts of presence (spec/collaboration.md §2.1, §6.1, §6.2), in
 * English and Swedish. Wordings the spec gives are used as they are.
 */

const plural = (n: number, one: string, many: string) => (n === 1 ? one : many);

const en = {
  peopleHere: "People on this board",
  more: (n: number) => `+${n}`,
  moreTitle: (n: number) => `${n} more ${plural(n, "person", "people")}`,
  roleOwner: "Owner",
  roleEditor: "Can edit",
  roleViewer: "Can view",
  goTo: "Go to",
  noView: "Not seen on the board yet",
  whereIsEveryone: "Where is everyone",
  peopleWithAccess: "People with access",
  overviewHint: "Tap a place to go there.",
  close: "Close",
  isTyping: (name: string) => `${name} is typing…`,
  typingHere: (name: string) => `${name} is typing in this box.`,
  someone: "Someone",
  editorLimit: (n: number) => `${n} ${plural(n, "person is", "people are")} editing this board. You can watch, and you can edit when someone leaves.`,
  watchingChip: "Watching",
  // Settings → Account (§2.1)
  nameOthersSee: "Name others see",
  nameOthersSeeNote: "Shown to people you share boards with, and to the people who share with you.",
  notSetYet: "Not set yet",
  change: "Change",
};

export type PresenceStrings = typeof en;

const sv: PresenceStrings = {
  peopleHere: "Personer på tavlan",
  more: (n) => `+${n}`,
  moreTitle: (n) => `${n} ${plural(n, "person", "personer")} till`,
  roleOwner: "Ägare",
  roleEditor: "Kan redigera",
  roleViewer: "Kan visa",
  goTo: "Gå till",
  noView: "Inte sedd på tavlan än",
  whereIsEveryone: "Var är alla",
  peopleWithAccess: "Personer med åtkomst",
  overviewHint: "Tryck på ett ställe för att gå dit.",
  close: "Stäng",
  isTyping: (name) => `${name} skriver…`,
  typingHere: (name) => `${name} skriver i den här rutan.`,
  someone: "Någon",
  editorLimit: (n) => `${n} ${plural(n, "person", "personer")} redigerar den här tavlan. Du kan titta, och du kan redigera när någon lämnar.`,
  watchingChip: "Tittar",
  nameOthersSee: "Namn som andra ser",
  nameOthersSeeNote: "Visas för dem du delar tavlor med och för dem som delar med dig.",
  notSetYet: "Inte valt än",
  change: "Ändra",
};

export const PRESENCE_STRINGS: Record<Lang, PresenceStrings> = { en, sv };

/** The presence texts in the app's language. */
export function usePresenceStrings(): PresenceStrings {
  return PRESENCE_STRINGS[useStrings().lang];
}
