// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasStore
import Foundation

/// The texts of reporting and blocking (spec/collaboration.md §13), in
/// English and Swedish, word for word as the spec and the web give them.
extension Strings {
    private func r(_ en: String, _ sv: String) -> String { lang == .sv ? sv : en }

    // ── Report (§13.1) ──────────────────────────────────────────────────
    var reportBoardAction: String { r("Report board…", "Rapportera tavlan…") }
    var reportCommentAction: String { r("Report comment…", "Rapportera kommentaren…") }
    var reportUserAction: String { r("Report user…", "Rapportera användaren…") }
    var reportBoardTitle: String { r("Report board", "Rapportera tavlan") }
    var reportCommentTitle: String { r("Report comment", "Rapportera kommentaren") }
    func reportUserTitle(_ name: String) -> String { r("Report \(name)", "Rapportera \(name)") }
    func reportReason(_ reason: ReportReason) -> String {
        switch reason {
        case .spam: return r("Spam", "Skräppost")
        case .harassment: return r("Harassment or hate", "Trakasserier eller hat")
        case .sexual: return r("Sexual content", "Sexuellt innehåll")
        case .violence: return r("Violence or threats", "Våld eller hot")
        case .illegal: return r("Illegal content", "Olagligt innehåll")
        case .other: return r("Something else", "Något annat")
        }
    }
    var reportDetails: String { r("Details (optional)", "Detaljer (frivilligt)") }
    var reportSend: String { r("Send", "Skicka") }
    var reportSent: String {
        r(
            "Thanks. We review reports within 24 hours and may remove content or accounts.",
            "Tack. Vi går igenom anmälningar inom 24 timmar och kan ta bort innehåll eller konton."
        )
    }
    var reportDone: String { r("Done", "Klar") }
    func reportAlsoBlock(_ name: String) -> String { r("Also block \(name)", "Blockera även \(name)") }
    var reportOffline: String {
        r("You're offline — Connect to the internet to send the report.", "Du är offline — Anslut till internet för att skicka anmälan.")
    }
    var reportRateLimited: String {
        r("You've sent many reports today. Try again tomorrow.", "Du har skickat många anmälningar i dag. Försök igen i morgon.")
    }
    var reportFailed: String { r("The report couldn't be sent.", "Anmälan kunde inte skickas.") }

    // ── Block (§13.2) ───────────────────────────────────────────────────
    var blockUserAction: String { r("Block user", "Blockera användaren") }
    func blockTitle(_ name: String) -> String { r("Block \(name)?", "Blockera \(name)?") }
    var blockText: String {
        r(
            "You won't get their invitations, boards they own leave your Shared with me, and they are removed from boards you own. They aren't told.",
            "Du får inte deras inbjudningar, tavlor som de äger försvinner från Delat med mig och de tas bort från tavlor som du äger. De meddelas inte."
        )
    }
    var block: String { r("Block", "Blockera") }
    func blockedToast(_ name: String) -> String { r("\(name) is blocked", "\(name) är blockerad") }
    var blockedUsers: String { r("Blocked users", "Blockerade användare") }
    var unblock: String { r("Unblock", "Avblockera") }
    var blockFailed: String {
        r("Couldn't block. Check your connection and try again.", "Det gick inte att blockera. Kontrollera anslutningen och försök igen.")
    }
    var blockedListFailed: String {
        r("Couldn't update the list. Check your connection and try again.", "Det gick inte att uppdatera listan. Kontrollera anslutningen och försök igen.")
    }
    var blockedEmpty: String { r("You haven't blocked anyone.", "Du har inte blockerat någon.") }
}
