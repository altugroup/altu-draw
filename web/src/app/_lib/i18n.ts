// SPDX-License-Identifier: AGPL-3.0-or-later

import { useSyncExternalStore } from "react";

/**
 * The texts of Settings, the paywall, account deletion, the Trash, the
 * sign-in terms line and the board's math pills, in English and Swedish.
 *
 * The app is in English today. Swedish is complete for these screens and is
 * switched on per browser with the `altu-draw.lang` setting (`"sv"`), or by
 * opening any page with `?lang=sv` once; there is no visible switch until
 * the rest of the app is translated.
 *
 * The texts marked "checklist §H" are fixed legal wordings: change them only
 * together with the legal documents.
 */

export type Lang = "en" | "sv";

export const LANG_KEY = "altu-draw.lang";

/** A sentence with links in it: plain parts and `{ link, text }` parts. */
export type Rich = readonly (string | { link: "terms" | "privacy"; text: string })[];
const rich = (...parts: Rich): Rich => parts;

const en = {
  // ── Sign-in (checklist §H1) ──────────────────────────────────────────
  signInTerms: rich(
    "By continuing you accept the ",
    { link: "terms", text: "Terms of Service" },
    " and confirm you have read the ",
    { link: "privacy", text: "Privacy Policy" },
    ". You must be 13 or older, or have a parent's or guardian's permission."),

  // ── Sign in with Apple / Google (shown only when configured) ─────────
  // The two titles are the providers' own wordings (their branding rules).
  signInApple: "Sign in with Apple",
  signInGoogle: "Sign in with Google",
  continueApple: "Continue with Apple",
  signInOr: "or",
  // One line under the buttons: a relay address is another account.
  signInRelayNote: "If you choose Hide My Email with Apple, you get a separate account from the one with your own email address.",
  signInFailed: (provider: string) => `Signing in with ${provider} didn't work. Try again, or use an emailed code.`,
  signInOtherAccount: "That was a different account from the one signed in here. Nothing was changed.",

  // ── The sign-in page (spec §17.1) ────────────────────────────────────
  signInHeadline: "Your infinite notebook for lectures and problem sets",
  signInBenefits: ["Write by hand on lecture slides and PDFs", "Keeps working offline", "The same boards on your iPad and in the browser"],
  signInTitle: "Sign in",
  signInLead: "New here? Signing in creates your free account.",
  // The words of spec §17.1: keep them as they are.
  signInSessionEnded: "You were signed out. Sign in again to carry on — what you drew on this device is still here.",
  signInEmail: "Email",
  signInEmailPlaceholder: "you@example.com",
  signInCodeTitle: "Enter the code",
  /** Before and after the address, which is set in bold. */
  signInCodeSent: ["We sent a 6-digit code to ", ". It works for 15 minutes."],
  signInSpamHint: "Can't find it? Check your spam folder.",
  signInSubmit: "Sign in",
  signInSubmitting: "Signing in…",
  signInResend: "Send a new code",
  signInResendIn: (seconds: number) => `Send a new code in ${seconds} s`,
  signInResent: "We sent a new code.",
  signInOtherEmail: "Use another email",
  signInTrustFree: "Free to start",
  signInTrustChalmers: "Made at Chalmers in Gothenburg",
  signInTrustEu: "Stored in the EU. No ads, no tracking.",
  signInOpenSource: "Altu Draw is open source.",

  // ── Settings ─────────────────────────────────────────────────────────
  settings: "Settings",
  close: "Close",
  cancel: "Cancel",
  back: "Back",
  account: "Account",
  signedInAs: "Signed in as",
  changeEmail: "Change email",
  newEmail: "New email address",
  sendCode: "Email me a code",
  sending: "Sending…",
  code: "Code",
  changeEmailCodeSent: (email: string) => `We sent a 6-digit code to ${email}. Enter it to confirm the new address.`,
  confirm: "Confirm",
  emailChanged: "Your email address was changed.",
  signInMethods: "Sign-in methods",
  methodEmail: "Email code",
  methodApple: "Apple",
  methodGoogle: "Google",
  relayNote: "This is a private relay address from Apple (Hide My Email). Email from us reaches you through it.",
  changeEmailRelay:
    "Your account's address is a private relay address from Apple. If you change it to an address of your own, you can also sign in with a code emailed there. Sign in with Apple keeps working.",
  changeEmailProvider: (providers: string) => `Sign in with ${providers} keeps working after the change. Codes and receipts go to the new address.`,
  deleteAccount: "Delete account",
  export: "Export",
  exportText:
    "Download everything in your account as one zip file: every board in Altu Draw's open format (.acb) and as JSON, your folders, your stickers and all pictures. Export works on every plan.",
  exportButton: "Export everything",
  exportWorking: (done: number, total: number) => `Exporting… ${done} of ${total}`,
  exportDone: "The export was saved.",
  exportFailed: "The export could not be finished. Check your connection and try again.",
  imports: "Imports",
  pageLayout: "Page layout",
  pageLayoutHorizontal: "Horizontal",
  pageLayoutVertical: "Vertical",
  pageLayoutNote:
    "How the pages of an imported PDF are placed: side by side, up to 4 in a row, or in one column, top to bottom. Kept on this device.",
  // ── Colours (spec §9.3): Settings, and the toolbar's palette ─────────
  colours: "Colours",
  coloursNote: "Your toolbar colours and My colours follow your account to every device.",
  coloursReset: "Reset colours to defaults",
  coloursResetDone: "The toolbar has its six colours again, and My colours is empty.",
  myColours: "My colours",
  addColour: "Add a colour",
  paletteHint: "Hold a colour and drag it onto the toolbar.",
  editColour: "Edit colour",
  colourHex: "Hex",
  colourHue: "Hue",
  colourSaturation: "Saturation",
  colourLightness: "Lightness",
  colourAdd: "Add",
  colourSave: "Save",
  colourDelete: "Delete",
  colourCancel: "Cancel",
  removeQuickColour: "Remove from toolbar",
  lastQuickColour: "The toolbar keeps at least one colour.",
  subscription: "Subscription",
  about: "About",
  sourceCode: "Source code",
  terms: "Terms",
  privacy: "Privacy",
  cookies: "Cookies",
  support: "Support",

  // ── Settings → Subscription (checklist §H3) ──────────────────────────
  manageSubscription: "Manage subscription",
  withdrawFromContract: "Withdraw from contract",
  helperApple: "You bought this through Apple. Apple handles cancellations and refunds.",
  helperLink: "You bought this through Link (Stripe). Link handles cancellations and refunds.",
  withdrawHere: "Withdraw from contract here",
  confirmWithdrawal: "Confirm withdrawal",
  withdrawExplain: (email: string, plan: string, deadline: string) =>
    `You are withdrawing from your contract for ${plan}, bought with the account ${email}. You can withdraw until ${deadline}. Your subscription ends at once and you get a receipt by email.`,
  withdrawTooLate: "The 14-day withdrawal period for this purchase has passed. You can still cancel the subscription under Manage subscription.",
  withdrawDone: "We received your withdrawal. A receipt is on its way to your email.",
  manageInAppStore: "Manage in the App Store",
  appleReportProblem: "Request a refund from Apple",
  planFree: "Free",
  planMonthly: "Altu Draw Plus, monthly",
  planYearly: "Altu Draw Plus, yearly",
  planManual: "Altu Draw Plus",
  plan: "Plan",
  seller: "Seller",
  sellerApple: "Apple",
  sellerLink: "Link (Stripe)",
  sellerAltu: "Altu Group AB",
  sellerManual: "Granted by the service",
  renews: "Renews",
  ends: "Ends",
  statusGrace: "Payment failed. Update your payment method to keep your subscription.",
  statusRetry: "Payment failed. Your subscription is paused until the payment goes through.",
  statusEnded: (max: number) =>
    `Your subscription has ended. All your boards are still here to open, export and delete. You can keep editing the ${max} you edited most recently.`,
  statusEndedNoLimit: "Your subscription has ended. All your boards are still here to open, edit, export and delete.",
  freeUsage: (used: number, max: number) => `${used} of ${max} boards used on the free plan.`,
  upgrade: "See Altu Draw Plus",
  notAvailable: "This isn't available here right now. Try again later.",

  // ── Paywall (checklist §H2) ──────────────────────────────────────────
  paywallTitle: "Altu Draw Plus",
  paywallLimit: (max: number) =>
    `On the free plan you can edit up to ${max} boards. You can always open, export and delete all your boards. With Plus you can make as many boards as you like and edit all of them.`,
  // Only shown when the server has refused a picture, which it does only where a picture limit is set.
  paywallBytes: "The free plan's space for pictures is full. Everything you have stays yours to open, export and delete. With Plus you can add more.",
  // Must be reworded before any byte cap is applied to Plus ("Unlimited" would no longer be true).
  paywallIntro: "Unlimited boards on every device you sign in on.",
  // Shown before the purchase, whatever opened the paywall (legal review 2026-12).
  paywallAfterCancel: (max: number) =>
    `If you cancel, nothing is deleted. You keep editing your ${max} most recently edited boards; the rest become read-only (you can still open, export and delete them). While you have more than ${max} boards, you can't add new ones.`,
  yearly: "Yearly",
  monthly: "Monthly",
  yearlyPrice: "349 kr per year (about 29 kr/month)",
  monthlyPrice: "49 kr per month",
  trialNote: "7 days free, then 349 kr per year.",
  trialButton: "Start 7-day free trial – then 349 kr/year",
  yearlyButton: "Subscribe – 349 kr/year",
  monthlyButton: "Subscribe – 49 kr/month",
  underButton: "Renews automatically until you cancel. Cancel anytime in Settings → Subscription. Price incl. VAT.",
  immediateStart: "I want my subscription to start right away. If I withdraw within 14 days, I pay for the days I've used.",
  notNow: "Not now",
  paywallLegal: rich("See the ", { link: "terms", text: "Terms of Service" }, " and the ", { link: "privacy", text: "Privacy Policy" }, "."),
  opening: "Opening checkout…",
  alreadySubscribed: "You already have Altu Draw Plus.",

  // ── Read-only boards on the free plan (legal review 2026-12) ─────────
  readOnlyBanner:
    "This board is read-only on the free plan. Subscribe to Plus to edit it again, or delete boards to get within the free limit.",
  readOnlyUnsynced:
    "This board is read-only on the free plan, so changes you make here are saved on this device only. Export the board to keep them, or subscribe to Plus to sync them. They are lost if you sign out.",
  // Sign-out while the device holds changes the account does not have (legal review 2026-12).
  signOutUnsaved: "You have changes on this device that haven't been saved to your account. If you sign out, they're lost. Export first?",
  signOutExport: "Export",
  signOutAnyway: "Sign out anyway",
  // Old on-device boards the server refused at the free plan's limit.
  legacyNotImported: (count: number, max: number) =>
    `${count} ${count === 1 ? "board wasn't" : "boards weren't"} imported because the free plan allows ${max}. They are still in this browser; subscribe to Plus to import them.`,
  readOnlySubscribe: "Subscribe",
  readOnlyExport: "Export",
  readOnlyBadge: "Read-only",
  readOnlyNoRename: "A read-only board can't be renamed.",

  // ── Delete account (checklist §H4) ───────────────────────────────────
  deleteTitle: "Delete your account?",
  deleteText:
    "This erases your account and all your notes, images and stickers from our server. It can't be undone. Export first if you want to keep anything.",
  deleteApple:
    "You have an App Store subscription: deleting your account does not stop Apple's billing — cancel it in your Apple subscriptions first.",
  deleteExportFirst: "Export first",
  deleteCodeStep: (email: string) => `To confirm it's you, we sent a 6-digit code to ${email}. Enter it to delete your account.`,
  // An account that uses Sign in with Apple confirms with Apple, which also lets the server end the sign-in at Apple.
  deleteAppleStep:
    "To confirm it's you, sign in with Apple once more. We then also ask Apple to end Sign in with Apple for Altu Draw on your Apple Account.",
  deleteAppleReady: "Confirmed with Apple. Press Delete my account to finish.",
  deleteAppleManual:
    "This account uses Sign in with Apple. After deleting it, you can remove Altu Draw under Sign in with Apple in your Apple Account settings.",
  // Apple out of reach while deleting: try once more, then the person may delete anyway (the account never gets stuck).
  deleteAppleRetry: "Apple couldn't be reached, so nothing was deleted. Press Delete my account to try again.",
  deleteAppleUnreachable:
    "Apple still can't be reached, so we can't end Sign in with Apple for Altu Draw right now. You can delete your account anyway: afterwards, remove Altu Draw under Sign in with Apple in your Apple Account settings.",
  deleteAnyway: "Delete anyway",
  deleteConfirm: "Delete my account",
  deleting: "Deleting…",
  wrongCode: "That code is wrong or has expired. Check it, or ask for a new one.",
  tooMany: "Too many tries. Wait a minute and try again.",
  offline: "No connection. This needs the internet.",

  // ── Board background (spec §13, §14.4) ───────────────────────────────
  background: "Background",
  backgroundBack: "Back to more tools",
  backgroundPaper: "Paper",
  backgroundBlank: "Blank",
  backgroundSquare: "Squares",
  backgroundDot: "Dots",
  backgroundLined: "Lined",
  backgroundGraph: "Graph",
  backgroundIsometric: "Isometric",
  backgroundColour: "Colour",
  backgroundBlack: "Black",
  backgroundNavy: "Navy",
  backgroundWhite: "White",
  backgroundCream: "Cream",
  backgroundCustom: "Custom colour",
  backgroundHex: "Hex colour",
  backgroundSpacing: "Spacing",
  backgroundSmall: "Small",
  backgroundMedium: "Medium",
  backgroundLarge: "Large",
  backgroundLines: "Lines",
  backgroundFaint: "Faint",
  backgroundNormal: "Normal",
  backgroundStrong: "Strong",
  backgroundMajor: "Major lines",
  backgroundMargin: "Margin line",
  backgroundNote: "Saved with this board. New boards start with the last background you chose.",

  // ── Trash ────────────────────────────────────────────────────────────
  trash: "Recently deleted",
  trashEmpty: "Nothing here. Deleted boards and folders stay for 30 days.",
  trashIntro: "Deleted boards and folders stay here for 30 days and are then deleted for good.",
  restore: "Restore",
  deleteNow: "Delete now",
  emptyTrash: "Empty Trash",
  emptyTrashConfirm: "Everything in Recently deleted is deleted for good, on all your devices. This can't be undone.",
  deleteNowConfirm: (name: string) => `“${name}” is deleted for good, on all your devices. This can't be undone.`,
  daysLeft: (days: number) => (days <= 1 ? "Deleted for good within a day" : `Deleted for good in ${days} days`),
  toTrashCanvas: "The board moves to Recently deleted on all your devices and is deleted for good after 30 days.",
  toTrashFolder: (inside: number) =>
    inside > 0
      ? `The folder and the ${inside} ${inside === 1 ? "item" : "items"} in it move to Recently deleted on all your devices and are deleted for good after 30 days.`
      : "The folder moves to Recently deleted on all your devices and is deleted for good after 30 days.",

  // ── Library: selecting several (spec §17.2) ──────────────────────────
  select: "Select",
  selectedCount: (n: number) => `${n} selected`,
  selectAll: "Select all",
  deselectAll: "Deselect all",
  done: "Done",
  moveTo: "Move to…",
  deleteAction: "Delete",
  undo: "Undo",
  items: (n: number) => `${n} ${n === 1 ? "item" : "items"}`,
  moveItemsTitle: (n: number) => `Move ${n} ${n === 1 ? "item" : "items"}`,
  moveTopLevel: "Boards (top level)",
  moveNewFolder: "New folder…",
  newFolderName: "New folder",
  deleteItemsTitle: (n: number) => `Move ${n} ${n === 1 ? "item" : "items"} to Recently deleted?`,
  deleteItemsText:
    "They move to Recently deleted on all your devices, with everything in them, and are deleted for good after 30 days.",
  movedToTrash: (n: number) => `${n} ${n === 1 ? "item" : "items"} moved to Recently deleted`,
  dropRefused: "A folder can't go into itself.",

  // ── Library, its item menu and the account panel (spec §14.6, §17.2) ─
  boards: "Boards",
  folders: "Folders",
  newBoard: "New board",
  untitledBoard: "Untitled board",
  noBoardsYet: "No boards yet.",
  folderEmpty: "This folder is empty.",
  moreActions: "More actions",
  rename: "Rename",
  name: "Name",
  moveOneTitle: (name: string) => `Move “${name}”`,
  deleteOneTitle: (name: string) => `Delete “${name}”?`,
  yourAccount: "your account",
  saveSaved: "All changes saved to your account.",
  saveOffline: (n: number) =>
    `Offline. ${n} ${n === 1 ? "change is" : "changes are"} kept on this device and sent when you reconnect.`,
  saveWaiting: (n: number) => `Saving ${n} ${n === 1 ? "change" : "changes"}…`,
  saveFailed: (n: number) => `${n} ${n === 1 ? "change" : "changes"} could not be saved to your account.`,
  accountHint:
    "Your boards are saved to your account and open on every device you sign in on. This device keeps a copy, so you can keep working offline.",
  signOutAsk: "Sign out…",
  signOutWarning: "Signing out removes this device's copy of your boards.",
  signOut: "Sign out",
  clearBoardAsk: "Clear the whole board?",
  clearBoard: "Clear",

  // ── Board: Convert to math and Autocomplete (spec §9.7) ──────────────
  mathConvert: "Convert to math",
  mathConvertHint: "Turn the selected handwriting into a LaTeX formula",
  mathLoading: (percent: number) => `Loading math model… ${percent}%`,
  mathReading: "Reading…",
  mathNoticeFailed: "Couldn't load math recognition. Check your connection and try again.",
  mathNoticeEmpty: "No math found in the selection.",
  mathNoticeChanged: "The handwriting changed while it was being read, so it was not converted.",
  autocomplete: "Autocomplete",
  autocompleteHint: "Complete this formula: calculate, simplify or solve it",
  autocompleteCalculating: "Calculating…",
  autocompleteCalculate: "Calculate",
  autocompleteDecimal: "Decimal",
  autocompleteSimplify: "Simplify",
  autocompleteExpand: "Expand",
  autocompleteFactor: "Factor",
  autocompleteSolve: "Solve",
  /** Followed by the variable, typeset: "Solve for x". */
  autocompleteSolveFor: "Solve for",
  autocompleteNoticeChanged: "The formula changed, so nothing was added.",
  autocompleteNoticeFailed: "Couldn't load the math engine. Check your connection and try again.",
  autocompleteNoticeNothing: "There's nothing to calculate in this formula.",
  autocompleteNoticeUnreadable: "This formula couldn't be read as math.",
};

