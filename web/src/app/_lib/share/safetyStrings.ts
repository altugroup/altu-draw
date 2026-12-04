// SPDX-License-Identifier: AGPL-3.0-or-later

import { useStrings, type Lang } from "../i18n";
import type { ReportReason } from "../store/supabase";

/**
 * The texts of reporting and blocking (spec/collaboration.md §13), in
 * English and Swedish, as the spec gives them.
 */

/** The reasons, in the order the sheet lists them (§13.1). */
export const REPORT_REASONS: ReportReason[] = ["spam", "harassment", "sexual", "violence", "illegal", "other"];

/** The longest details text (§13.1). */
export const REPORT_DETAILS_MAX = 1000;

const en = {
  reportBoard: "Report board…",
  reportComment: "Report comment…",
  reportUser: "Report user…",
  blockUser: "Block user",
  titleBoard: "Report board",
  titleComment: "Report comment",
  titleUser: (name: string) => `Report ${name}`,
  reasons: {
    harassment: "Harassment or hate",
    illegal: "Illegal content",
    other: "Something else",
    sexual: "Sexual content",
    spam: "Spam",
    violence: "Violence or threats",
  } as Record<ReportReason, string>,
  reason: "Reason",
  details: "Details (optional)",
  send: "Send",
  cancel: "Cancel",
  sent: "Thanks. We review reports within 24 hours and may remove content or accounts.",
  done: "Done",
  alsoBlock: (name: string) => `Also block ${name}`,
  offline: "You're offline — Connect to the internet to send the report.",
  rateLimited: "You've sent many reports today. Try again tomorrow.",
  failed: "The report couldn't be sent.",
  blockTitle: (name: string) => `Block ${name}?`,
  blockText: "You won't get their invitations, boards they own leave your Shared with me, and they are removed from boards you own. They aren't told.",
  block: "Block",
  blocked: (name: string) => `${name} is blocked`,
  blockFailed: "Couldn't block. Check your connection and try again.",
  listFailed: "Couldn't update the list. Check your connection and try again.",
  blockedUsers: "Blocked users",
  unblock: "Unblock",
  noneBlocked: "You haven't blocked anyone.",
  former: "Former member",
};

export type SafetyStrings = typeof en;

const sv: SafetyStrings = {
  reportBoard: "Rapportera tavlan…",
  reportComment: "Rapportera kommentaren…",
  reportUser: "Rapportera användaren…",
  blockUser: "Blockera användaren",
  titleBoard: "Rapportera tavlan",
  titleComment: "Rapportera kommentaren",
  titleUser: (name: string) => `Rapportera ${name}`,
  reasons: {
    harassment: "Trakasserier eller hat",
    illegal: "Olagligt innehåll",
    other: "Något annat",
    sexual: "Sexuellt innehåll",
    spam: "Skräppost",
    violence: "Våld eller hot",
  },
  reason: "Anledning",
  details: "Detaljer (frivilligt)",
  send: "Skicka",
  cancel: "Avbryt",
  sent: "Tack. Vi går igenom anmälningar inom 24 timmar och kan ta bort innehåll eller konton.",
  done: "Klar",
  alsoBlock: (name: string) => `Blockera även ${name}`,
  offline: "Du är offline — Anslut till internet för att skicka anmälan.",
  rateLimited: "Du har skickat många anmälningar i dag. Försök igen i morgon.",
  failed: "Anmälan kunde inte skickas.",
  blockTitle: (name: string) => `Blockera ${name}?`,
  blockText: "Du får inte deras inbjudningar, tavlor som de äger försvinner från Delat med mig och de tas bort från tavlor som du äger. De meddelas inte.",
  block: "Blockera",
  blocked: (name: string) => `${name} är blockerad`,
  blockFailed: "Det gick inte att blockera. Kontrollera anslutningen och försök igen.",
  listFailed: "Det gick inte att uppdatera listan. Kontrollera anslutningen och försök igen.",
  blockedUsers: "Blockerade användare",
  unblock: "Avblockera",
  noneBlocked: "Du har inte blockerat någon.",
  former: "Tidigare medlem",
};

export const SAFETY_STRINGS: Record<Lang, SafetyStrings> = { en, sv };

export function useSafetyStrings(): SafetyStrings {
  return SAFETY_STRINGS[useStrings().lang];
}
