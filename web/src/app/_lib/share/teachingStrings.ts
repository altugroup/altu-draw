// SPDX-License-Identifier: AGPL-3.0-or-later

import { useStrings, type Lang } from "../i18n";
import type { Reaction } from "../sync/teaching";

/**
 * The texts of the teaching tools and comment pins
 * (spec/collaboration.md §7.1–7.6.6), in English and Swedish, as the spec
 * gives them.
 */

const en = {
  // Follow, Bring everyone here (§7.1, §7.2)
  follow: "Follow",
  bringEveryone: "Bring everyone here",
  followingYou: (n: number) => `${n} following you`,
  following: (name: string) => `Following ${name}`,
  stop: "Stop",
  left: (name: string) => `${name} left`,
  everyoneFollows: "Everyone is following you",
  broughtHere: (name: string) => `${name} brought everyone here. Pan to look around on your own.`,
  // Laser (§7.3)
  laser: "Laser",
  // Reactions (§7.5)
  react: "React",
  reactions: { hand: "Raise hand", party: "Celebrate", question: "Question", thumbs: "Thumbs up" } as Record<Reaction, string>,
  reacted: (name: string, label: string) => `${name}: ${label}`,
  // Comments (§7.6.5, §7.6.6)
  comment: "Comment",
  composer: "Add a comment…",
  replyPlaceholder: "Reply…",
  post: "Post",
  reply: "Reply",
  cancel: "Cancel",
  resolve: "Resolve",
  reopen: "Reopen",
  edit: "Edit",
  save: "Save",
  delete: "Delete",
  deleteThread: "Delete thread",
  confirmDelete: "Delete this thread?",
  edited: "(edited)",
  former: "Former member",
  you: "You",
  replies: (n: number) => (n === 1 ? "1 reply" : `${n} replies`),
  showComments: "Show comments",
  showResolved: "Show resolved comments",
  tooLong: (n: number) => `${n} characters too long`,
  commentBy: (name: string) => `Comment by ${name}`,
  now: "now",
  minutes: (n: number) => `${n} min`,
  hours: (n: number) => `${n} h`,
  more: "More",
  close: "Close",
};

export type TeachingStrings = typeof en;

const sv: TeachingStrings = {
  follow: "Följ",
  bringEveryone: "Ta hit alla",
  followingYou: (n: number) => `${n} följer dig`,
  following: (name: string) => `Följer ${name}`,
  stop: "Sluta",
  left: (name: string) => `${name} lämnade`,
  everyoneFollows: "Alla följer dig",
  broughtHere: (name: string) => `${name} tog hit alla. Panorera för att se dig omkring på egen hand.`,
  laser: "Laserpekare",
  react: "Reagera",
  reactions: { hand: "Räck upp handen", party: "Fira", question: "Fråga", thumbs: "Tummen upp" },
  reacted: (name: string, label: string) => `${name}: ${label}`,
  comment: "Kommentar",
  composer: "Skriv en kommentar…",
  replyPlaceholder: "Svara…",
  post: "Publicera",
  reply: "Svara",
  cancel: "Avbryt",
  resolve: "Markera som löst",
  reopen: "Öppna igen",
  edit: "Redigera",
  save: "Spara",
  delete: "Radera",
  deleteThread: "Radera tråden",
  confirmDelete: "Radera tråden?",
  edited: "(redigerad)",
  former: "Tidigare medlem",
  you: "Du",
  replies: (n: number) => `${n} svar`,
  showComments: "Visa kommentarer",
  showResolved: "Visa lösta kommentarer",
  tooLong: (n: number) => `${n} tecken för långt`,
  commentBy: (name: string) => `Kommentar av ${name}`,
  now: "nu",
  minutes: (n: number) => `${n} min`,
  hours: (n: number) => `${n} h`,
  more: "Mer",
  close: "Stäng",
};

export const TEACHING_STRINGS: Record<Lang, TeachingStrings> = { en, sv };

export const REACTION_EMOJI: Record<Reaction, string> = { hand: "✋", party: "🎉", question: "❓", thumbs: "👍" };

export function useTeachingStrings(): TeachingStrings {
  return TEACHING_STRINGS[useStrings().lang];
}
