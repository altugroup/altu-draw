// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import SwiftUI

// SwiftUI views of the generated tokens (CanvasEngine/Tokens.generated.swift).

extension Color {
    init(_ token: RGBA) {
        self.init(.sRGB, red: token.red, green: token.green, blue: token.blue, opacity: token.alpha)
    }
}

extension Font {
    /// Hanken Grotesk, bundled in Resources/Fonts, at a token size and weight.
    static func canvas(size: Double, weight: Font.Weight = .regular) -> Font {
        .custom(Tokens.Font.family, fixedSize: size).weight(weight)
    }
}

extension View {
    func shadow(_ token: ShadowToken) -> some View {
        // CSS blur is twice the radius SwiftUI expects. One shadow for the
        // whole box, as a CSS box-shadow: without the group each view inside
        // casts its own, onto the box's background.
        compositingGroup().shadow(color: Color(token.color), radius: token.blur / 2, x: token.x, y: token.y)
    }
}

extension Image {
    /// A lucide icon from Icons.xcassets, tinted by `foregroundStyle`.
    init(_ icon: CanvasIcon) {
        self.init(icon.rawValue)
    }
}
