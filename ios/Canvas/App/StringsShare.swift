// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasStore
import Foundation

/// The texts of shared boards and folders (spec/collaboration.md §1, §3,
/// §8), in English and Swedish, word for word as the spec gives them (the
/// web's i18n.ts has the same).
extension Strings {
    private func s(_ en: String, _ sv: String) -> String { lang == .sv ? sv : en }

    // ── The Shared with me page (§1.9) ──────────────────────────────────
    var sharedWithMe: String { s("Shared with me", "Delat med mig") }
    var sortLastOpened: String { s("Last opened", "Senast öppnad") }
    var sortDateShared: String { s("Date shared", "Datum delat") }
    var sharedEmpty: String { s("Boards and folders people share with you appear here.", "Tavlor och mappar som andra delar med dig visas här.") }
    var canEdit: String { s("Can edit", "Kan redigera") }
    var canView: String { s("Can view", "Kan visa") }
    func roleName(_ role: ShareRole) -> String { role == .viewer ? canView : canEdit }
    var markNew: String { s("New", "Ny") }
    var markPaused: String { s("Paused", "Pausad") }
    var markNotSaved: String { s("Not saved", "Inte sparad") }
    var open: String { s("Open", "Öppna") }
    var duplicateToMine: String { s("Duplicate to my boards", "Duplicera till mina tavlor") }
    var leave: String { s("Leave", "Lämna") }
    func leaveAsk(_ title: String) -> String {
        s("Leave “\(title)”? You'll lose access until someone shares it with you again.",
          "Lämna ”\(title)”? Du förlorar åtkomsten tills någon delar den med dig igen.")
    }
    var saveAsCopy: String { s("Save as copy", "Spara som kopia") }
    var discard: String { s("Discard", "Släng") }
    func copyName(_ title: String) -> String { s("\(title) (copy)", "\(title) (kopia)") }
    var duplicated: String { s("Copied to your boards", "Kopierad till dina tavlor") }

    // ── Moving and deleting in shared folders (§1.8, §8.3) ──────────────
    func moveIntoShared(_ folder: String) -> String {
        s("People with access to “\(folder)” will be able to see this.", "Personer med åtkomst till ”\(folder)” kommer att kunna se det här.")
    }
    var move: String { s("Move", "Flytta") }
    func editorDelete(_ name: String, _ owner: String) -> String {
        s("“\(name)” will be moved to \(owner)'s Recently deleted. Only \(owner) can restore it.",
          "”\(name)” flyttas till \(owner)s Nyligen raderade. Bara \(owner) kan återställa det.")
    }
    func ownerDeleteShared(_ n: Int) -> String {
        s("\(n) \(pl(n)) can see this. They lose access while it is in Recently deleted.",
          "\(n) \(pl(n)) kan se det här. De förlorar åtkomsten medan det ligger i Nyligen raderade.")
    }
    var ownerOnly: String { s("Only the owner can do that.", "Bara ägaren kan göra det.") }
    var theOwner: String { s("the owner", "ägaren") }

    // ── The share dialog (§1.6, §1.8) ───────────────────────────────────
    var share: String { s("Share", "Dela") }
    var shareMenu: String { s("Share…", "Dela…") }
    func shareTitle(_ title: String) -> String { s("Share “\(title)”", "Dela ”\(title)”") }
    func shareFolderTitle(_ name: String) -> String { s("Share folder “\(name)”", "Dela mappen ”\(name)”") }
    var addPeople: String { s("Add people", "Lägg till personer") }
    var addPeopleField: String { s("Add people by email", "Lägg till personer via e-post") }
    var folderAddNote: String { s("Everyone you add can see everything in this folder.", "Alla du lägger till kan se allt i den här mappen.") }
    var invite: String { s("Invite", "Bjud in") }
    var peopleWithAccess: String { s("People with access", "Personer med åtkomst") }
    var youOwner: String { s("You · Owner", "Du · Ägare") }
    var owner: String { s("Owner", "Ägare") }
    var someone: String { s("Someone", "Någon") }
    var invited: String { s("Invited", "Inbjuden") }
    var resend: String { s("Resend", "Skicka igen") }
    var cancelInvite: String { s("Cancel invite", "Avbryt inbjudan") }
    var remove: String { s("Remove", "Ta bort") }
    var joinedWithLink: String { s("Joined with the link", "Gick med via länken") }
    func peopleCount(_ n: Int, _ max: Int?) -> String {
        guard let max else { return peopleN(n) }
        return s("\(n) of \(max) people", "\(n) av \(max) personer")
    }
    private func pl(_ n: Int) -> String { s(n == 1 ? "person" : "people", n == 1 ? "person" : "personer") }
    func sharedPeople(_ n: Int) -> String { s("Shared with \(n) \(pl(n))", "Delad med \(n) \(pl(n))") }
    func fromFolder(_ name: String) -> String { s("From “\(name)”", "Från ”\(name)”") }
    var generalAccess: String { s("General access", "Allmän åtkomst") }
    var restricted: String { s("Restricted", "Begränsad") }
    var restrictedText: String { s("Only people with access can open with the link", "Bara personer med åtkomst kan öppna med länken") }
    var anyoneWithLink: String { s("Anyone with the link", "Alla som har länken") }
    var anyoneText: String { s("Anyone who is signed in can open it", "Alla som är inloggade kan öppna den") }
    func linkMembersLose(_ n: Int) -> String {
        s("\(n) \(pl(n)) who joined with the link will lose access.", "\(n) \(pl(n)) som gick med via länken förlorar åtkomst.")
    }
    func linkMembersViewOnly(_ n: Int) -> String {
        s("\(n) \(pl(n)) who joined with the link can only view.", "\(n) \(pl(n)) som gick med via länken kan bara visa.")
    }
    var copyLink: String { s("Copy link", "Kopiera länk") }
    var linkCopied: String { s("Link copied", "Länken har kopierats") }
    var resetLink: String { s("Reset link", "Återställ länk") }
    var resetLinkText: String {
        s("Links you've already shared will stop letting new people in. People who already joined keep access.",
          "Länkar du redan har delat släpper inte in fler. De som redan gått med behåller åtkomsten.")
    }
    var copyInvite: String { s("Copy invite message", "Kopiera inbjudan") }
    var inviteCopied: String { s("Invite message copied", "Inbjudan har kopierats") }
    func inviteMessage(_ email: String, _ url: String) -> String {
        s("I've shared a board with you on Altu Draw. Sign in with \(email) to open it: \(url)",
          "Jag har delat en tavla med dig i Altu Draw. Logga in med \(email) för att öppna den: \(url)")
    }
    var sharingPausedOwner: String {
        s("Sharing is paused because your Plus has ended. Subscribe to let people edit and join again.",
          "Delningen är pausad eftersom din Plus har upphört. Prenumerera för att låta andra redigera och gå med igen.")
    }
    var paywallSharing: String {
        s("Share boards and folders with Altu Draw Plus. People you invite join for free.",
          "Dela tavlor och mappar med Altu Draw Plus. De du bjuder in är med gratis.")
    }
    var subscribe: String { s("Subscribe", "Prenumerera") }
    var inviteLimited: String { s("You've invited many people today. Try again tomorrow.", "Du har bjudit in många i dag. Försök igen i morgon.") }
    func boardFull(_ n: Int) -> String { s("This board is full — It already has \(n) people.", "Tavlan är full — Den har redan \(n) personer.") }
    var badAddress: String { s("Enter a whole email address.", "Skriv en hel e-postadress.") }
    var shareOffline: String { s("You're offline. Connect to the internet to change sharing.", "Du är offline. Anslut till internet för att ändra delningen.") }
    var shareFailed: String { s("That didn't work. Try again.", "Det gick inte. Försök igen.") }

