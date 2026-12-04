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

    // ── Sign in with Apple / Google (shown only when configured) ─────────
    // The two titles are the providers' own wordings (their branding rules).
    // Apple's button draws its own title, in the device's language.
    var signInApple: String { pick("Sign in with Apple", "Logga in med Apple") }
    var signInGoogle: String { pick("Sign in with Google", "Logga in med Google") }
    var continueApple: String { pick("Continue with Apple", "Fortsätt med Apple") }
    var signInOr: String { pick("or", "eller") }
    /// One line under the buttons: a relay address is another account.
    var signInRelayNote: String {
        pick(
            "If you choose Hide My Email with Apple, you get a separate account from the one with your own email address.",
            "Väljer du Dölj min e-postadress hos Apple får du ett annat konto än det med din egen e-postadress."
        )
    }

    func signInFailed(_ provider: String) -> String {
        pick(
            "Signing in with \(provider) didn't work. Try again, or use an emailed code.",
            "Det gick inte att logga in med \(provider). Försök igen eller använd en kod via e-post."
        )
    }

    var signInOtherAccount: String {
        pick(
            "That was a different account from the one signed in here. Nothing was changed.",
            "Det var ett annat konto än det som är inloggat här. Ingenting har ändrats."
        )
    }

    // ── The sign-in page (spec §17.1) ────────────────────────────────────
    var signInHeadline: String {
        pick("Your infinite notebook for lectures and problem sets", "Din oändliga anteckningsbok för föreläsningar och övningsuppgifter")
    }
    var signInBenefits: [String] {
        lang == .sv
            ? ["Skriv för hand på föreläsningsbilder och PDF:er", "Fungerar även offline", "Samma tavlor på din iPad och i webbläsaren"]
            : ["Write by hand on lecture slides and PDFs", "Keeps working offline", "The same boards on your iPad and in the browser"]
    }
    var signInTitle: String { pick("Sign in", "Logga in") }
    var signInLead: String { pick("New here? Signing in creates your free account.", "Ny här? Ditt konto skapas gratis när du loggar in.") }
    /// The words of spec §17.1: keep them as they are.
    var signInSessionEnded: String {
        pick(
            "You were signed out. Sign in again to carry on — what you drew on this device is still here.",
            "Du har loggats ut. Logga in igen för att fortsätta – det du har ritat på den här enheten finns kvar."
        )
    }
    var signInEmail: String { pick("Email", "E-post") }
    var signInEmailPlaceholder: String { pick("you@example.com", "du@exempel.se") }
    var signInSendCode: String { pick("Email me a code", "Mejla mig en kod") }
    var signInSending: String { pick("Sending…", "Skickar…") }
    var signInCodeTitle: String { pick("Enter the code", "Ange koden") }
    var signInCode: String { pick("Code", "Kod") }
    /// Before and after the address, which is set in bold.
    var signInCodeSent: (String, String) {
        lang == .sv
            ? ("Vi har skickat en sexsiffrig kod till ", ". Den gäller i 15 minuter.")
            : ("We sent a 6-digit code to ", ". It works for 15 minutes.")
    }
    var signInSpamHint: String { pick("Can't find it? Check your spam folder.", "Hittar du den inte? Titta i skräpposten.") }
    var signInSubmit: String { pick("Sign in", "Logga in") }
    var signInSubmitting: String { pick("Signing in…", "Loggar in…") }
    var signInResend: String { pick("Send a new code", "Skicka en ny kod") }
    func signInResendIn(_ seconds: Int) -> String { pick("Send a new code in \(seconds) s", "Skicka en ny kod om \(seconds) s") }
    var signInResent: String { pick("We sent a new code.", "Vi har skickat en ny kod.") }
    var signInOtherEmail: String { pick("Use another email", "Använd en annan e-postadress") }
    var signInTrustFree: String { pick("Free to start", "Gratis att börja") }
    var signInTrustChalmers: String { pick("Made at Chalmers in Gothenburg", "Gjord på Chalmers i Göteborg") }
    var signInTrustEu: String { pick("Stored in the EU. No ads, no tracking.", "Lagras i EU. Ingen reklam, ingen spårning.") }
    var signInOpenSource: String { pick("Altu Draw is open source.", "Altu Draw har öppen källkod.") }
    var signInSourceCode: String { pick("Source code", "Källkod") }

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
