// SPDX-License-Identifier: AGPL-3.0-or-later

import { useStrings, type Lang } from "../i18n";

/**
 * The texts of sharing (spec/collaboration.md §1, §3, §8), in English and
 * Swedish, chosen by the app's language (`useStrings`). Kept apart from
 * i18n.ts so the feature can be read (and removed) in one place. Wordings
 * the spec gives are used as they are.
 */

const plural = (n: number, one: string, many: string) => (n === 1 ? one : many);

const en = {
  share: "Share",
  shareTitle: (title: string) => `Share “${title}”`,
  shareFolderTitle: (name: string) => `Share folder “${name}”`,
  addPeople: "Add people",
  addPeoplePlaceholder: "Add people by email",
  folderAddNote: "Everyone you add can see everything in this folder.",
  canEdit: "Can edit",
  canView: "Can view",
  invite: "Invite",
  peopleWithAccess: "People with access",
  you: "You",
  owner: "Owner",
  youOwner: "You · Owner",
  invited: "Invited",
  resend: "Resend",
  cancelInvite: "Cancel invite",
  remove: "Remove",
  joinedWithLink: "Joined with the link",
  peopleCount: (n: number, max: number | null) => (max === null ? `${n} ${plural(n, "person", "people")}` : `${n} of ${max} people`),
  fromFolder: (name: string) => `From “${name}”`,
  generalAccess: "General access",
  restricted: "Restricted",
  restrictedHint: "Only people with access can open with the link",
  anyoneWithLink: "Anyone with the link",
  anyoneHint: "Anyone who is signed in can open it",
  linkMembersLose: (n: number) => `${n} ${plural(n, "person", "people")} who joined with the link will lose access.`,
  linkMembersViewOnly: (n: number) => `${n} ${plural(n, "person", "people")} who joined with the link can only view.`,
  confirm: "Continue",
  copyLink: "Copy link",
  linkCopied: "Link copied",
  resetLink: "Reset link",
  resetLinkText: "Links you've already shared will stop letting new people in. People who already joined keep access.",
  copyInvite: "Copy invite message",
  inviteCopied: "Invite message copied",
  inviteMessage: (email: string, url: string) => `I've shared a board with you on Altu Draw. Sign in with ${email} to open it: ${url}`,
  ownerPaused: "Sharing is paused because your Plus has ended. Subscribe to let people edit and join again.",
  subscribe: "Subscribe",
  paywallSharing: "Share boards and folders with Altu Draw Plus. People you invite join for free.",
  invalidEmail: "Enter a whole email address.",
  inviteRateLimited: "You've invited many people today. Try again tomorrow.",
  shareOffline: "You're offline. Connect to the internet to change sharing.",
  shareFailed: "That didn't work. Try again.",
  close: "Close",
  cancel: "Cancel",

  // ── The profile (§1.4 step 2, §2.1) ──
  profileTitle: "How should others see you?",
  displayName: "Display name",
  colour: "Colour",
  continue: "Continue",
  nameRequired: "Enter a name of 1 to 40 characters.",

  // ── Opening a link (§1.4) ──
  signInToOpen: "Sign in to open the board shared with you.",
  needAccessTitle: "You need access",
  needAccessText: "Ask the owner to share this board with you.",
  pausedTitle: "Sharing is paused",
  pausedText: "The owner's Altu Draw Plus has ended. You can open the board when they subscribe again.",
  fullTitle: "This board is full",
  fullText: (n: number) => `It already has ${n} people.`,
  disabledTitle: "Sharing isn't available on this service.",
  offlineTitle: "You're offline",
  offlineText: "Connect to the internet to open this board.",
  allBoards: "All boards",

  // ── On the board (§1.1, §2.9, §3.2, §8) ──
  viewerNotice: "You can view this board. Ask the owner if you need to edit it.",
  pausedNotice: "Sharing is paused: the owner's Plus has ended. You can still view this board.",
  setAsideLine: "Your latest changes are saved on this device only.",
  saveAsCopy: "Save as copy",
  duplicate: "Duplicate to my boards",
  duplicated: "Copied to your boards",
  viewOnlyChip: "View only",
  pausedChip: "Paused",
  liveSetFull: (n: number) => `This board has more than ${n} people. Live updates are on for the first ${n}; your changes still save.`,
  lostTitle: "You no longer have access to this board",
  lostText: "The owner removed you or stopped sharing it.",
  deletedTitle: "This board was deleted by its owner",
  copySuffix: (title: string) => `${title} (copy)`,
  ownerOnly: "Only the owner can do that.",

  // ── Shared with me (§1.9) ──
  sharedWithMe: "Shared with me",
  newShares: (n: number) => `${n} new`,
  lastOpened: "Last opened",
  dateShared: "Date shared",
  markNew: "New",
  markPaused: "Paused",
  markNotSaved: "Not saved",
  open: "Open",
  leave: "Leave",
  leaveConfirm: (title: string) => `Leave “${title}”? You'll lose access until someone shares it with you again.`,
  discard: "Discard",
  sharedEmpty: "Boards and folders people share with you appear here.",
  sharedBy: (name: string) => `Shared by ${name}`,
  someone: "Someone",
  theOwner: "the owner",
  editorDelete: (name: string, owner: string) => `“${name}” will be moved to ${owner}'s Recently deleted. Only ${owner} can restore it.`,
  moveIntoShared: (folder: string) => `People with access to “${folder}” will be able to see this.`,
  move: "Move",
  ownerDeleteShared: (n: number) => `${n} ${plural(n, "person", "people")} can see this. They lose access while it is in Recently deleted.`,
  sharedPeople: (n: number) => `Shared with ${n} ${plural(n, "person", "people")}`,
  sharedInFolder: "Shared through its folder",

  // ── Deleting the account (§8.4) ──
  deleteShared: "These boards and folders are shared and will be deleted for everyone, with everything in them:",
  people: (n: number) => `${n} ${plural(n, "person", "people")}`,
};

