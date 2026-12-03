// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// The texts the app shares with the web's `web/src/app/_lib/i18n.ts`, in
/// English and Swedish, word for word. Like the web, the rest of the app is
/// in English today; Swedish is switched on per device with the
/// `altu-draw.lang` setting (`sv`) — the launch argument `-altu-draw.lang sv`
/// sets it for one run — and there is no visible switch until everything is
/// translated. The setting survives sign-out (it says nothing about the
/// account).
///
/// The texts of Settings, the paywall's purchase part and account deletion
/// arrive with their screens (Phase 7b).
enum Lang: String {
    case en, sv

    static let storageKey = "altu-draw.lang"

    static var current: Lang {
        UserDefaults.standard.string(forKey: storageKey) == "sv" ? .sv : .en
    }
}

/// A sentence with links in it (the web's `Rich`).
enum RichPart {
    case text(String)
    case terms(String)
    case privacy(String)
}

struct Strings {
    let lang: Lang

    static var current: Strings { Strings(lang: Lang.current) }

    private func pick(_ en: String, _ sv: String) -> String { lang == .sv ? sv : en }

    // ── Sign-in (checklist §H1) ──────────────────────────────────────────
    var signInTerms: [RichPart] {
        lang == .sv
            ? [
                .text("Genom att fortsätta godkänner du "), .terms("användarvillkoren"), .text(" och bekräftar att du har läst "),
                .privacy("integritetspolicyn"), .text(". Du måste vara minst 13 år eller ha tillåtelse av en förälder eller vårdnadshavare."),
            ]
            : [
                .text("By continuing you accept the "), .terms("Terms of Service"), .text(" and confirm you have read the "),
                .privacy("Privacy Policy"), .text(". You must be 13 or older, or have a parent's or guardian's permission."),
            ]
    }

    var settings: String { pick("Settings", "Inställningar") }
    var close: String { pick("Close", "Stäng") }
    var cancel: String { pick("Cancel", "Avbryt") }

    // ── The plan (Phase 7b shows the purchase; these are its notices) ───
    var paywallTitle: String { "Altu Draw Plus" }
    func paywallLimit(_ max: Int) -> String {
        pick(
            "On the free plan you can edit up to \(max) boards. You can always open, export and delete all your boards. With Plus you can make as many boards as you like and edit all of them.",
            "I gratisplanen kan du redigera upp till \(max) tavlor. Du kan alltid öppna, exportera och radera alla dina tavlor. Med Plus kan du skapa hur många tavlor du vill och redigera alla."
        )
    }

    var paywallBytes: String {
        pick(
            "The free plan's space for pictures is full. Everything you have stays yours to open, export and delete. With Plus you can add more.",
            "Gratisplanens utrymme för bilder är fullt. Allt du har är fortfarande ditt att öppna, exportera och radera. Med Plus kan du lägga till fler."
        )
    }

    var paywallIntro: String {
        pick("Unlimited boards on every device you sign in on.", "Obegränsat antal tavlor på alla enheter du loggar in på.")
    }

    var readOnlyBanner: String {
        pick(
            "This board is read-only on the free plan. Subscribe to Plus to edit it again, or delete boards to get within the free limit.",
            "Tavlan är skrivskyddad i gratisplanen. Prenumerera på Plus för att redigera den igen, eller radera tavlor så att du är inom gratisgränsen."
        )
    }

    var readOnlyUnsynced: String {
        pick(
            "This board is read-only on the free plan, so changes you make here are saved on this device only. Export the board to keep them, or subscribe to Plus to sync them. They are lost if you sign out.",
            "Tavlan är skrivskyddad i gratisplanen, så ändringar du gör här sparas bara på den här enheten. Exportera tavlan för att behålla dem, eller prenumerera på Plus för att synka dem. De försvinner om du loggar ut."
        )
    }

    var signOutUnsaved: String {
        pick(
            "You have changes on this device that haven't been saved to your account. If you sign out, they're lost. Export first?",
            "Du har ändringar på den här enheten som inte sparats i ditt konto. Om du loggar ut försvinner de. Exportera först?"
        )
    }

    var signOutExport: String { pick("Export", "Exportera") }
    var signOutAnyway: String { pick("Sign out anyway", "Logga ut ändå") }
    var readOnlySubscribe: String { pick("Subscribe", "Prenumerera") }
    var readOnlyExport: String { pick("Export", "Exportera") }
    var readOnlyBadge: String { pick("Read-only", "Skrivskyddad") }
    var readOnlyNoRename: String { pick("A read-only board can't be renamed.", "En skrivskyddad tavla kan inte byta namn.") }

    // ── Trash ────────────────────────────────────────────────────────────
    var trash: String { pick("Recently deleted", "Nyligen raderade") }
    var trashEmpty: String {
        pick("Nothing here. Deleted boards and folders stay for 30 days.", "Här är det tomt. Raderade tavlor och mappar ligger kvar i 30 dagar.")
    }

    var trashIntro: String {
        pick(
            "Deleted boards and folders stay here for 30 days and are then deleted for good.",
            "Raderade tavlor och mappar ligger kvar här i 30 dagar och raderas sedan permanent."
        )
    }

    var restore: String { pick("Restore", "Återställ") }
    var deleteNow: String { pick("Delete now", "Radera nu") }
    var emptyTrash: String { pick("Empty Trash", "Töm Nyligen raderade") }
    var emptyTrashConfirm: String {
        pick(
            "Everything in Recently deleted is deleted for good, on all your devices. This can't be undone.",
            "Allt i Nyligen raderade raderas permanent, på alla dina enheter. Det går inte att ångra."
        )
    }

    func deleteNowConfirm(_ name: String) -> String {
        pick(
            "“\(name)” is deleted for good, on all your devices. This can't be undone.",
            "”\(name)” raderas permanent, på alla dina enheter. Det går inte att ångra."
        )
    }

    func daysLeft(_ days: Int) -> String {
        if days <= 1 { return pick("Deleted for good within a day", "Raderas permanent inom ett dygn") }
        return pick("Deleted for good in \(days) days", "Raderas permanent om \(days) dagar")
    }

    var toTrashCanvas: String {
        pick(
            "The board moves to Recently deleted on all your devices and is deleted for good after 30 days.",
            "Tavlan flyttas till Nyligen raderade på alla dina enheter och raderas permanent efter 30 dagar."
        )
    }

    func toTrashFolder(_ inside: Int) -> String {
        if inside <= 0 {
            return pick(
                "The folder moves to Recently deleted on all your devices and is deleted for good after 30 days.",
                "Mappen flyttas till Nyligen raderade på alla dina enheter och raderas permanent efter 30 dagar."
            )
        }
        return pick(
            "The folder and the \(inside) \(inside == 1 ? "item" : "items") in it move to Recently deleted on all your devices and are deleted for good after 30 days.",
            "Mappen och \(inside == 1 ? "det objekt" : "de \(inside) objekt") som ligger i den flyttas till Nyligen raderade på alla dina enheter och raderas permanent efter 30 dagar."
        )
    }
}
