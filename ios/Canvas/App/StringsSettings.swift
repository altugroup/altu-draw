// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// The texts of Settings, the paywall and account deletion: the web's
/// (`web/src/app/_lib/i18n.ts`), word for word, in English and Swedish. The
/// texts marked "checklist §H" there are fixed legal wordings: change them
/// only together with the web's and the legal documents.
///
/// Where the web states a price in the text ("349 kr per year"), the iPad
/// puts in the price the App Store reports for the customer's storefront
/// (`priceText`, CanvasStore/Plan.swift): for Swedish kronor the sentence
/// comes out as the web's.
///
/// The last part holds what only the iPad says: restoring a purchase, the
/// App Store's answers, a subscription bought on the web, and the settings
/// of the device.
extension Strings {
    private func p(_ en: String, _ sv: String) -> String { lang == .sv ? sv : en }

    // ── Settings ─────────────────────────────────────────────────────────
    var back: String { p("Back", "Tillbaka") }
    var account: String { p("Account", "Konto") }
    var signedInAs: String { p("Signed in as", "Inloggad som") }
    var changeEmail: String { p("Change email", "Byt e-postadress") }
    var newEmail: String { p("New email address", "Ny e-postadress") }
    var sendCode: String { p("Email me a code", "Mejla mig en kod") }
    var sending: String { p("Sending…", "Skickar…") }
    var code: String { p("Code", "Kod") }
    func changeEmailCodeSent(_ email: String) -> String {
        p(
            "We sent a 6-digit code to \(email). Enter it to confirm the new address.",
            "Vi har skickat en sexsiffrig kod till \(email). Ange den för att bekräfta den nya adressen."
        )
    }

    var confirm: String { p("Confirm", "Bekräfta") }
    var emailChanged: String { p("Your email address was changed.", "Din e-postadress har ändrats.") }
    var signInMethods: String { p("Sign-in methods", "Inloggningssätt") }
    var methodEmail: String { p("Email code", "Kod via e-post") }
    var methodApple: String { "Apple" }
    var methodGoogle: String { "Google" }
    var relayNote: String {
        p(
            "This is a private relay address from Apple (Hide My Email). Email from us reaches you through it.",
            "Det här är en privat vidarebefordringsadress från Apple (Dölj min e-postadress). E-post från oss når dig via den."
        )
    }

    var changeEmailRelay: String {
        p(
            "Your account's address is a private relay address from Apple. If you change it to an address of your own, you can also sign in with a code emailed there. Sign in with Apple keeps working.",
            "Kontots adress är en privat vidarebefordringsadress från Apple. Om du byter till en egen adress kan du också logga in med en kod som mejlas dit. Logga in med Apple fungerar som förut."
        )
    }

    func changeEmailProvider(_ providers: String) -> String {
        p(
            "Sign in with \(providers) keeps working after the change. Codes and receipts go to the new address.",
            "Logga in med \(providers) fungerar som förut efter bytet. Koder och kvitton skickas till den nya adressen."
        )
    }

    var deleteAccount: String { p("Delete account", "Radera konto") }
    var export: String { p("Export", "Exportera") }
    var exportText: String {
        p(
            "Download everything in your account as one zip file: every board in Altu Draw's open format (.acb) and as JSON, your folders, your stickers and all pictures. Export works on every plan.",
            "Ladda ner allt i ditt konto som en zip-fil: varje tavla i Altu Draws öppna format (.acb) och som JSON, dina mappar, dina stickers och alla bilder. Export fungerar oavsett abonnemang."
        )
    }

    var exportButton: String { p("Export everything", "Exportera allt") }
    func exportWorking(_ done: Int, _ total: Int) -> String { p("Exporting… \(done) of \(total)", "Exporterar… \(done) av \(total)") }
    var exportDone: String { p("The export was saved.", "Exporten har sparats.") }
    var exportFailed: String {
        p(
            "The export could not be finished. Check your connection and try again.",
            "Exporten kunde inte slutföras. Kontrollera anslutningen och försök igen."
        )
    }

    var subscription: String { p("Subscription", "Prenumeration") }
    var about: String { p("About", "Om") }
    var sourceCode: String { p("Source code", "Källkod") }
    var terms: String { p("Terms", "Villkor") }
    var privacy: String { p("Privacy", "Integritet") }
    var support: String { "Support" }