export type Strings = typeof en;

const sv: Strings = {
  signInTerms: rich(
    "Genom att fortsätta godkänner du ",
    { link: "terms", text: "användarvillkoren" },
    " och bekräftar att du har läst ",
    { link: "privacy", text: "integritetspolicyn" },
    ". Du måste vara minst 13 år eller ha tillåtelse av en förälder eller vårdnadshavare."),

  signInApple: "Logga in med Apple",
  signInGoogle: "Logga in med Google",
  continueApple: "Fortsätt med Apple",
  signInOr: "eller",
  signInRelayNote: "Väljer du Dölj min e-postadress hos Apple får du ett annat konto än det med din egen e-postadress.",
  signInFailed: (provider: string) => `Det gick inte att logga in med ${provider}. Försök igen eller använd en kod via e-post.`,
  signInOtherAccount: "Det var ett annat konto än det som är inloggat här. Ingenting har ändrats.",

  signInHeadline: "Din oändliga anteckningsbok för föreläsningar och övningsuppgifter",
  signInBenefits: ["Skriv för hand på föreläsningsbilder och PDF:er", "Fungerar även offline", "Samma tavlor på din iPad och i webbläsaren"],
  signInTitle: "Logga in",
  signInLead: "Ny här? Ditt konto skapas gratis när du loggar in.",
  signInSessionEnded: "Du har loggats ut. Logga in igen för att fortsätta – det du har ritat på den här enheten finns kvar.",
  signInEmail: "E-post",
  signInEmailPlaceholder: "du@exempel.se",
  signInCodeTitle: "Ange koden",
  signInCodeSent: ["Vi har skickat en sexsiffrig kod till ", ". Den gäller i 15 minuter."],
  signInSpamHint: "Hittar du den inte? Titta i skräpposten.",
  signInSubmit: "Logga in",
  signInSubmitting: "Loggar in…",
  signInResend: "Skicka en ny kod",
  signInResendIn: (seconds: number) => `Skicka en ny kod om ${seconds} s`,
  signInResent: "Vi har skickat en ny kod.",
  signInOtherEmail: "Använd en annan e-postadress",
  signInTrustFree: "Gratis att börja",
  signInTrustChalmers: "Gjord på Chalmers i Göteborg",
  signInTrustEu: "Lagras i EU. Ingen reklam, ingen spårning.",
  signInOpenSource: "Altu Draw har öppen källkod.",

  settings: "Inställningar",
  close: "Stäng",
  cancel: "Avbryt",
  back: "Tillbaka",
  account: "Konto",
  signedInAs: "Inloggad som",
  changeEmail: "Byt e-postadress",
  newEmail: "Ny e-postadress",
  sendCode: "Mejla mig en kod",
  sending: "Skickar…",
  code: "Kod",
  changeEmailCodeSent: (email: string) => `Vi har skickat en sexsiffrig kod till ${email}. Ange den för att bekräfta den nya adressen.`,
  confirm: "Bekräfta",
  emailChanged: "Din e-postadress har ändrats.",
  signInMethods: "Inloggningssätt",
  methodEmail: "Kod via e-post",
  methodApple: "Apple",
  methodGoogle: "Google",
  relayNote: "Det här är en privat vidarebefordringsadress från Apple (Dölj min e-postadress). E-post från oss når dig via den.",
  changeEmailRelay:
    "Kontots adress är en privat vidarebefordringsadress från Apple. Om du byter till en egen adress kan du också logga in med en kod som mejlas dit. Logga in med Apple fungerar som förut.",
  changeEmailProvider: (providers: string) => `Logga in med ${providers} fungerar som förut efter bytet. Koder och kvitton skickas till den nya adressen.`,
  deleteAccount: "Radera konto",
  export: "Exportera",
  exportText:
    "Ladda ner allt i ditt konto som en zip-fil: varje tavla i Altu Draws öppna format (.acb) och som JSON, dina mappar, dina stickers och alla bilder. Export fungerar oavsett abonnemang.",
  exportButton: "Exportera allt",
  exportWorking: (done: number, total: number) => `Exporterar… ${done} av ${total}`,
  exportDone: "Exporten har sparats.",
  exportFailed: "Exporten kunde inte slutföras. Kontrollera anslutningen och försök igen.",
  imports: "Import",
  pageLayout: "Sidlayout",
  pageLayoutHorizontal: "Horisontell",
  pageLayoutVertical: "Vertikal",
  pageLayoutNote:
    "Hur sidorna i en importerad PDF placeras: sida vid sida, upp till 4 i rad, eller i en kolumn uppifrån och ned. Sparas på den här enheten.",
  colours: "Färger",
  coloursNote: "Dina färger i verktygsfältet och Mina färger följer ditt konto till alla enheter.",
  coloursReset: "Återställ färgerna",
  coloursResetDone: "Verktygsfältet har sina sex färger igen, och Mina färger är tomt.",
  myColours: "Mina färger",
  addColour: "Lägg till en färg",
  paletteHint: "Håll på en färg och dra den till verktygsfältet.",
  editColour: "Ändra färg",
  colourHex: "Hex",
  colourHue: "Nyans",
  colourSaturation: "Mättnad",
  colourLightness: "Ljushet",
  colourAdd: "Lägg till",
  colourSave: "Spara",
  colourDelete: "Ta bort",
  colourCancel: "Avbryt",
  removeQuickColour: "Ta bort från verktygsfältet",
  lastQuickColour: "Verktygsfältet behåller minst en färg.",
  subscription: "Prenumeration",
  about: "Om",
  sourceCode: "Källkod",
  terms: "Villkor",
  privacy: "Integritet",
  cookies: "Cookies",
  support: "Support",

  manageSubscription: "Hantera prenumeration",
  withdrawFromContract: "Ångra avtalet",
  helperApple: "Du köpte via Apple. Apple hanterar uppsägning och återbetalning.",
  helperLink: "Du köpte via Link (Stripe). Link hanterar uppsägning och återbetalning.",
  withdrawHere: "Ångra avtalet här",
  confirmWithdrawal: "Bekräfta att jag ångrar avtalet",
  withdrawExplain: (email: string, plan: string, deadline: string) =>
    `Du ångrar ditt avtal om ${plan}, köpt med kontot ${email}. Du kan ångra dig till och med ${deadline}. Prenumerationen avslutas direkt och du får ett kvitto via e-post.`,
  withdrawTooLate: "Ångerfristen på 14 dagar för det här köpet har gått ut. Du kan fortfarande säga upp prenumerationen under Hantera prenumeration.",
  withdrawDone: "Vi har tagit emot att du ångrar avtalet. Ett kvitto är på väg till din e-post.",
  manageInAppStore: "Hantera i App Store",
  appleReportProblem: "Begär återbetalning från Apple",
  planFree: "Gratis",
  planMonthly: "Altu Draw Plus, månadsvis",
  planYearly: "Altu Draw Plus, årsvis",
  planManual: "Altu Draw Plus",
  plan: "Abonnemang",
  seller: "Säljare",
  sellerApple: "Apple",
  sellerLink: "Link (Stripe)",
  sellerAltu: "Altu Group AB",
  sellerManual: "Tilldelat av tjänsten",
  renews: "Förnyas",
  ends: "Upphör",
  statusGrace: "Betalningen misslyckades. Uppdatera ditt betalsätt för att behålla prenumerationen.",
  statusRetry: "Betalningen misslyckades. Prenumerationen är pausad tills betalningen går igenom.",
  statusEnded: (max: number) =>
    `Din prenumeration har upphört. Alla dina tavlor finns kvar att öppna, exportera och radera. De ${max} du senast redigerade kan du fortsätta redigera.`,
  statusEndedNoLimit: "Din prenumeration har upphört. Alla dina tavlor finns kvar att öppna, redigera, exportera och radera.",
  freeUsage: (used: number, max: number) => `${used} av ${max} tavlor använda i gratisplanen.`,
  upgrade: "Se Altu Draw Plus",
  notAvailable: "Det här är inte tillgängligt just nu. Försök igen senare.",

  paywallTitle: "Altu Draw Plus",
  paywallLimit: (max: number) =>
    `I gratisplanen kan du redigera upp till ${max} tavlor. Du kan alltid öppna, exportera och radera alla dina tavlor. Med Plus kan du skapa hur många tavlor du vill och redigera alla.`,
  paywallBytes: "Gratisplanens utrymme för bilder är fullt. Allt du har är fortfarande ditt att öppna, exportera och radera. Med Plus kan du lägga till fler.",
  paywallIntro: "Obegränsat antal tavlor på alla enheter du loggar in på.",
  paywallAfterCancel: (max: number) =>
    `Om du säger upp raderas ingenting. Du kan fortsätta redigera dina ${max} senast redigerade tavlor; resten blir skrivskyddade (du kan fortfarande öppna, exportera och radera dem). Så länge du har fler än ${max} tavlor kan du inte lägga till nya.`,
  yearly: "Årsvis",
  monthly: "Månadsvis",
  yearlyPrice: "349 kr per år (cirka 29 kr/mån)",
  monthlyPrice: "49 kr per månad",
  trialNote: "7 dagar gratis, sedan 349 kr per år.",
  trialButton: "Starta 7 dagars gratis provperiod – sedan 349 kr/år",
  yearlyButton: "Prenumerera – 349 kr/år",
  monthlyButton: "Prenumerera – 49 kr/mån",
  underButton: "Förnyas automatiskt tills du säger upp. Säg upp när som helst under Inställningar → Prenumeration. Pris inkl. moms.",
  immediateStart: "Jag vill att prenumerationen börjar direkt. Om jag ångrar mig inom 14 dagar betalar jag för de dagar jag har använt.",
  notNow: "Inte nu",
  paywallLegal: rich("Se ", { link: "terms", text: "användarvillkoren" }, " och ", { link: "privacy", text: "integritetspolicyn" }, "."),
  opening: "Öppnar kassan…",
  alreadySubscribed: "Du har redan Altu Draw Plus.",

  readOnlyBanner:
    "Tavlan är skrivskyddad i gratisplanen. Prenumerera på Plus för att redigera den igen, eller radera tavlor så att du är inom gratisgränsen.",
  readOnlyUnsynced:
    "Tavlan är skrivskyddad i gratisplanen, så ändringar du gör här sparas bara på den här enheten. Exportera tavlan för att behålla dem, eller prenumerera på Plus för att synka dem. De försvinner om du loggar ut.",
  signOutUnsaved: "Du har ändringar på den här enheten som inte sparats i ditt konto. Om du loggar ut försvinner de. Exportera först?",
  signOutExport: "Exportera",
  signOutAnyway: "Logga ut ändå",
  legacyNotImported: (count: number, max: number) =>
    `${count} ${count === 1 ? "tavla" : "tavlor"} importerades inte eftersom gratisplanen tillåter ${max}. De finns kvar i den här webbläsaren; prenumerera på Plus för att importera dem.`,
  readOnlySubscribe: "Prenumerera",
  readOnlyExport: "Exportera",
  readOnlyBadge: "Skrivskyddad",
  readOnlyNoRename: "En skrivskyddad tavla kan inte byta namn.",

  deleteTitle: "Radera ditt konto?",
  deleteText:
    "Kontot och alla dina anteckningar, bilder och stickers raderas från vår server. Det går inte att ångra. Exportera först om du vill spara något.",
  deleteApple:
    "Du har en prenumeration via App Store: att radera kontot stoppar inte Apples debitering – säg upp den bland dina Apple-prenumerationer först.",
  deleteExportFirst: "Exportera först",
  deleteCodeStep: (email: string) => `För att bekräfta att det är du har vi skickat en sexsiffrig kod till ${email}. Ange den för att radera ditt konto.`,
  deleteAppleStep:
    "Bekräfta att det är du genom att logga in med Apple en gång till. Vi ber då också Apple att avsluta Logga in med Apple för Altu Draw på ditt Apple-konto.",
  deleteAppleReady: "Bekräftat med Apple. Tryck på Radera mitt konto för att slutföra.",
  deleteAppleManual:
    "Det här kontot använder Logga in med Apple. När du har raderat det kan du ta bort Altu Draw under Logga in med Apple i inställningarna för ditt Apple-konto.",
  deleteAppleRetry: "Det gick inte att nå Apple, så ingenting har raderats. Tryck på Radera mitt konto för att försöka igen.",
  deleteAppleUnreachable:
    "Det går fortfarande inte att nå Apple, så vi kan inte avsluta Logga in med Apple för Altu Draw just nu. Du kan radera kontot ändå: ta sedan bort Altu Draw under Logga in med Apple i inställningarna för ditt Apple-konto.",
  deleteAnyway: "Radera ändå",
  deleteConfirm: "Radera mitt konto",
  deleting: "Raderar…",
  wrongCode: "Koden är fel eller har gått ut. Kontrollera den eller be om en ny.",
  tooMany: "För många försök. Vänta en minut och försök igen.",
  offline: "Ingen anslutning. Det här kräver internet.",

  background: "Bakgrund",
  backgroundBack: "Tillbaka till fler verktyg",
  backgroundPaper: "Papper",
  backgroundBlank: "Tomt",
  backgroundSquare: "Rutor",
  backgroundDot: "Prickar",
  backgroundLined: "Linjerat",
  backgroundGraph: "Millimeter",
  backgroundIsometric: "Isometriskt",
  backgroundColour: "Färg",
  backgroundBlack: "Svart",
  backgroundNavy: "Marinblå",
  backgroundWhite: "Vit",
  backgroundCream: "Gräddvit",
  backgroundCustom: "Egen färg",
  backgroundHex: "Hexfärg",
  backgroundSpacing: "Avstånd",
  backgroundSmall: "Litet",
  backgroundMedium: "Mellan",
  backgroundLarge: "Stort",
  backgroundLines: "Linjer",
  backgroundFaint: "Svaga",
  backgroundNormal: "Normala",
  backgroundStrong: "Starka",
  backgroundMajor: "Tjockare linjer",
  backgroundMargin: "Marginallinje",
  backgroundNote: "Sparas med tavlan. Nya tavlor får den bakgrund du valde senast.",

  trash: "Nyligen raderade",
  trashEmpty: "Här är det tomt. Raderade tavlor och mappar ligger kvar i 30 dagar.",
  trashIntro: "Raderade tavlor och mappar ligger kvar här i 30 dagar och raderas sedan permanent.",
  restore: "Återställ",
  deleteNow: "Radera nu",
  emptyTrash: "Töm Nyligen raderade",
  emptyTrashConfirm: "Allt i Nyligen raderade raderas permanent, på alla dina enheter. Det går inte att ångra.",
  deleteNowConfirm: (name: string) => `”${name}” raderas permanent, på alla dina enheter. Det går inte att ångra.`,
  daysLeft: (days: number) => (days <= 1 ? "Raderas permanent inom ett dygn" : `Raderas permanent om ${days} dagar`),
  toTrashCanvas: "Tavlan flyttas till Nyligen raderade på alla dina enheter och raderas permanent efter 30 dagar.",
  toTrashFolder: (inside: number) =>
    inside > 0
      ? `Mappen och ${inside === 1 ? "det objekt" : `de ${inside} objekt`} som ligger i den flyttas till Nyligen raderade på alla dina enheter och raderas permanent efter 30 dagar.`
      : "Mappen flyttas till Nyligen raderade på alla dina enheter och raderas permanent efter 30 dagar.",

  select: "Välj",
  selectedCount: (n: number) => `${n} markerade`,
  selectAll: "Markera alla",
  deselectAll: "Avmarkera alla",
  done: "Klar",
  moveTo: "Flytta till…",
  deleteAction: "Radera",
  undo: "Ångra",
  items: (n: number) => `${n} objekt`,
  moveItemsTitle: (n: number) => `Flytta ${n} objekt`,
  moveTopLevel: "Tavlor (översta nivån)",
  moveNewFolder: "Ny mapp…",
  newFolderName: "Ny mapp",
  deleteItemsTitle: (n: number) => `Flytta ${n} objekt till Nyligen raderade?`,
  deleteItemsText:
    "De flyttas till Nyligen raderade på alla dina enheter, med allt som ligger i dem, och raderas permanent efter 30 dagar.",
  movedToTrash: (n: number) => `${n} objekt flyttades till Nyligen raderade`,
  dropRefused: "En mapp kan inte läggas i sig själv.",

  boards: "Tavlor",
  folders: "Mappar",
  newBoard: "Ny tavla",
  untitledBoard: "Namnlös tavla",
  noBoardsYet: "Inga tavlor än.",
  folderEmpty: "Den här mappen är tom.",
  moreActions: "Fler åtgärder",
  rename: "Byt namn",
  name: "Namn",
  moveOneTitle: (name: string) => `Flytta ”${name}”`,
  deleteOneTitle: (name: string) => `Radera ”${name}”?`,
  yourAccount: "ditt konto",
  saveSaved: "Alla ändringar är sparade i ditt konto.",
  saveOffline: (n: number) =>
    `Offline. ${n} ${n === 1 ? "ändring finns" : "ändringar finns"} kvar på den här enheten och skickas när du är ansluten igen.`,
  saveWaiting: (n: number) => `Sparar ${n} ${n === 1 ? "ändring" : "ändringar"}…`,
  saveFailed: (n: number) => `${n} ${n === 1 ? "ändring" : "ändringar"} kunde inte sparas i ditt konto.`,
  accountHint:
    "Dina tavlor sparas i ditt konto och öppnas på alla enheter där du loggar in. Den här enheten har en kopia, så du kan fortsätta arbeta offline.",
  signOutAsk: "Logga ut…",
  signOutWarning: "När du loggar ut tas den här enhetens kopia av dina tavlor bort.",
  signOut: "Logga ut",
  clearBoardAsk: "Rensa hela tavlan?",
  clearBoard: "Rensa",

  mathConvert: "Gör om till formel",
  mathConvertHint: "Gör om den markerade handstilen till en LaTeX-formel",
  mathLoading: (percent: number) => `Hämtar formelmodellen… ${percent} %`,
  mathReading: "Läser…",
  mathNoticeFailed: "Det gick inte att läsa in formeligenkänningen. Kontrollera anslutningen och försök igen.",
  mathNoticeEmpty: "Ingen matematik hittades i markeringen.",
  mathNoticeChanged: "Handstilen ändrades medan den lästes, så den gjordes inte om.",
  autocomplete: "Räkna ut",
  autocompleteHint: "Räkna ut formeln: beräkna, förenkla eller lös den",
  autocompleteCalculating: "Räknar…",
  autocompleteCalculate: "Beräkna",
  autocompleteDecimal: "Decimalform",
  autocompleteSimplify: "Förenkla",
  autocompleteExpand: "Utveckla",
  autocompleteFactor: "Faktorisera",
  autocompleteSolve: "Lös",
  autocompleteSolveFor: "Lös ut",
  autocompleteNoticeChanged: "Formeln ändrades, så inget lades till.",
  autocompleteNoticeFailed: "Det gick inte att läsa in räknemotorn. Kontrollera anslutningen och försök igen.",
  autocompleteNoticeNothing: "Det finns inget att räkna ut i den här formeln.",
  autocompleteNoticeUnreadable: "Den här formeln gick inte att läsa som matematik.",
};

