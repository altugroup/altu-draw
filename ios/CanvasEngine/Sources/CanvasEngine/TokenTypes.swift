// SPDX-License-Identifier: AGPL-3.0-or-later

/// A colour as plain numbers, 0–1 per channel, so the engine needs no UIKit.
public struct RGBA: Equatable, Hashable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// `RGBA(0x333b61)`, optionally with an alpha.
    public init(_ hex: UInt32, alpha: Double = 1) {
        self.init(
            red: Double((hex >> 16) & 0xff) / 255,
            green: Double((hex >> 8) & 0xff) / 255,
            blue: Double(hex & 0xff) / 255,
            alpha: alpha
        )
    }

    /// Parses "#rrggbb" (any case), as board items and the palette store colours.
    public init?(hex string: String) {
        guard string.count == 7, string.hasPrefix("#"),
              let value = UInt32(string.dropFirst(), radix: 16)
        else { return nil }
        self.init(value)
    }

    /// "#rrggbb" in lower case; the alpha is not included.
    public var hexString: String {
        func channel(_ value: Double) -> String {
            let byte = Int((value * 255).rounded())
            return (byte < 16 ? "0" : "") + String(byte, radix: 16)
        }
        return "#" + channel(red) + channel(green) + channel(blue)
    }
}

/// A box shadow, in points, as CSS writes it.
public struct ShadowToken: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let blur: Double
    public let spread: Double
    public let color: RGBA

    public init(x: Double, y: Double, blur: Double, spread: Double, color: RGBA) {
        self.x = x
        self.y = y
        self.blur = blur
        self.spread = spread
        self.color = color
    }
}

/// A slider's range (brush size, opacity).
public struct TokenRange: Equatable, Sendable {
    public let defaultValue: Double
    public let min: Double
    public let max: Double
    public let step: Double

    public init(defaultValue: Double, min: Double, max: Double, step: Double) {
        self.defaultValue = defaultValue
        self.min = min
        self.max = max
        self.step = step
    }

    public func clamp(_ value: Double) -> Double {
        Swift.min(max, Swift.max(min, value))
    }
}
