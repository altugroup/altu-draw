// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// The Background panel of the "⋯" menu (spec §13, §14.4): the web's
/// (`web/src/app/_lib/i18n.ts`, `background*`), word for word, in English and
/// Swedish.
extension Strings {
    private func b(_ en: String, _ sv: String) -> String { lang == .sv ? sv : en }

    var background: String { b("Background", "Bakgrund") }
    var backgroundBack: String { b("Back to more tools", "Tillbaka till fler verktyg") }
    var backgroundPaper: String { b("Paper", "Papper") }
    var backgroundBlank: String { b("Blank", "Tomt") }
    var backgroundSquare: String { b("Squares", "Rutor") }
    var backgroundDot: String { b("Dots", "Prickar") }
    var backgroundLined: String { b("Lined", "Linjerat") }
    var backgroundGraph: String { b("Graph", "Millimeter") }
    var backgroundIsometric: String { b("Isometric", "Isometriskt") }
    var backgroundColour: String { b("Colour", "Färg") }
    var backgroundBlack: String { b("Black", "Svart") }
    var backgroundNavy: String { b("Navy", "Marinblå") }
    var backgroundWhite: String { b("White", "Vit") }
    var backgroundCream: String { b("Cream", "Gräddvit") }
    var backgroundCustom: String { b("Custom colour", "Egen färg") }
    var backgroundHex: String { b("Hex colour", "Hexfärg") }
    var backgroundSpacing: String { b("Spacing", "Avstånd") }
    var backgroundSmall: String { b("Small", "Litet") }
    var backgroundMedium: String { b("Medium", "Mellan") }
    var backgroundLarge: String { b("Large", "Stort") }
    var backgroundLines: String { b("Lines", "Linjer") }
    var backgroundFaint: String { b("Faint", "Svaga") }
    var backgroundNormal: String { b("Normal", "Normala") }
    var backgroundStrong: String { b("Strong", "Starka") }
    var backgroundMajor: String { b("Major lines", "Tjockare linjer") }
    var backgroundMargin: String { b("Margin line", "Marginallinje") }
    var backgroundNote: String {
        b(
            "Saved with this board. New boards start with the last background you chose.",
            "Sparas med tavlan. Nya tavlor får den bakgrund du valde senast."
        )
    }
}
