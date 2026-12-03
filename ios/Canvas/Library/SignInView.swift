// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import SwiftUI

/// Sign-in (docs/PLAN.md §5 "Accounts"): type your email, get a 6-digit code
/// by email, type the code. The same two steps create the account the first
/// time. The twin of web/src/app/_components/SignIn.tsx.
struct SignInView: View {
    let sessionEnded: Bool
    @ObservedObject private var model = AppModel.shared
    @State private var email = ""
    @State private var code = ""
    @State private var step = Step.email
    @State private var busy = false
    @State private var error: String?
    @Environment(\.openURL) private var openURL

    private enum Step { case email, code }

    private var address: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var digits: String { String(code.filter { $0.isASCII && $0.isNumber }.prefix(6)) }
    private let strings = Strings.current

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Altu Draw")
                    .font(.canvas(size: Tokens.Font.Size.body, weight: .bold))
                    .foregroundStyle(Color(Tokens.Color.white))
                    .accessibilityIdentifier("sign-header")
                Spacer()
            }
            .padding(.horizontal, LibraryMetrics.headerPaddingX)
            .padding(.vertical, LibraryMetrics.headerPaddingY)
            .frame(minHeight: 60)
            .background(Color(Tokens.Color.panelBackground).ignoresSafeArea(edges: [.top, .horizontal]))
            ScrollView {
                card
                    .padding(.horizontal, 16)
                    .padding(.vertical, 24)
                    .frame(maxWidth: .infinity)
                    .containerRelativeFrame(.vertical, alignment: .center) { length, _ in max(length, 0) }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Color(Tokens.Color.libraryBackground).ignoresSafeArea())
        .background(PageMarker(identifier: "sign-in-page"))
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(step == .email ? "Sign in" : "Enter the code")
                .font(.canvas(size: 20, weight: .bold))
                .foregroundStyle(Color(LibraryMetrics.ink))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("sign-title")
            if step == .email { emailStep } else { codeStep }
        }
        .padding(24 + 1)
        .frame(maxWidth: 400, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Tokens.Radius.card)
                .fill(Color(Tokens.Color.white))
                .strokeBorder(Color(LibraryMetrics.line), lineWidth: 1)
        )
        .shadow(Tokens.Shadow.dialog)
    }

    @ViewBuilder private var emailStep: some View {
        signText(Text(
            sessionEnded
                ? "You were signed out. Sign in again to carry on — what you drew on this device is still here."
                : "Your boards are saved to your account and open on every device you sign in on."
        ))
        .accessibilityIdentifier("sign-text")
        field("Email") {
            FocusedField(
                text: $email, font: .canvas(size: 16), colour: UIColor(Color(LibraryMetrics.ink)), placeholder: "you@example.com",
                keyboard: .emailAddress, content: .emailAddress, label: "Email", identifier: "sign-email",
                onSubmit: { if !address.isEmpty, !busy { send() } }
            )
        }
        problem
        if AppConfig.termsURL != nil || AppConfig.privacyURL != nil { terms }
        submit(busy ? "Sending…" : "Email me a code", disabled: address.isEmpty || busy, action: send)
        HStack(spacing: 4) {
            Text("Altu Draw is open source.").foregroundStyle(Color(LibraryMetrics.inkSoft))
            Button { openURL(AppConfig.sourceURL) } label: {
                Text("Source code").fontWeight(.bold).foregroundStyle(Color(Tokens.Color.accentBase))
            }
            .buttonStyle(PlainPress())
            .accessibilityIdentifier("sign-source")
            .accessibilityValue(AppConfig.sourceURL.absoluteString)
        }
        .font(.canvas(size: 12.8))
    }

    @ViewBuilder private var codeStep: some View {
        signText(Text("We sent a 6-digit code to ") + Text(address).fontWeight(.bold).foregroundColor(Color(LibraryMetrics.ink))
            + Text(". It works for 15 minutes."))
            .accessibilityIdentifier("sign-text")
        field("Code") {
            FocusedField(
                text: $code, font: .canvas(size: 22.4, weight: .heavy), colour: UIColor(Color(LibraryMetrics.ink)), placeholder: "000000",
                keyboard: .numberPad, content: .oneTimeCode, alignment: .center, kerning: 6.72, label: "Code", identifier: "sign-code",
                filter: { String($0.filter { $0.isASCII && $0.isNumber }.prefix(6)) },
                onSubmit: { if digits.count == 6, !busy { verify() } }
            )
        }
        .id("code")
        problem
        submit(busy ? "Signing in…" : "Sign in", disabled: digits.count != 6 || busy, action: verify)
        Button {
            error = nil
            step = .email
        } label: {
            Text("Use another email").font(.canvas(size: Tokens.Font.Size.body, weight: .bold)).foregroundStyle(Color(Tokens.Color.accentBase))
        }
        .buttonStyle(PlainPress())
        .accessibilityIdentifier("sign-back")
    }

    private func signText(_ text: Text) -> some View {
        text
            .font(.canvas(size: Tokens.Font.Size.body))
            .lineHeight(1.45, size: Tokens.Font.Size.body)
            .foregroundStyle(Color(LibraryMetrics.inkSoft))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func field<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.canvas(size: 13.6, weight: .bold)).foregroundStyle(Color(LibraryMetrics.ink)).accessibilityHidden(true)
            content()
                .padding(.horizontal, 12)
                .frame(height: 44)
                .background(
                    RoundedRectangle(cornerRadius: Tokens.Radius.control)
                        .fill(Color(Tokens.Color.white))
                        .strokeBorder(Color(LibraryMetrics.line), lineWidth: 1)
                )
        }
    }

    @ViewBuilder private var problem: some View {
        if let error {
            Text(error)
                .font(.canvas(size: 14.4, weight: .semibold))
                .foregroundStyle(Color(Tokens.Color.libraryDanger))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("sign-error")
        }
    }

    /// The terms line (checklist §H1): shown when the build names the
    /// service's terms (Altu's hosted service; a self-hosted build its own).
    private var terms: some View {
        var line = AttributedString()
        for part in strings.signInTerms {
            switch part {
            case .text(let text):
                line += AttributedString(text)
            case .terms(let text), .privacy(let text):
                var link = AttributedString(text)
                let url: URL? = { if case .terms = part { return AppConfig.terms(Lang.current) } else { return AppConfig.privacy(Lang.current) } }()
                if let url {
                    link.link = url
                    link.foregroundColor = Color(Tokens.Color.accentBase)
                    link.font = .canvas(size: 13.12, weight: .bold)
                }
                line += link
            }
        }
        return Text(line)
            .font(.canvas(size: 13.12))
            .lineHeight(1.45, size: 13.12)
            .foregroundStyle(Color(LibraryMetrics.inkSoft))
            .tint(Color(Tokens.Color.accentBase))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("sign-in-terms")
    }

    private func submit(_ title: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.canvas(size: Tokens.Font.Size.body, weight: .bold))
                .foregroundStyle(Color(Tokens.Color.white))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(RoundedRectangle(cornerRadius: Tokens.Radius.control).fill(Color(Tokens.Color.accentBase)))
                .contentShape(Rectangle())
        }
        .buttonStyle(PlainPress())
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1)
        .accessibilityIdentifier("sign-submit")
    }

    private func send() {
        guard let auth = model.store?.auth else { return }
        let to = address
        busy = true
        error = nil
        Task {
            let problem = await auth.sendCode(to)
            busy = false
            if let problem {
                error = friendlyAuthMessage(problem)
                return
            }
            code = ""
            step = .code
        }
    }

    private func verify() {
        guard let auth = model.store?.auth else { return }
        let to = address
        let typed = digits
        busy = true
        error = nil
        Task {
            let problem = await auth.verifyCode(to, typed)
            busy = false
            if let problem { error = friendlyAuthMessage(problem) }
        }
    }
}
