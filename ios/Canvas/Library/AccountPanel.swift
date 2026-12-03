// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import SwiftUI

/// Whether everything has reached the account (the web's `SaveState`).
enum SaveState: String {
    case saved, waiting, offline

    init(_ state: AppState) {
        self = state.pending == 0 ? .saved : state.blocked != nil ? .offline : .waiting
    }

    var dot: RGBA {
        switch self {
        case .saved: return Tokens.Color.statusSuccess
        case .offline: return Tokens.Color.statusDanger
        case .waiting: return Tokens.Color.brandYellow
        }
    }

    var text: RGBA {
        switch self {
        case .saved: return Tokens.Color.statusSuccess
        case .offline: return Tokens.Color.statusDangerText
        case .waiting: return Tokens.Color.brandYellow
        }
    }

    func status(pending: Int) -> String {
        switch self {
        case .saved: return "All changes saved to your account."
        case .offline: return "Offline. \(pending) \(pending == 1 ? "change is" : "changes are") kept on this device and sent when you reconnect."
        case .waiting: return "Saving \(pending) \(pending == 1 ? "change" : "changes")…"
        }
    }
}

/// The account icon with its 7 px dot: its top-right corner 2 px above and
/// 3 px right of the icon's (account.module.css `.accountDot`).
struct AccountGlyph: View {
    let state: SaveState

    var body: some View {
        IconGlyph(icon: .circleUser)
            .overlay(alignment: .topTrailing) {
                Circle()
                    .fill(Color(state.dot))
                    .frame(width: 7, height: 7)
                    .background(Circle().fill(Color(Tokens.Color.panelBackground)).padding(-2))
                    .offset(x: 3, y: -2)
            }
    }
}

/// The account button of the library's header: 34 × 34, the toolbar's look.
struct AccountButton: View {
    @ObservedObject private var model = AppModel.shared
    let open: Bool
    let action: () -> Void

    var body: some View {
        let state = SaveState(model.state)
        Button(action: action) {
            AccountGlyph(state: state)
                .frame(width: Tokens.Size.toolbarButton, height: Tokens.Size.toolbarButton)
                .modifier(ControlLook(on: open))
        }
        .buttonStyle(PlainPress())
        .accessibilityLabel("Account")
        .accessibilityIdentifier("account-button")
        .accessibilityValue(state.rawValue + (open ? ", expanded" : ""))
    }
}

/// The account panel (spec §14.6): who is signed in, whether everything has
/// reached the server, the source code link and sign-out. The twin of
/// web/src/app/_components/AccountButton.tsx.
struct AccountPanel: View {
    @ObservedObject private var model = AppModel.shared
    /// The window's width, for the panel's own (min(300, width − 32)).
    let windowWidth: Double
    let close: () -> Void
    @State private var confirming = Confirming.no
    @State private var checking = false
    @State private var leaving = false
    @Environment(\.openURL) private var openURL

    private enum Confirming { case no, plain, unsaved }

    private let strings = Strings.current

