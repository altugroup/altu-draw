// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// The texts of selecting several items in the library (spec §17.2
/// "Selecting several"): the web's (`web/src/app/_lib/i18n.ts`), word for
/// word, in English and Swedish.
extension Strings {
    private func l(_ en: String, _ sv: String) -> String { lang == .sv ? sv : en }

    var select: String { l("Select", "Välj") }
    func selectedCount(_ n: Int) -> String { l("\(n) selected", "\(n) markerade") }
    var selectAll: String { l("Select all", "Markera alla") }
    var deselectAll: String { l("Deselect all", "Avmarkera alla") }
    var done: String { l("Done", "Klar") }
    var moveTo: String { l("Move to…", "Flytta till…") }
    var deleteAction: String { l("Delete", "Radera") }
    var undo: String { l("Undo", "Ångra") }
    func items(_ n: Int) -> String { l("\(n) \(n == 1 ? "item" : "items")", "\(n) objekt") }
    func moveItemsTitle(_ n: Int) -> String { l("Move \(n) \(n == 1 ? "item" : "items")", "Flytta \(n) objekt") }
    var moveTopLevel: String { l("Boards (top level)", "Tavlor (översta nivån)") }
    var moveNewFolder: String { l("New folder…", "Ny mapp…") }
    var newFolderName: String { l("New folder", "Ny mapp") }
    func deleteItemsTitle(_ n: Int) -> String {
        l("Move \(n) \(n == 1 ? "item" : "items") to Recently deleted?", "Flytta \(n) objekt till Nyligen raderade?")
    }
    var deleteItemsText: String {
        l(
            "They move to Recently deleted on all your devices, with everything in them, and are deleted for good after 30 days.",
            "De flyttas till Nyligen raderade på alla dina enheter, med allt som ligger i dem, och raderas permanent efter 30 dagar."
        )
    }
    func movedToTrash(_ n: Int) -> String {
        l("\(n) \(n == 1 ? "item" : "items") moved to Recently deleted", "\(n) objekt flyttades till Nyligen raderade")
    }
    var dropRefused: String { l("A folder can't go into itself.", "En mapp kan inte läggas i sig själv.") }

    // ── The library, its item menu and the account panel (§14.6, §17.2) ─
    var boards: String { l("Boards", "Tavlor") }
    var folders: String { l("Folders", "Mappar") }
    var newBoard: String { l("New board", "Ny tavla") }
    var untitledBoard: String { l("Untitled board", "Namnlös tavla") }
    var noBoardsYet: String { l("No boards yet.", "Inga tavlor än.") }
    var folderEmpty: String { l("This folder is empty.", "Den här mappen är tom.") }
    var moreActions: String { l("More actions", "Fler åtgärder") }
    var rename: String { l("Rename", "Byt namn") }
    var name: String { l("Name", "Namn") }
    func moveOneTitle(_ name: String) -> String { l("Move “\(name)”", "Flytta ”\(name)”") }
    func deleteOneTitle(_ name: String) -> String { l("Delete “\(name)”?", "Radera ”\(name)”?") }
    var yourAccount: String { l("your account", "ditt konto") }
    var saveSaved: String { l("All changes saved to your account.", "Alla ändringar är sparade i ditt konto.") }
    func saveOffline(_ n: Int) -> String {
        l(
            "Offline. \(n) \(n == 1 ? "change is" : "changes are") kept on this device and sent when you reconnect.",
            "Offline. \(n) \(n == 1 ? "ändring finns" : "ändringar finns") kvar på den här enheten och skickas när du är ansluten igen."
        )
    }
    func saveWaiting(_ n: Int) -> String { l("Saving \(n) \(n == 1 ? "change" : "changes")…", "Sparar \(n) \(n == 1 ? "ändring" : "ändringar")…") }
    func saveFailed(_ n: Int) -> String {
        l("\(n) \(n == 1 ? "change" : "changes") could not be saved to your account.", "\(n) \(n == 1 ? "ändring" : "ändringar") kunde inte sparas i ditt konto.")
    }
    var accountHint: String {
        l(
            "Your boards are saved to your account and open on every device you sign in on. This device keeps a copy, so you can keep working offline.",
            "Dina tavlor sparas i ditt konto och öppnas på alla enheter där du loggar in. Den här enheten har en kopia, så du kan fortsätta arbeta offline."
        )
    }
    var signOutAsk: String { l("Sign out…", "Logga ut…") }
    var signOutWarning: String { l("Signing out removes this device's copy of your boards.", "När du loggar ut tas den här enhetens kopia av dina tavlor bort.") }
    var signOut: String { l("Sign out", "Logga ut") }
    var clearBoardAsk: String { l("Clear the whole board?", "Rensa hela tavlan?") }
    var clearBoard: String { l("Clear", "Rensa") }
}