    // ── Settings → Subscription (checklist §H3) ──────────────────────────
    var manageSubscription: String { p("Manage subscription", "Hantera prenumeration") }
    var withdrawFromContract: String { p("Withdraw from contract", "Ångra avtalet") }
    var helperApple: String {
        p("You bought this through Apple. Apple handles cancellations and refunds.", "Du köpte via Apple. Apple hanterar uppsägning och återbetalning.")
    }

    var helperLink: String {
        p(
            "You bought this through Link (Stripe). Link handles cancellations and refunds.",
            "Du köpte via Link (Stripe). Link hanterar uppsägning och återbetalning."
        )
    }

    var withdrawHere: String { p("Withdraw from contract here", "Ångra avtalet här") }
    var confirmWithdrawal: String { p("Confirm withdrawal", "Bekräfta att jag ångrar avtalet") }
    func withdrawExplain(_ email: String, _ plan: String, _ deadline: String) -> String {
        p(
            "You are withdrawing from your contract for \(plan), bought with the account \(email). You can withdraw until \(deadline). Your subscription ends at once and you get a receipt by email.",
            "Du ångrar ditt avtal om \(plan), köpt med kontot \(email). Du kan ångra dig till och med \(deadline). Prenumerationen avslutas direkt och du får ett kvitto via e-post."
        )
    }

    var withdrawTooLate: String {
        p(
            "The 14-day withdrawal period for this purchase has passed. You can still cancel the subscription under Manage subscription.",
            "Ångerfristen på 14 dagar för det här köpet har gått ut. Du kan fortfarande säga upp prenumerationen under Hantera prenumeration."
        )
    }

    var withdrawDone: String {
        p(
            "We received your withdrawal. A receipt is on its way to your email.",
            "Vi har tagit emot att du ångrar avtalet. Ett kvitto är på väg till din e-post."
        )
    }

    var manageInAppStore: String { p("Manage in the App Store", "Hantera i App Store") }
    var appleReportProblem: String { p("Request a refund from Apple", "Begär återbetalning från Apple") }
    var planFree: String { p("Free", "Gratis") }
    var planMonthly: String { p("Altu Draw Plus, monthly", "Altu Draw Plus, månadsvis") }
    var planYearly: String { p("Altu Draw Plus, yearly", "Altu Draw Plus, årsvis") }
    var planManual: String { "Altu Draw Plus" }
    var plan: String { p("Plan", "Abonnemang") }
    var seller: String { p("Seller", "Säljare") }
    var sellerApple: String { "Apple" }
    var sellerLink: String { "Link (Stripe)" }
    var sellerAltu: String { "Altu Group AB" }
    var sellerManual: String { p("Granted by the service", "Tilldelat av tjänsten") }
    var renews: String { p("Renews", "Förnyas") }
    var ends: String { p("Ends", "Upphör") }
    var statusGrace: String {
        p(
            "Payment failed. Update your payment method to keep your subscription.",
            "Betalningen misslyckades. Uppdatera ditt betalsätt för att behålla prenumerationen."
        )
    }

    var statusRetry: String {
        p(
            "Payment failed. Your subscription is paused until the payment goes through.",
            "Betalningen misslyckades. Prenumerationen är pausad tills betalningen går igenom."
        )
    }

    func statusEnded(_ max: Int) -> String {
        p(
            "Your subscription has ended. All your boards are still here to open, export and delete. You can keep editing the \(max) you edited most recently.",
            "Din prenumeration har upphört. Alla dina tavlor finns kvar att öppna, exportera och radera. De \(max) du senast redigerade kan du fortsätta redigera."
        )
    }

    var statusEndedNoLimit: String {
        p(
            "Your subscription has ended. All your boards are still here to open, edit, export and delete.",
            "Din prenumeration har upphört. Alla dina tavlor finns kvar att öppna, redigera, exportera och radera."
        )
    }

    func freeUsage(_ used: Int, _ max: Int) -> String {
        p("\(used) of \(max) boards used on the free plan.", "\(used) av \(max) tavlor använda i gratisplanen.")
    }