    var body: some View {
        let state = SaveState(model.state)
        let pending = model.state.pending
        let failed = model.state.failed
        let width = min(300, windowWidth - 32)
        LookProbe.note("account-panel", [
            "width": width, "padding": 14.0, "gap": 10.0, "heading": Tokens.Color.panelTextStrong.css, "headingFont": 13.6,
            "headingWeight": 700.0, "state": state.rawValue, "source": AppConfig.sourceURL.absoluteString,
        ])
        return VStack(alignment: .leading, spacing: 10) {
            Text("Signed in as")
                .font(.canvas(size: 13.6, weight: .bold))
                .foregroundStyle(Color(Tokens.Color.panelTextStrong))
                .accessibilityIdentifier("account-heading")
            Text(model.state.user?.email.isEmpty == false ? model.state.user!.email : "your account")
                .font(.canvas(size: 15.2, weight: .bold))
                .foregroundStyle(Color(Tokens.Color.white))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("account-email")
            status(state.status(pending: pending), colour: state.text)
                .accessibilityIdentifier("save-state")
                .accessibilityValue(state.rawValue)
            if failed > 0 {
                status("\(failed) \(failed == 1 ? "change" : "changes") could not be saved to your account.", colour: Tokens.Color.statusDangerText)
                    .accessibilityIdentifier("save-failed")
            }
            Text("Your boards are saved to your account and open on every device you sign in on. This device keeps a copy, so you can keep working offline.")
                .font(.canvas(size: 12.48))
                .lineHeight(1.4, size: 12.48)
                .foregroundStyle(Color(Tokens.Color.panelTextMuted))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("account-hint")
            button("\(strings.settings)…", wide: true, identifier: "open-settings") {
                close()
                model.openSettings(.account)
            }
            Button { openURL(AppConfig.sourceURL) } label: {
                Text("Source code")
                    .font(.canvas(size: 13.12, weight: .semibold))
                    .underline()
                    .foregroundStyle(Color(Tokens.Color.panelText))
            }
            .buttonStyle(PlainPress())
            // Opens in the browser, outside the app (the web's new tab).
            .accessibilityAddTraits(.isLink)
            .accessibilityValue(AppConfig.sourceURL.absoluteString)
            .accessibilityIdentifier("account-source")
            switch confirming {
            case .unsaved:
                status(strings.signOutUnsaved, colour: Tokens.Color.statusDangerText).accessibilityIdentifier("sign-out-unsaved")
                HStack(spacing: 8) {
                    button(strings.signOutExport, primary: true, identifier: "sign-out-export") {
                        confirming = .no
                        close()
                        model.openSettings(.export)
                    }
                    button(strings.signOutAnyway, identifier: "sign-out-anyway", action: signOut)
                }
                .disabled(leaving)
            case .plain:
                status("Signing out removes this device's copy of your boards.", colour: Tokens.Color.statusDangerText)
                    .accessibilityIdentifier("sign-out-warning")
                HStack(spacing: 8) {
                    button("Sign out", primary: true, identifier: "sign-out-confirm", action: signOut)
                    button("Cancel", identifier: "sign-out-cancel") { confirming = .no }
                }
                .disabled(leaving)
            case .no:
                button("Sign out…", wide: true, identifier: "sign-out", action: askSignOut).disabled(checking)
            }
        }
        .frame(width: width - 2 * 15, alignment: .leading)
        .modifier(PanelLook(padding: 14))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("account-panel")
        .accessibilityLabel("Account")
    }

    private func status(_ text: String, colour: RGBA) -> some View {
        Text(text)
            .font(.canvas(size: 12.48, weight: .semibold))
            .lineHeight(1.4, size: 12.48)
            .foregroundStyle(Color(colour))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func button(_ title: String, primary: Bool = false, wide: Bool = false, identifier: String, action: @escaping () -> Void) -> some View {
        AccountPanelButton(title: title, primary: primary, wide: wide, identifier: identifier, action: action)
    }

    /// Sends what can be sent, then asks: with a warning when something would be lost.
    private func askSignOut() {
        guard let store = model.store else { return }
        checking = true
        Task {
            let unsaved = await store.unsavedBeforeSignOut()
            checking = false
            confirming = unsaved > 0 ? .unsaved : .plain
        }
    }

    private func signOut() {
        guard let store = model.store else { return }
        leaving = true
        Task { await store.signOut() }
    }
}

/// `.accountPrimary` / `.accountSecondary`: 38 px high, bold 0.85rem.
private struct AccountPanelButton: View {
    let title: String
    let primary: Bool
    /// Alone on its line, a button is as wide as the panel (a flex column).
    let wide: Bool
    let identifier: String
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        LookProbe.note(identifier, [
            "height": 38.0, "paddingX": 14.0, "radius": Tokens.Radius.control, "font": 13.6, "weight": 700.0,
            "fill": (primary ? Tokens.Color.accentBase : Tokens.Color.panelInset).css,
        ])
        return Button(action: action) {
            Text(title)
                .font(.canvas(size: 13.6, weight: .bold))
                .foregroundStyle(Color(primary ? Tokens.Color.white : Tokens.Color.panelText))
                .padding(.horizontal, 14)
                .frame(maxWidth: wide ? .infinity : nil, minHeight: 38)
                .background(RoundedRectangle(cornerRadius: Tokens.Radius.control).fill(Color(primary ? Tokens.Color.accentBase : Tokens.Color.panelInset)))
                .contentShape(Rectangle())
        }
        .buttonStyle(PlainPress())
        .opacity(enabled ? 1 : 0.45)
        .accessibilityIdentifier(identifier)
    }
}
