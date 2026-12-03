// SPDX-License-Identifier: AGPL-3.0-or-later

import CoreGraphics
import Foundation

/// The colour strings the engine's draw lists carry: `#rgb`, `#rgba`,
/// `#rrggbb`, `#rrggbbaa` (any case) and `rgb(r, g, b)` / `rgba(r, g, b, a)`.
/// All are sRGB, as on the web canvas.
public struct CSSColor: Equatable, Sendable {
    public var r: Double
    public var g: Double
    public var b: Double
    public var a: Double

    public init(r: Double, g: Double, b: Double, a: Double = 1) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    public static let transparent = CSSColor(r: 0, g: 0, b: 0, a: 0)

    public init?(_ text: String) {
        let value = text.trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("#") {
            let hex = Array(value.utf8.dropFirst())
            var digits: [Double] = []
            for unit in hex {
                switch unit {
                case 0x30...0x39: digits.append(Double(unit - 0x30))
                case 0x61...0x66: digits.append(Double(unit - 0x61 + 10))
                case 0x41...0x46: digits.append(Double(unit - 0x41 + 10))
                default: return nil
                }
            }
            switch digits.count {
            case 3, 4:
                let v: [Double] = digits.map { ($0 * 17) / 255 }
                self.init(r: v[0], g: v[1], b: v[2], a: v.count == 4 ? v[3] : 1)
            case 6, 8:
                var v: [Double] = []
                for index in stride(from: 0, to: digits.count, by: 2) {
                    let byte: Double = digits[index] * 16 + digits[index + 1]
                    v.append(byte / 255)
                }
                self.init(r: v[0], g: v[1], b: v[2], a: v.count == 4 ? v[3] : 1)
            default: return nil
            }
            return
        }
        let lower = value.lowercased()
        guard lower.hasPrefix("rgb"), let open = lower.firstIndex(of: "("), lower.hasSuffix(")") else { return nil }
        let parts = lower[lower.index(after: open)..<lower.index(before: lower.endIndex)]
            .split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == 3 || parts.count == 4, !parts.contains(nil) else { return nil }
        let v = parts.map { $0! }
        self.init(r: v[0] / 255, g: v[1] / 255, b: v[2] / 255, a: v.count == 4 ? Swift.min(1, Swift.max(0, v[3])) : 1)
    }

    public static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    public var cgColor: CGColor {
        CGColor(colorSpace: CSSColor.sRGB, components: [CGFloat(r), CGFloat(g), CGFloat(b), CGFloat(a)])!
    }
}