    var upgrade: String { p("See Altu Draw Plus", "Se Altu Draw Plus") }
    var notAvailable: String {
        p("This isn't available here right now. Try again later.", "Det här är inte tillgängligt just nu. Försök igen senare.")
    }

    // ── Paywall (checklist §H2) ──────────────────────────────────────────
    func paywallAfterCancel(_ max: Int) -> String {
        p(
            "If you cancel, nothing is deleted. You keep editing your \(max) most recently edited boards; the rest become read-only (you can still open, export and delete them). While you have more than \(max) boards, you can't add new ones.",
            "Om du säger upp raderas ingenting. Du kan fortsätta redigera dina \(max) senast redigerade tavlor; resten blir skrivskyddade (du kan fortfarande öppna, exportera och radera dem). Så länge du har fler än \(max) tavlor kan du inte lägga till nya."
        )
    }

    var yearly: String { p("Yearly", "Årsvis") }
    var monthly: String { p("Monthly", "Månadsvis") }
    func yearlyPrice(_ price: String, perMonth: String) -> String {
        p("\(price) per year (about \(perMonth)/month)", "\(price) per år (cirka \(perMonth)/mån)")
    }

    func monthlyPrice(_ price: String) -> String { p("\(price) per month", "\(price) per månad") }
    func trialNote(days: Int, _ price: String) -> String {
        p("\(days) days free, then \(price) per year.", "\(days) dagar gratis, sedan \(price) per år.")
    }

    func trialButton(days: Int, _ price: String) -> String {
        p("Start \(days)-day free trial – then \(price)/year", "Starta \(days) dagars gratis provperiod – sedan \(price)/år")
    }

    func yearlyButton(_ price: String) -> String { p("Subscribe – \(price)/year", "Prenumerera – \(price)/år") }
    func monthlyButton(_ price: String) -> String { p("Subscribe – \(price)/month", "Prenumerera – \(price)/mån") }
    /// "Price incl. VAT." only where the App Store's price includes it (`pricesIncludeVat`).
    func underButton(vat: Bool) -> String {
        p(
            "Renews automatically until you cancel. Cancel anytime in Settings → Subscription.",
            "Förnyas automatiskt tills du säger upp. Säg upp när som helst under Inställningar → Prenumeration."
        ) + (vat ? p(" Price incl. VAT.", " Pris inkl. moms.") : "")
    }

    var notNow: String { p("Not now", "Inte nu") }
    var paywallLegal: [RichPart] {
        lang == .sv
            ? [.text("Se "), .terms("användarvillkoren"), .text(" och "), .privacy("integritetspolicyn"), .text(".")]
            : [.text("See the "), .terms("Terms of Service"), .text(" and the "), .privacy("Privacy Policy"), .text(".")]
    }

    var alreadySubscribed: String { p("You already have Altu Draw Plus.", "Du har redan Altu Draw Plus.") }

    // ── Delete account (checklist §H4) ───────────────────────────────────
    var deleteTitle: String { p("Delete your account?", "Radera ditt konto?") }
    var deleteText: String {
        p(
            "This erases your account and all your notes, images and stickers from our server. It can't be undone. Export first if you want to keep anything.",
            "Kontot och alla dina anteckningar, bilder och stickers raderas från vår server. Det går inte att ångra. Exportera först om du vill spara något."
        )
    }

    var deleteApple: String {
        p(
            "You have an App Store subscription: deleting your account does not stop Apple's billing — cancel it in your Apple subscriptions first.",
            "Du har en prenumeration via App Store: att radera kontot stoppar inte Apples debitering – säg upp den bland dina Apple-prenumerationer först."
        )
    }

    var deleteExportFirst: String { p("Export first", "Exportera först") }
    func deleteCodeStep(_ email: String) -> String {
        p(
            "To confirm it's you, we sent a 6-digit code to \(email). Enter it to delete your account.",
            "För att bekräfta att det är du har vi skickat en sexsiffrig kod till \(email). Ange den för att radera ditt konto."
        )
    }

