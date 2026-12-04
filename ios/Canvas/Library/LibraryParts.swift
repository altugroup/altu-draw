// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import SwiftUI
import UIKit

/// The numbers of the library's pages (web: library.module.css and
/// account.module.css; 1rem is 16 px).
enum LibraryMetrics {
    static let headerPaddingX = 20.0
    static let headerPaddingY = 12.0
    static let headerGap = 12.0
    static let crumbFont = 16.8
    static let crumbPaddingX = 8.0
    static let crumbPaddingY = 6.0
    static let actionsGap = 8.0
    static let buttonHeight = 36.0
    static let buttonPaddingX = 14.0
    static let buttonGap = 6.0
    static let buttonIcon = 17.0
    static let trashFont = 14.4
    static let mainPaddingTop = 24.0
    static let mainPaddingBottom = 32.0
    static let cardMin = 200.0
    static let cardGap = 18.0
    static let cardMinNarrow = 150.0
    static let cardGapNarrow = 12.0
    static let footerHeight = 46.0
    static let menuButton = 32.0
    static let folderIcon = 44.0
    static let dialogWidth = 420.0
    static let dialogPadding = 20.0
    static let dialogTitle = 17.6
    static let trashWidth = 860.0
    static let ink = Tokens.Color.brandNavy
    static let inkSoft = Tokens.Color.libraryInkSoft
    static let line = Tokens.Color.libraryLine
    static let backdrop = RGBA(0x0e1020, alpha: 0.45)
    static let menuBorder = RGBA(0x333b61, alpha: 0.12)
    static let menuShadow = ShadowToken(x: 0, y: 12, blur: 32, spread: 0, color: RGBA(0x0e1020, alpha: 0.18))
    static let menuHover = RGBA(0x333b61, alpha: 0.06)
    static let menuTriggerOn = RGBA(0x333b61, alpha: 0.08)
    static let badgeFill = RGBA(0x333b61, alpha: 0.1)
    static let syncLine = RGBA(0x94dede, alpha: 0.25)
    static let brandMark = 30.0
    static let brandFont = 19.2
    static let brandGap = 10.0
    static let emptyMark = 72.0
}

/// The Altu Draw mark: the app icon's yellow squiggle on a navy rounded
/// square (web: BrandMark.tsx, drawn from web/src/app/icon.svg).
struct BrandMark: View {
    var size = LibraryMetrics.brandMark

    /// The squiggle in the icon's 1024 × 1024 box (also the sign-in page's
    /// benefit marks and the stroke over its picture).
    struct Squiggle: Shape {
        func path(in rect: CGRect) -> Path {
            let k = rect.width / 1024
            func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: rect.minX + x * k, y: rect.minY + y * k) }
            var path = Path()
            path.move(to: p(224, 692))
            path.addCurve(to: p(586, 372), control1: p(328, 456), control2: p(464, 320))
            path.addCurve(to: p(640, 650), control1: p(698, 420), control2: p(558, 638))
            path.addCurve(to: p(800, 516), control1: p(704, 659), control2: p(760, 560))
            return path
        }
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 224 / 1024, style: .circular).fill(Color(Tokens.Color.brandNavy))
            Squiggle()
                .stroke(Color(Tokens.Color.brandYellow), style: StrokeStyle(lineWidth: size * 96 / 1024, lineCap: .round, lineJoin: .round))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The library's three buttons (`.primary`, `.secondary`, `.destructive`):
/// 36 px high, bold, an optional 17 px icon before the text. Primary is
/// brand yellow with navy text.
struct LibraryButton: View {
    enum Kind { case primary, secondary, destructive }