    // ── The profile (§1.4, §2.1) ────────────────────────────────────────
    var profileTitle: String { s("How should others see you?", "Hur ska andra se dig?") }
    var displayName: String { s("Display name", "Visningsnamn") }
    var continueLabel: String { s("Continue", "Fortsätt") }
    var nameOthersSee: String { s("Name others see", "Namn som andra ser") }

    // ── Opening a shared board (§1.2, §1.4) ─────────────────────────────
    var needAccessTitle: String { s("You need access", "Du behöver behörighet") }
    var needAccessText: String { s("Ask the owner to share this board with you.", "Be ägaren att dela tavlan med dig.") }
    var pausedTitle: String { s("Sharing is paused", "Delningen är pausad") }
    var pausedText: String {
        s("The owner's Altu Draw Plus has ended. You can open the board when they subscribe again.",
          "Ägarens Altu Draw Plus har upphört. Du kan öppna tavlan när de prenumererar igen.")
    }
    var fullTitle: String { s("This board is full", "Tavlan är full") }
    func fullText(_ n: Int) -> String { s("It already has \(n) people.", "Den har redan \(n) personer.") }
    var disabledText: String { s("Sharing isn't available on this service.", "Delning är inte tillgängligt på den här tjänsten.") }
    var offlineTitle: String { s("You're offline", "Du är offline") }
    var offlineText: String { s("Connect to the internet to open this board.", "Anslut till internet för att öppna tavlan.") }
    var allBoards: String { s("All boards", "Alla tavlor") }
    var signInToOpen: String { s("Sign in to open the board shared with you.", "Logga in för att öppna tavlan som delats med dig.") }

    // ── On a shared board (§1.1, §3.2, §8) ──────────────────────────────
    var viewerNotice: String { s("You can view this board. Ask the owner if you need to edit it.", "Du kan titta på den här tavlan. Be ägaren om du behöver redigera den.") }
    var pausedNotice: String {
        s("Sharing is paused: the owner's Plus has ended. You can still view this board.",
          "Delningen är pausad: ägarens Plus har upphört. Du kan fortfarande titta på tavlan.")
    }
    var setAsideNotice: String { s("Your latest changes are saved on this device only.", "Dina senaste ändringar är bara sparade på den här enheten.") }
    var lostTitle: String { s("You no longer have access to this board", "Du har inte längre åtkomst till tavlan") }
    var lostText: String { s("The owner removed you or stopped sharing it.", "Ägaren tog bort dig eller slutade dela den.") }
    func liveLimitNotice(_ n: Int) -> String {
        s("This board has more than \(n) people. Live updates are on for the first \(n); your changes still save.",
          "Tavlan har fler än \(n) personer. Liveuppdateringar visas för de första \(n); dina ändringar sparas ändå.")
    }
    var viewOnlyChip: String { s("View only", "Bara visning") }
    var pausedChip: String { s("Paused", "Pausad") }
    var deletedByOwner: String { s("This board was deleted by its owner", "Tavlan raderades av sin ägare") }
    var leaveBoard: String { s("Leave board", "Lämna tavlan") }

    // ── Deleting the account (§8.4) ─────────────────────────────────────
    var deleteSharedIntro: String {
        s("These boards and folders are shared and will be deleted for everyone, with everything in them:",
          "De här tavlorna och mapparna är delade och raderas för alla, med allt innehåll:")
    }
    func peopleN(_ n: Int) -> String { s("\(n) \(n == 1 ? "person" : "people")", "\(n) \(n == 1 ? "person" : "personer")") }
}
