// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import SwiftUI
import UIKit

/// The numbers of Settings and the paywall sheet (web: settings.module.css; 1rem is 16 px).
enum SettingsMetrics {
    static let width = 520.0
    static let title = 19.2
    static let sectionTitle = 15.2
    static let text = 14.4
    static let small = 13.12
    static let note = 13.6
    static let status = 14.08
    static let planPrice = 19.2
    static let cta = 16.0
}

/// A light dialog over the library or a board (the web's `Modal`): a title
/// with a close button, and a body that scrolls when it is taller than the
/// window. A tap outside it closes. The web centres its dialogs; here they
/// sit in the upper part of the window, clear of the on-screen keyboard.
struct SettingsModal<Content: View>: View {
    let title: String
    let closeLabel: String
    let identifier: String
    let onClose: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        GeometryReader { proxy in
            // The dialog sits in the upper part of the window and stays where
            // it is when the keyboard comes: its fields are above the
            // keyboard in both orientations, and nothing jumps while typing.
            let top = max(16, proxy.size.height * 0.08)
            ZStack(alignment: .top) {
                Color(LibraryMetrics.backdrop)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onClose)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 12) {
                        Text(title)
                            .font(.canvas(size: SettingsMetrics.title, weight: .bold))
                            .foregroundStyle(Color(LibraryMetrics.ink))
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("\(identifier)-title")
                        Spacer(minLength: 0)
                        Button(action: onClose) {
                            IconGlyph(icon: .x, size: 18)
                                .foregroundStyle(Color(LibraryMetrics.inkSoft))
                                .frame(width: 34, height: 34)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PlainPress())
                        .accessibilityLabel(closeLabel)
                        .accessibilityIdentifier("\(identifier)-close")
                    }
                    .padding(EdgeInsets(top: 18, leading: 20, bottom: 12, trailing: 20))
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) { content() }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(EdgeInsets(top: 4, leading: 20, bottom: 22, trailing: 20))
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
                .frame(width: min(SettingsMetrics.width, proxy.size.width - 24), alignment: .leading)
                .frame(maxHeight: proxy.size.height - top - 16, alignment: .top)
                .fixedSize(horizontal: false, vertical: true)
                .background(RoundedRectangle(cornerRadius: Tokens.Radius.card).fill(Color(Tokens.Color.white)))
                .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.card))
                .shadow(Tokens.Shadow.dialog)
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(.isModal)
                .padding(.top, top)
                PageMarker(identifier: identifier).frame(width: 1, height: 1)
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
        }
        .ignoresSafeArea(.keyboard)
    }
}

/// One part of Settings: its heading and what is under it (`.section`).
struct SettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.canvas(size: SettingsMetrics.sectionTitle, weight: .bold))
                .foregroundStyle(Color(LibraryMetrics.ink))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("settings-section")
            content()
        }
    }
}

/// `.text`, `.small`, `.error`, `.ok`.
struct SettingsText: View {
    enum Kind { case text, small, error, ok }

    let text: String
    var kind = Kind.text
    var identifier = ""

    var body: some View {
        let size = kind == .text ? SettingsMetrics.text : kind == .small ? SettingsMetrics.small : SettingsMetrics.status
        Text(text)
            .font(.canvas(size: size, weight: kind == .error ? .semibold : kind == .ok ? .bold : .regular))
            .lineHeight(1.45, size: size)
            .foregroundStyle(Color(kind == .error ? Tokens.Color.libraryDanger : kind == .ok ? LibraryMetrics.ink : LibraryMetrics.inkSoft))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(identifier)
    }
}

/// One line of `.facts`: what it is, and its value in bold.
struct SettingsFact: View {
    let name: String
    let value: String
    let identifier: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(name)
                .font(.canvas(size: SettingsMetrics.text))
                .foregroundStyle(Color(LibraryMetrics.inkSoft))
                .frame(width: 96, alignment: .leading)
                .accessibilityIdentifier("\(identifier)-label")
            Text(value)
                .font(.canvas(size: SettingsMetrics.text, weight: .bold))
                .foregroundStyle(Color(LibraryMetrics.ink))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(identifier)
        }
    }
}