    let kind: Kind
    let title: String
    var icon: CanvasIcon?
    var iconSize = LibraryMetrics.buttonIcon
    /// What a secondary button is drawn in (it takes its surroundings' colour).
    var tint = LibraryMetrics.ink
    /// Icon only (the web's narrow header).
    var compact = false
    var identifier: String?
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let text: RGBA = kind == .secondary ? tint : kind == .primary ? Tokens.Color.brandNavy : Tokens.Color.white
        Button(action: action) {
            HStack(spacing: LibraryMetrics.buttonGap) {
                if let icon { IconGlyph(icon: icon, size: iconSize) }
                if !compact || icon == nil {
                    Text(title).font(.canvas(size: Tokens.Font.Size.body, weight: .bold)).lineLimit(1)
                }
            }
            .foregroundStyle(Color(text))
            .padding(.horizontal, compact ? 10 : LibraryMetrics.buttonPaddingX)
            .frame(minHeight: LibraryMetrics.buttonHeight)
            .background(
                RoundedRectangle(cornerRadius: Tokens.Radius.control)
                    .fill(kind == .primary ? Color(Tokens.Color.brandYellow) : kind == .destructive ? Color(Tokens.Color.libraryDanger) : .clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Tokens.Radius.control)
                    .strokeBorder(kind == .secondary ? Color(text) : .clear, lineWidth: 1)
            )
            .opacity(kind == .secondary ? 0.85 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainPress())
        .opacity(enabled ? 1 : 0.4)
        .accessibilityLabel(title)
        .accessibilityIdentifier(identifier ?? "")
    }
}

/// A dialog over the page (the web's `Modal`): a white card in the middle,
/// the page dimmed behind it; a tap outside it closes.
struct LibraryModal<Content: View>: View {
    let title: String
    var identifier = "library-dialog"
    let onClose: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color(LibraryMetrics.backdrop)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onClose)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .font(.canvas(size: LibraryMetrics.dialogTitle, weight: .bold))
                        .foregroundStyle(Color(LibraryMetrics.ink))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 12)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("dialog-title")
                    content()
                }
                .padding(LibraryMetrics.dialogPadding)
                .frame(width: min(LibraryMetrics.dialogWidth, proxy.size.width - 32), alignment: .leading)
                .frame(maxHeight: min(560, proxy.size.height - 48), alignment: .top)
                .fixedSize(horizontal: false, vertical: true)
                .background(RoundedRectangle(cornerRadius: Tokens.Radius.card).fill(Color(Tokens.Color.white)))
                .shadow(Tokens.Shadow.dialog)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(identifier)
                .accessibilityAddTraits(.isModal)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }
}

/// A dialog's text (`.dialogText`).
struct DialogText: View {
    let text: String
    var identifier = "dialog-text"

    var body: some View {
        Text(text)
            .font(.canvas(size: Tokens.Font.Size.body))
            .lineHeight(1.45, size: Tokens.Font.Size.body)
            .foregroundStyle(Color(LibraryMetrics.inkSoft))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(identifier)
    }
}

/// A dialog's buttons, at the right (`.dialogActions`).
struct DialogActions<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            content()
        }
        .padding(.top, 18)
    }
}

/// A full page with a heading, a sentence and one way on (the web's
/// `.notice` page: a board that is gone or cannot be opened).
struct NoticePage: View {
    let title: String
    let text: String
    let link: String
    let action: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Text(title)
                .font(.canvas(size: 32, weight: .bold))
                .foregroundStyle(Color(LibraryMetrics.ink))
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("notice-title")
            Text(text)
                .font(.canvas(size: Tokens.Font.Size.body))
                .lineHeight(1.45, size: Tokens.Font.Size.body)
                .foregroundStyle(Color(LibraryMetrics.inkSoft))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
                .accessibilityIdentifier("notice-text")
            Button(action: action) {
                Text(link).font(.canvas(size: Tokens.Font.Size.body, weight: .bold)).foregroundStyle(Color(Tokens.Color.accentBase))
                    .frame(minHeight: 36).contentShape(Rectangle())
            }
            .buttonStyle(PlainPress())
            .accessibilityIdentifier("notice-link")
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(Tokens.Color.libraryBackground).ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("notice-page")
    }
}