export type ShareStrings = typeof en;

const sv: ShareStrings = {
  share: "Dela",
  shareTitle: (title) => `Dela ”${title}”`,
  shareFolderTitle: (name) => `Dela mappen ”${name}”`,
  addPeople: "Lägg till personer",
  addPeoplePlaceholder: "Lägg till personer via e-post",
  folderAddNote: "Alla du lägger till kan se allt i den här mappen.",
  canEdit: "Kan redigera",
  canView: "Kan visa",
  invite: "Bjud in",
  peopleWithAccess: "Personer med åtkomst",
  you: "Du",
  owner: "Ägare",
  youOwner: "Du · Ägare",
  invited: "Inbjuden",
  resend: "Skicka igen",
  cancelInvite: "Avbryt inbjudan",
  remove: "Ta bort",
  joinedWithLink: "Gick med via länken",
  peopleCount: (n, max) => (max === null ? `${n} ${plural(n, "person", "personer")}` : `${n} av ${max} personer`),
  fromFolder: (name) => `Från ”${name}”`,
  generalAccess: "Allmän åtkomst",
  restricted: "Begränsad",
  restrictedHint: "Bara personer med åtkomst kan öppna med länken",
  anyoneWithLink: "Alla som har länken",
  anyoneHint: "Alla som är inloggade kan öppna den",
  linkMembersLose: (n) => `${n} ${plural(n, "person", "personer")} som gick med via länken förlorar åtkomst.`,
  linkMembersViewOnly: (n) => `${n} ${plural(n, "person", "personer")} som gick med via länken kan bara visa.`,
  confirm: "Fortsätt",
  copyLink: "Kopiera länk",
  linkCopied: "Länken har kopierats",
  resetLink: "Återställ länk",
  resetLinkText: "Länkar du redan har delat släpper inte in fler. De som redan gått med behåller åtkomsten.",
  copyInvite: "Kopiera inbjudan",
  inviteCopied: "Inbjudan har kopierats",
  inviteMessage: (email, url) => `Jag har delat en tavla med dig i Altu Draw. Logga in med ${email} för att öppna den: ${url}`,
  ownerPaused: "Delningen är pausad eftersom din Plus har upphört. Prenumerera för att låta andra redigera och gå med igen.",
  subscribe: "Prenumerera",
  paywallSharing: "Dela tavlor och mappar med Altu Draw Plus. De du bjuder in är med gratis.",
  invalidEmail: "Skriv en hel e-postadress.",
  inviteRateLimited: "Du har bjudit in många i dag. Försök igen i morgon.",
  shareOffline: "Du är offline. Anslut till internet för att ändra delningen.",
  shareFailed: "Det gick inte. Försök igen.",
  close: "Stäng",
  cancel: "Avbryt",

  profileTitle: "Hur ska andra se dig?",
  displayName: "Visningsnamn",
  colour: "Färg",
  continue: "Fortsätt",
  nameRequired: "Skriv ett namn på 1 till 40 tecken.",

  signInToOpen: "Logga in för att öppna tavlan som delats med dig.",
  needAccessTitle: "Du behöver behörighet",
  needAccessText: "Be ägaren att dela tavlan med dig.",
  pausedTitle: "Delningen är pausad",
  pausedText: "Ägarens Altu Draw Plus har upphört. Du kan öppna tavlan när de prenumererar igen.",
  fullTitle: "Tavlan är full",
  fullText: (n) => `Den har redan ${n} personer.`,
  disabledTitle: "Delning är inte tillgängligt på den här tjänsten.",
  offlineTitle: "Du är offline",
  offlineText: "Anslut till internet för att öppna tavlan.",
  allBoards: "Alla tavlor",

  viewerNotice: "Du kan titta på den här tavlan. Be ägaren om du behöver redigera den.",
  pausedNotice: "Delningen är pausad: ägarens Plus har upphört. Du kan fortfarande titta på tavlan.",
  setAsideLine: "Dina senaste ändringar är bara sparade på den här enheten.",
  saveAsCopy: "Spara som kopia",
  duplicate: "Duplicera till mina tavlor",
  duplicated: "Kopierad till dina tavlor",
  viewOnlyChip: "Bara visning",
  pausedChip: "Pausad",
  liveSetFull: (n) => `Tavlan har fler än ${n} personer. Liveuppdateringar visas för de första ${n}; dina ändringar sparas ändå.`,
  lostTitle: "Du har inte längre åtkomst till tavlan",
  lostText: "Ägaren tog bort dig eller slutade dela den.",
  deletedTitle: "Tavlan raderades av sin ägare",
  copySuffix: (title) => `${title} (kopia)`,
  ownerOnly: "Bara ägaren kan göra det.",

  sharedWithMe: "Delat med mig",
  newShares: (n) => `${n} nya`,
  lastOpened: "Senast öppnad",
  dateShared: "Datum delat",
  markNew: "Ny",
  markPaused: "Pausad",
  markNotSaved: "Inte sparad",
  open: "Öppna",
  leave: "Lämna",
  leaveConfirm: (title) => `Lämna ”${title}”? Du förlorar åtkomsten tills någon delar den med dig igen.`,
  discard: "Släng",
  sharedEmpty: "Tavlor och mappar som andra delar med dig visas här.",
  sharedBy: (name) => `Delad av ${name}`,
  someone: "Någon",
  theOwner: "ägaren",
  editorDelete: (name, owner) => `”${name}” flyttas till ${owner}s Nyligen raderade. Bara ${owner} kan återställa det.`,
  moveIntoShared: (folder) => `Personer med åtkomst till ”${folder}” kommer att kunna se det här.`,
  move: "Flytta",
  ownerDeleteShared: (n) => `${n} ${plural(n, "person", "personer")} kan se det här. De förlorar åtkomsten medan det ligger i Nyligen raderade.`,
  sharedPeople: (n) => `Delad med ${n} ${plural(n, "person", "personer")}`,
  sharedInFolder: "Delad via sin mapp",

  deleteShared: "De här tavlorna och mapparna är delade och raderas för alla, med allt innehåll:",
  people: (n) => `${n} ${plural(n, "person", "personer")}`,
};

export const SHARE_STRINGS: Record<Lang, ShareStrings> = { en, sv };

/** The sharing texts in the app's language. */
export function useShareStrings(): ShareStrings {
  return SHARE_STRINGS[useStrings().lang];
}

/** The number in the server's `board_full` detail ("It already has 30 people."), or null. */
export function fullCount(details: string | undefined): number | null {
  const match = /(\d+)/.exec(details ?? "");
  return match ? Number(match[1]) : null;
}
