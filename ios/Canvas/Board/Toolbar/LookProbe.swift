// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import SwiftUI
import UIKit

/// What the toolbar's views were last drawn with, for the UI tests.
///
/// XCUITest reads frames, labels and values, but no colour, radius, font or
/// hint. In Debug builds with the test bridge on, each control notes the
/// values it is drawing with — the same constants and resolved colours its
/// view code uses, at the moment `body` runs — under its accessibility
/// identifier. The bridge's `look-dump` element holds the notes as JSON
/// (Canvas/Debug/UITestBridge.swift). Release builds note nothing.
enum LookProbe {
    #if DEBUG
    static let isOn = UITestBridge.isOn
    private(set) static var notes: [String: [String: Any]] = [:]
    #endif

    /// Note what `id` is drawn with now; a later note for the same id replaces it.
    static func note(_ id: String, _ values: @autoclosure () -> [String: Any]) {
        #if DEBUG
        guard isOn else { return }
        notes[id] = values()
        #endif
    }
}

/// A control drawn as hovered without a pointer over it: the test bridge's
/// `hover` op sets it (Debug). Nothing sets it in a release build.
final class HoverOverride: ObservableObject {
    static let shared = HoverOverride()
    @Published var identifier: String?
}

extension RGBA {
    /// "#rrggbb", or "rgba(r, g, b, a)" when not opaque — as CSS prints it.
    var css: String {
        let r = Int((red * 255).rounded())
        let g = Int((green * 255).rounded())
        let b = Int((blue * 255).rounded())
        if alpha >= 1 { return String(format: "#%02x%02x%02x", r, g, b) }
        return "rgba(\(r), \(g), \(b), \(jsNumberString(alpha)))"
    }

    func opacity(_ alpha: Double) -> RGBA { RGBA(red: red, green: green, blue: blue, alpha: alpha) }
}

extension ShadowToken {
    /// "x y blur spread colour".
    var css: String { "\(jsNumberString(x)) \(jsNumberString(y)) \(jsNumberString(blur)) \(jsNumberString(spread)) \(color.css)" }
}

/// Transitions (spec §14.3): CSS `ease` over a token duration, and none with
/// reduced motion.
enum Motion {
    #if DEBUG
    /// `-uiTestReduceMotion YES`: XCUITest cannot reach the simulator's
    /// Reduce Motion setting, so the test bridge turns it on here.
    static let forcedReduce = UserDefaults.standard.bool(forKey: "uiTestReduceMotion")
    #else
    static let forcedReduce = false
    #endif

    /// Whether to leave transitions out, given the system's setting.
    static func reduced(_ system: Bool) -> Bool { system || forcedReduce }

    /// How long a transition takes: nothing with reduced motion.
    static func duration(_ duration: Double, reduced: Bool) -> Double { reduced ? 0 : duration }

    /// CSS `ease`, cubic-bezier(0.25, 0.1, 0.25, 1).
    static func ease(_ duration: Double, reduced: Bool) -> Animation? {
        reduced ? nil : .timingCurve(0.25, 0.1, 0.25, 1, duration: duration)
    }
}

extension Font.Weight {
    /// A CSS weight (500, 600, 700, 800).
    init(css: Double) {
        switch css {
        case ..<450: self = .regular
        case ..<550: self = .medium
        case ..<650: self = .semibold
        case ..<750: self = .bold
        case ..<850: self = .heavy
        default: self = .black
        }
    }
}

/// CSS `line-height` for a text in the UI font: the line box is
/// `multiple × size` tall, with the text in the middle of it.
struct LineHeight: ViewModifier {
    let size: Double
    let multiple: Double

    /// The font's own line height at this size.
    private var natural: Double {
        Double(UIFont(name: Tokens.Font.family, size: size)?.lineHeight ?? UIFont.systemFont(ofSize: size).lineHeight)
    }

    func body(content: Content) -> some View {
        let extra = size * multiple - natural
        content
            .lineSpacing(max(0, extra))
            .padding(.vertical, extra / 2)
    }
}

extension View {
    func lineHeight(_ multiple: Double, size: Double) -> some View { modifier(LineHeight(size: size, multiple: multiple)) }
}