    // An account that uses Sign in with Apple confirms with Apple, which also lets the server end the sign-in at Apple.
    var deleteAppleStep: String {
        p(
            "To confirm it's you, sign in with Apple once more. We then also ask Apple to end Sign in with Apple for Altu Draw on your Apple Account.",
            "Bekräfta att det är du genom att logga in med Apple en gång till. Vi ber då också Apple att avsluta Logga in med Apple för Altu Draw på ditt Apple-konto."
        )
    }

    var deleteAppleReady: String { p("Confirmed with Apple. Press Delete my account to finish.", "Bekräftat med Apple. Tryck på Radera mitt konto för att slutföra.") }
    var deleteAppleManual: String {
        p(
            "This account uses Sign in with Apple. After deleting it, you can remove Altu Draw under Sign in with Apple in your Apple Account settings.",
            "Det här kontot använder Logga in med Apple. När du har raderat det kan du ta bort Altu Draw under Logga in med Apple i inställningarna för ditt Apple-konto."
        )
    }

    // Apple out of reach while deleting: try once more, then the person may delete anyway (the account never gets stuck).
    var deleteAppleRetry: String {
        p("Apple couldn't be reached, so nothing was deleted. Press Delete my account to try again.",
          "Det gick inte att nå Apple, så ingenting har raderats. Tryck på Radera mitt konto för att försöka igen.")
    }
    var deleteAppleUnreachable: String {
        p("Apple still can't be reached, so we can't end Sign in with Apple for Altu Draw right now. You can delete your account anyway: afterwards, remove Altu Draw under Sign in with Apple in your Apple Account settings.",
          "Det går fortfarande inte att nå Apple, så vi kan inte avsluta Logga in med Apple för Altu Draw just nu. Du kan radera kontot ändå: ta sedan bort Altu Draw under Logga in med Apple i inställningarna för ditt Apple-konto.")
    }
    var deleteAnyway: String { p("Delete anyway", "Radera ändå") }
    var deleteConfirm: String { p("Delete my account", "Radera mitt konto") }
    var deleting: String { p("Deleting…", "Raderar…") }
    var wrongCode: String {
        p("That code is wrong or has expired. Check it, or ask for a new one.", "Koden är fel eller har gått ut. Kontrollera den eller be om en ny.")
    }

    var tooMany: String { p("Too many tries. Wait a minute and try again.", "För många försök. Vänta en minut och försök igen.") }
    var offline: String { p("No connection. This needs the internet.", "Ingen anslutning. Det här kräver internet.") }