/// A one-line text field that starts focused with its text selected, ends on
/// Return or when focus leaves, and gives up on Escape (the web's
/// `RenameField`, and the sign-in fields' Return).
struct FocusedField: UIViewRepresentable {
    @Binding var text: String
    var font = UIFont.systemFont(ofSize: 16)
    var colour = UIColor.black
    var placeholder = ""
    var keyboard = UIKeyboardType.default
    var content: UITextContentType?
    var alignment = NSTextAlignment.natural
    var selectAll = false
    var focus = true
    var kerning = 0.0
    var label = ""
    var identifier = ""
    /// Keep only these characters, and at most `limit` of them.
    var filter: ((String) -> String)?
    var onSubmit: () -> Void = {}
    var onEnd: () -> Void = {}
    var onEscape: () -> Void = {}

    final class Field: UITextField {
        var onEscape: () -> Void = {}

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            if presses.contains(where: { $0.key?.keyCode == .keyboardEscape }) {
                onEscape()
                return
            }
            super.pressesBegan(presses, with: event)
        }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: FocusedField
        var focused = false

        init(_ parent: FocusedField) {
            self.parent = parent
        }

        @objc func changed(_ field: UITextField) {
            var value = field.text ?? ""
            if let filter = parent.filter {
                let kept = filter(value)
                if kept != value {
                    value = kept
                    field.text = kept
                }
            }
            parent.text = value
        }

        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            parent.onSubmit()
            return false
        }

        func textFieldDidBeginEditing(_ field: UITextField) {
            if parent.selectAll { DispatchQueue.main.async { field.selectAll(nil) } }
        }

        func textFieldDidEndEditing(_ field: UITextField) {
            parent.onEnd()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> Field {
        let field = Field()
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        field.autocorrectionType = .no
        field.autocapitalizationType = keyboard == .default ? .sentences : .none
        field.spellCheckingType = .no
        field.keyboardType = keyboard
        field.textContentType = content
        field.returnKeyType = .done
        field.borderStyle = .none
        field.backgroundColor = .clear
        field.tintColor = UIColor(Color(Tokens.Color.accentBase))
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.accessibilityIdentifier = identifier
        field.accessibilityLabel = label
        return field
    }

    func updateUIView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        field.onEscape = onEscape
        if field.text != text { field.text = text }
        field.font = font
        field.textColor = colour
        field.textAlignment = alignment
        field.attributedPlaceholder = NSAttributedString(
            string: placeholder, attributes: [.foregroundColor: UIColor(Color(Tokens.Color.libraryInkSoft)).withAlphaComponent(0.7), .font: font]
        )
        if kerning != 0 { field.defaultTextAttributes[.kern] = kerning }
        if focus, !context.coordinator.focused {
            context.coordinator.focused = true
            DispatchQueue.main.async { field.becomeFirstResponder() }
        }
    }
}

/// A page's or a region's name for the UI tests, as an element of its own
/// behind the content. (An identifier on the container itself replaces the
/// identifiers of the containers inside it.) Debug builds only: VoiceOver
/// has no use for an empty element.
struct PageMarker: View {
    let identifier: String

    var body: some View {
        #if DEBUG
        Color.clear
            .accessibilityElement()
            .accessibilityIdentifier(identifier)
            .allowsHitTesting(false)
        #else
        Color.clear
        #endif
    }
}

extension UIFont {
    /// Hanken Grotesk at a size and CSS weight, for UIKit controls.
    static func canvas(size: Double, weight: UIFont.Weight = .regular) -> UIFont {
        let descriptor = UIFontDescriptor(fontAttributes: [
            .family: Tokens.Font.family, .traits: [UIFontDescriptor.TraitKey.weight: weight],
        ])
        return UIFont(descriptor: descriptor, size: size)
    }
}

/// Where a view is in the page, for a panel placed next to it.
struct FramesKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

extension View {
    func noteFrame(_ name: String, in space: String) -> some View {
        background(GeometryReader { proxy in
            Color.clear.preference(key: FramesKey.self, value: [name: proxy.frame(in: .named(space))])
        })
    }
}
