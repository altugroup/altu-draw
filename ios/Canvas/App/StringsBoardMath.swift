// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import Foundation

/// The board's math texts, "Convert to math" and "Autocomplete" (spec §9.7):
/// the web's (`web/src/app/_lib/i18n.ts`), word for word, in English and
/// Swedish. The engine reports its notices in English (`MATH_NOTICE_*`,
/// `AUTOCOMPLETE_NOTICE_*`); `boardNotice` shows them in the UI language.
extension Strings {
    private func m(_ en: String, _ sv: String) -> String { lang == .sv ? sv : en }

    var mathConvert: String { m("Convert to math", "Gör om till formel") }
    var mathConvertHint: String { m("Turn the selected handwriting into a LaTeX formula", "Gör om den markerade handstilen till en LaTeX-formel") }
    func mathLoading(_ percent: Int) -> String { m("Loading math model… \(percent)%", "Hämtar formelmodellen… \(percent) %") }
    var mathReading: String { m("Reading…", "Läser…") }

    var autocomplete: String { m("Autocomplete", "Räkna ut") }
    var autocompleteHint: String { m("Complete this formula: calculate, simplify or solve it", "Räkna ut formeln: beräkna, förenkla eller lös den") }
    var autocompleteCalculating: String { m("Calculating…", "Räknar…") }
    func autocompleteLabel(_ option: AutocompleteOption) -> String {
        switch option.kind {
        case .calculate: return m("Calculate", "Beräkna")
        case .decimal: return m("Decimal", "Decimalform")
        case .simplify: return m("Simplify", "Förenkla")
        case .expand: return m("Expand", "Utveckla")
        case .factor: return m("Factor", "Faktorisera")
        case .solve: return option.variable.map { "\(m("Solve for", "Lös ut")) \($0)" } ?? m("Solve", "Lös")
        }
    }

    /// A board notice in the UI language: the engine's math notices are
    /// translated; any other notice is shown as it is.
    func boardNotice(_ notice: String) -> String {
        switch notice {
        case MATH_NOTICE_FAILED: return m(notice, "Det gick inte att läsa in formeligenkänningen. Kontrollera anslutningen och försök igen.")
        case MATH_NOTICE_EMPTY: return m(notice, "Ingen matematik hittades i markeringen.")
        case MATH_NOTICE_CHANGED: return m(notice, "Handstilen ändrades medan den lästes, så den gjordes inte om.")
        case AUTOCOMPLETE_NOTICE_CHANGED: return m(notice, "Formeln ändrades, så inget lades till.")
        case AUTOCOMPLETE_NOTICE_FAILED: return m(notice, "Det gick inte att läsa in räknemotorn. Kontrollera anslutningen och försök igen.")
        case AUTOCOMPLETE_NOTICE_NOTHING: return m(notice, "Det finns inget att räkna ut i den här formeln.")
        case AUTOCOMPLETE_NOTICE_UNREADABLE: return m(notice, "Den här formeln gick inte att läsa som matematik.")
        default: return notice
        }
    }
}