    /// Supabase's and the server's messages in the app's words (the web's `authProblem`).
    func authProblem(_ message: String) -> String {
        func has(_ pattern: String) -> Bool { message.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
        if has("expired|invalid") { return wrongCode }
        if has("rate limit|security purposes|too many") { return tooMany }
        if has("fetch|network|load failed") { return offline }
        return message
    }

    // ── Only on the iPad ─────────────────────────────────────────────────

    /// Buying through the App Store.
    var restorePurchases: String { p("Restore purchases", "Återställ köp") }
    var restoring: String { p("Restoring…", "Återställer…") }
    var purchasing: String { p("Waiting for the App Store…", "Väntar på App Store…") }
    var loadingPrices: String { p("Loading prices…", "Hämtar priser…") }
    var nothingToRestore: String {
        p("No Altu Draw Plus purchase was found for this Apple Account.", "Inget köp av Altu Draw Plus hittades för det här Apple-kontot.")
    }

    var purchaseOtherAccount: String {
        p(
            "This Apple Account's subscription belongs to another Altu Draw account. Sign in to that account to use it.",
            "Det här Apple-kontots prenumeration hör till ett annat Altu Draw-konto. Logga in på det kontot för att använda den."
        )
    }

    var purchasePending: String {
        p(
            "The purchase is waiting for approval. Plus is unlocked when it goes through.",
            "Köpet väntar på godkännande. Plus låses upp när det går igenom."
        )
    }

    var purchaseNotLinked: String {
        p(
            "The purchase went through, but we couldn't reach the server to unlock Plus. It is unlocked as soon as the connection is back.",
            "Köpet gick igenom, men vi kunde inte nå servern för att låsa upp Plus. Det låses upp så snart anslutningen är tillbaka."
        )
    }

    var purchaseFailed: String {
        p("The purchase could not be completed. You have not been charged.", "Köpet kunde inte slutföras. Du har inte debiterats.")
    }

    /// Plus bought on the web (Stripe): the iPad shows it and says where it is managed.
    func manageOnWeb(_ host: String) -> String {
        p(
            "You bought this on the web. To change or cancel it, sign in at \(host) in a browser and open Settings → Subscription.",
            "Du köpte det här på webben. För att ändra eller säga upp det loggar du in på \(host) i en webbläsare och öppnar Inställningar → Prenumeration."
        )
    }

    var manageOnWebNoHost: String {
        p(
            "You bought this on the web. To change or cancel it, sign in to Altu Draw in a browser and open Settings → Subscription.",
            "Du köpte det här på webben. För att ändra eller säga upp det loggar du in på Altu Draw i en webbläsare och öppnar Inställningar → Prenumeration."
        )
    }

    /// Settings of the device.
    var thisDevice: String { p("This iPad", "Den här iPaden") }
    var language: String { p("Language", "Språk") }
    var languageNote: String {
        p(
            "Settings, the subscription and the library's dialogs are in the language you choose. The drawing tools are in English for now.",
            "Inställningar, prenumerationen och bibliotekets dialogrutor visas på det språk du väljer. Ritverktygen är på engelska tills vidare."
        )
    }

    var pencilOnly: String { p("Pencil only", "Endast Pencil") }
    var pencilOnlyNote: String {
        p(
            "Only an Apple Pencil draws — one finger pans the board, two fingers zoom",
            "Bara Apple Pencil ritar – ett finger panorerar tavlan, två fingrar zoomar"
        )
    }

    /// The page layout for imports (spec §10.3); the web's Settings → Imports.
    var pageLayout: String { p("Page layout", "Sidlayout") }
    var pageLayoutHorizontal: String { p("Horizontal", "Horisontell") }
    var pageLayoutVertical: String { p("Vertical", "Vertikal") }
    var pageLayoutNote: String {
        p(
            "How the pages of an imported PDF are placed: side by side, up to 4 in a row, or in one column, top to bottom. Kept on this device.",
            "Hur sidorna i en importerad PDF placeras: sida vid sida, upp till 4 i rad, eller i en kolumn uppifrån och ned. Sparas på den här enheten."
        )
    }

    /// The account's colours (spec §9.3); the web's Settings → Colours and the palette.
    var colours: String { p("Colours", "Färger") }
    var coloursNote: String {
        p(
            "Your toolbar colours and My colours follow your account to every device.",
            "Dina färger i verktygsfältet och Mina färger följer ditt konto till alla enheter."
        )
    }
    var coloursReset: String { p("Reset colours to defaults", "Återställ färgerna") }
    var coloursResetDone: String {
        p("The toolbar has its six colours again, and My colours is empty.", "Verktygsfältet har sina sex färger igen, och Mina färger är tomt.")
    }
    var myColours: String { p("My colours", "Mina färger") }
    var addColour: String { p("Add a colour", "Lägg till en färg") }
    var paletteHint: String { p("Hold a colour and drag it onto the toolbar.", "Håll på en färg och dra den till verktygsfältet.") }
    var editColour: String { p("Edit colour", "Ändra färg") }
    var colourHex: String { p("Hex", "Hex") }
    var colourAdd: String { p("Add", "Lägg till") }
    var colourSave: String { p("Save", "Spara") }
    var colourDelete: String { p("Delete", "Ta bort") }
    var colourCancel: String { p("Cancel", "Avbryt") }
    var removeQuickColour: String { p("Remove from toolbar", "Ta bort från verktygsfältet") }
    var lastQuickColour: String { p("The toolbar keeps at least one colour.", "Verktygsfältet behåller minst en färg.") }

    var on: String { p("On", "På") }
    var off: String { p("Off", "Av") }

    /// Export.
    var exportBoard: String { p("Export", "Exportera") }

    /// About.
    func version(_ version: String, _ build: String) -> String { p("Version \(version) (\(build))", "Version \(version) (\(build))") }
    var licences: String { p("Licences", "Licenser") }
    var contact: String { p("Contact", "Kontakt") }
    var deleteManageApple: String { p("Open Apple subscriptions", "Öppna Apple-prenumerationer") }
}