/// `.button`, `.primary`, `.danger` and `.dangerLink`: 40 px high, bold 0.9rem.
struct SettingsButton: View {
    enum Kind { case plain, primary, danger, dangerLink, link }

    let title: String
    var kind = Kind.plain
    var tall = false
    var wide = false
    /// What the button leads to, for a link (read by VoiceOver and the UI tests).
    var value = ""
    let identifier: String
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let filled = kind == .primary || kind == .danger
        let colour: RGBA = filled ? Tokens.Color.white : kind == .dangerLink ? Tokens.Color.libraryDanger : kind == .link ? Tokens.Color.accentBase : LibraryMetrics.ink
        let bare = kind == .dangerLink || kind == .link
        Button(action: action) {
            Text(title)
                .font(.canvas(size: tall ? SettingsMetrics.cta : SettingsMetrics.text, weight: .bold))
                .foregroundStyle(Color(colour))
                .multilineTextAlignment(.center)
                .padding(.horizontal, bare ? 0 : 14)
                .padding(.vertical, bare ? 0 : 6)
                .frame(maxWidth: wide ? .infinity : nil, minHeight: bare ? 30 : tall ? 48 : 40)
                .background(
                    RoundedRectangle(cornerRadius: Tokens.Radius.control)
                        .fill(kind == .primary ? Color(Tokens.Color.accentBase) : kind == .danger ? Color(Tokens.Color.libraryDanger) : .clear)
                )
                .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.control).strokeBorder(kind == .plain ? Color(LibraryMetrics.line) : .clear, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(PlainPress())
        .opacity(enabled ? 1 : 0.5)
        .accessibilityLabel(title)
        .accessibilityValue(value)
        .accessibilityAddTraits(kind == .link ? .isLink : [])
        .accessibilityIdentifier(identifier)
    }
}

/// A labelled one-line field (`.label` over `.input`).
struct SettingsField: View {
    let label: String
    @Binding var text: String
    var code = false
    let identifier: String
    var onSubmit: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.canvas(size: SettingsMetrics.note, weight: .bold))
                .foregroundStyle(Color(LibraryMetrics.ink))
            FocusedField(
                text: $text, font: code ? .canvas(size: 20.8, weight: .heavy) : .canvas(size: 16), colour: UIColor(Color(LibraryMetrics.ink)),
                placeholder: code ? "000000" : "", keyboard: code ? .numberPad : .emailAddress, content: code ? .oneTimeCode : .emailAddress,
                alignment: code ? .center : .natural, kerning: code ? 4 : 0, label: label, identifier: identifier,
                filter: code ? { String($0.filter(\.isNumber).prefix(6)) } : nil, onSubmit: onSubmit
            )
            .padding(.horizontal, 12)
            .frame(height: 42)
            .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.control).strokeBorder(Color(LibraryMetrics.line), lineWidth: 1))
        }
    }
}

/// A row of buttons that wraps (`.row`).
struct SettingsRow<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { content() }
            VStack(alignment: .leading, spacing: 8) { content() }
        }
    }
}

/// The system's share sheet for a file the app made (an export).
enum ShareSheet {
    @MainActor
    static func present(_ url: URL, done: @escaping () -> Void) {
        guard let root = AppStorefront.scene?.keyWindow?.rootViewController else {
            done()
            return
        }
        var top = root
        while let next = top.presentedViewController { top = next }
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.completionWithItemsHandler = { _, _, _, _ in done() }
        sheet.popoverPresentationController?.sourceView = top.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
        sheet.popoverPresentationController?.permittedArrowDirections = []
        top.present(sheet, animated: true)
    }
}
