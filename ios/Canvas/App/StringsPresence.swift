// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasStore
import Foundation

/// The texts of presence (spec/collaboration.md §2.1, §6.1, §6.2), in
/// English and Swedish, word for word as the web's share/presenceStrings.ts.
extension Strings {
    private func p(_ en: String, _ sv: String) -> String { lang == .sv ? sv : en }

    // ── People on the board (§6.1) ──────────────────────────────────────
    var peopleHere: String { p("People on this board", "Personer på tavlan") }
    func morePeople(_ n: Int) -> String { "+\(n)" }
    func morePeopleTitle(_ n: Int) -> String {
        p("\(n) more \(n == 1 ? "person" : "people")", "\(n) \(n == 1 ? "person" : "personer") till")
    }
    func presenceRole(_ role: ShareRole) -> String {
        switch role {
        case .owner: return p("Owner", "Ägare")
        case .editor: return p("Can edit", "Kan redigera")
        case .viewer: return p("Can view", "Kan visa")
        }
    }
    var goTo: String { p("Go to", "Gå till") }
    var noView: String { p("Not seen on the board yet", "Inte sedd på tavlan än") }
    var whereIsEveryone: String { p("Where is everyone", "Var är alla") }
    var overviewHint: String { p("Tap a place to go there.", "Tryck på ett ställe för att gå dit.") }

    // ── The soft lock (§6.2) ────────────────────────────────────────────
    func isTyping(_ name: String) -> String { p("\(name) is typing…", "\(name) skriver…") }
    func typingHere(_ name: String) -> String { p("\(name) is typing in this box.", "\(name) skriver i den här rutan.") }

    // ── The live-editor limit (§6.1) ────────────────────────────────────
    func editorLimit(_ n: Int) -> String {
        p("\(n) \(n == 1 ? "person is" : "people are") editing this board. You can watch, and you can edit when someone leaves.",
          "\(n) \(n == 1 ? "person" : "personer") redigerar den här tavlan. Du kan titta, och du kan redigera när någon lämnar.")
    }
    var watchingChip: String { p("Watching", "Tittar") }

    // ── Follow mode and teaching tools (§7), as the web's share/teachingStrings.ts ──
    var follow: String { p("Follow", "Följ") }
    var bringEveryone: String { p("Bring everyone here", "Ta hit alla") }
    func followingYou(_ n: Int) -> String { p("\(n) following you", "\(n) följer dig") }
    func following(_ name: String) -> String { p("Following \(name)", "Följer \(name)") }
    var stop: String { p("Stop", "Sluta") }
    func leftBoard(_ name: String) -> String { p("\(name) left", "\(name) lämnade") }
    var everyoneFollows: String { p("Everyone is following you", "Alla följer dig") }
    func broughtEveryone(_ name: String) -> String {
        p("\(name) brought everyone here. Pan to look around on your own.",
          "\(name) tog hit alla. Panorera för att se dig omkring på egen hand.")
    }
    var laser: String { p("Laser", "Laserpekare") }
    var react: String { p("React", "Reagera") }
    func reactionName(_ reaction: Reaction) -> String {
        switch reaction {
        case .thumbs: return p("Thumbs up", "Tummen upp")
        case .question: return p("Question", "Fråga")
        case .party: return p("Celebrate", "Fira")
        case .hand: return p("Raise hand", "Räck upp handen")
        }
    }
    func reacted(_ name: String, _ reaction: Reaction) -> String { "\(name): \(reactionName(reaction))" }

    // ── Comment pins (§7.6.5, §7.6.6), as the web's share/teachingStrings.ts ──
    var comment: String { p("Comment", "Kommentar") }
    var composer: String { p("Add a comment…", "Skriv en kommentar…") }
    var replyPlaceholder: String { p("Reply…", "Svara…") }
    var post: String { p("Post", "Publicera") }
    var reply: String { p("Reply", "Svara") }
    var commentCancel: String { p("Cancel", "Avbryt") }
    var resolve: String { p("Resolve", "Markera som löst") }
    var reopen: String { p("Reopen", "Öppna igen") }
    var commentEdit: String { p("Edit", "Redigera") }
    var commentSave: String { p("Save", "Spara") }
    var commentDelete: String { p("Delete", "Radera") }
    var deleteThread: String { p("Delete thread", "Radera tråden") }
    var confirmDeleteThread: String { p("Delete this thread?", "Radera tråden?") }
    var edited: String { p("(edited)", "(redigerad)") }
    var formerMember: String { p("Former member", "Tidigare medlem") }
    var you: String { p("You", "Du") }
    func replies(_ n: Int) -> String { lang == .sv ? "\(n) svar" : (n == 1 ? "1 reply" : "\(n) replies") }
    var showComments: String { p("Show comments", "Visa kommentarer") }
    var showResolved: String { p("Show resolved comments", "Visa lösta kommentarer") }
    func tooLong(_ n: Int) -> String { p("\(n) characters too long", "\(n) tecken för långt") }
    func commentBy(_ name: String) -> String { p("Comment by \(name)", "Kommentar av \(name)") }
    var justNow: String { p("now", "nu") }
    func minutesAgo(_ n: Int) -> String { "\(n) min" }
    func hoursAgo(_ n: Int) -> String { "\(n) h" }
    var commentClose: String { p("Close", "Stäng") }

    // ── Settings → Account (§2.1) ───────────────────────────────────────
    var nameOthersSeeNote: String {
        p("Shown to people you share boards with, and to the people who share with you.",
          "Visas för dem du delar tavlor med och för dem som delar med dig.")
    }
    var notSetYet: String { p("Not set yet", "Inte valt än") }
    var change: String { p("Change", "Ändra") }
}