export const STRINGS: Record<Lang, Strings> = { en, sv };

let current: Lang | null = null;
const listeners = new Set<() => void>();

function read(): Lang {
  if (typeof window === "undefined") return "en";
  try {
    const asked = new URLSearchParams(window.location.search).get("lang");
    if (asked === "sv" || asked === "en") window.localStorage.setItem(LANG_KEY, asked);
    return window.localStorage.getItem(LANG_KEY) === "sv" ? "sv" : "en";
  } catch {
    return "en";
  }
}

export function getLang(): Lang {
  current ??= read();
  return current;
}

export function setLang(lang: Lang) {
  current = lang;
  try {
    window.localStorage.setItem(LANG_KEY, lang);
  } catch {
    // Blocked storage: the choice lasts until the tab closes.
  }
  for (const listener of listeners) listener();
}

const subscribe = (listener: () => void) => {
  listeners.add(listener);
  return () => {
    listeners.delete(listener);
  };
};

/** The UI language and its texts. English on the server and until mounted. */
export function useStrings(): { lang: Lang; t: Strings } {
  const lang = useSyncExternalStore(subscribe, getLang, () => "en" as Lang);
  return { lang, t: STRINGS[lang] };
}

const HOSTED = process.env.NEXT_PUBLIC_ALTU_HOSTED === "1";

/**
 * Where "Terms" and "Privacy" lead. On Altu's hosted service, Altu's own
 * pages. A self-hosted copy has none unless its operator sets
 * NEXT_PUBLIC_TERMS_URL / NEXT_PUBLIC_PRIVACY_URL to their own.
 */
export function legalLinks(lang: Lang): { cookies?: string; privacy?: string; support?: string; terms?: string } {
  if (HOSTED) {
    const prefix = lang === "sv" ? "/sv" : "";
    return { cookies: `${prefix}/cookies`, privacy: `${prefix}/privacy`, support: `${prefix}/support`, terms: `${prefix}/terms` };
  }
  return {
    privacy: process.env.NEXT_PUBLIC_PRIVACY_URL || undefined,
    terms: process.env.NEXT_PUBLIC_TERMS_URL || undefined,
  };
}

export const isHosted = () => HOSTED;
/** On the web, Link (Stripe Managed Payments) is the seller; otherwise the operator sells directly. */
export const stripeManaged = () => process.env.NEXT_PUBLIC_STRIPE_MANAGED === "1";
