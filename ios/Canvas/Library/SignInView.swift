// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import SwiftUI
import UIKit

/// Sign-in (docs/PLAN.md §5 "Accounts"; spec §17.1): type your email, get a
/// 6-digit code by email, type the code. The same two steps create the
/// account the first time. The twin of web/src/app/_components/SignIn.tsx.
///
/// Where the build offers them (AUTH_PROVIDERS), "Sign in with Apple" and
/// "Sign in with Google" stand above the email field as the main way in
/// (SocialSignIn.swift). Nothing is asked of Apple or Google until one is
/// pressed.
///
/// The page is a split in landscape: the product (headline, three benefits,
/// a picture of a board) on navy, the form beside it; in portrait the two
/// stack. Light only, like the rest of the app (Info.plist
/// UIUserInterfaceStyle = Light): the web's dark variant has no twin here,
/// as the system's setting cannot be read while the app fixes its own.
struct SignInView: View {
    let sessionEnded: Bool
    @ObservedObject private var model = AppModel.shared
    @State private var email = ""
    @State private var code = ""
    @State private var step = Step.email
    @State private var busy = false
    @State private var error: String?
    @State private var notice: String?
    /// The provider whose sheet is up.
    @State private var leaving: AuthProvider?
    /// When "Send a new code" can be pressed.
    @State private var resendAt = Date.distantPast
    /// Wide and landscape: the split (measured without the keyboard, which
    /// must not turn a portrait page into a split one).
    @State private var size = CGSize(width: 1, height: 2)
    @State private var drawn = false
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Step { case email, code }

    private var address: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }
    private let strings = Strings.current
    private let look = SignInLook()

    var body: some View {
        let wide = size.width > size.height && size.width >= 900
        return Group {
            if wide {
                HStack(spacing: 0) {
                    hero(wide: true)
                        .frame(width: size.width * 0.55)
                    ScrollViewReader { proxy in
                        ScrollView {
                            form
                                .padding(.horizontal, 48)
                                .padding(.vertical, 40)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: size.height)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .background(look.side.ignoresSafeArea())
                        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in keepButtonInView(proxy) }
                    }
                }
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 0) {
                            hero(wide: false)
                            form
                                .padding(.horizontal, 40)
                                .padding(.top, 40)
                                .padding(.bottom, 48)
                                .frame(maxWidth: .infinity)
                                .background(look.side)
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .background(VStack(spacing: 0) { Color(Tokens.Color.brandNavy); look.side }.ignoresSafeArea())
                    .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in keepButtonInView(proxy) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            GeometryReader { geometry in
                Color.clear
                    .onAppear { size = geometry.size }
                    .onChange(of: geometry.size) { _, new in size = new }
            }
            .ignoresSafeArea(.keyboard)
        )
        .background(SignInMarker(value: wide ? "split" : "stacked"))
        .background(PageMarker(identifier: "sign-in-page"))
        .onAppear {
            if reduceMotion { drawn = true } else { withAnimation(.timingCurve(0.6, 0, 0.3, 1, duration: 1.1).delay(0.2)) { drawn = true } }
        }
    }

    // ── The product ─────────────────────────────────────────────────────

    private func hero(wide: Bool) -> some View {
        let pad: CGFloat = wide ? 56 : 40
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                BrandMark(size: 32)
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color(Tokens.Color.brandNavyRaised), lineWidth: 1))
                Text("Altu Draw")
                    .font(.canvas(size: 19.2, weight: .heavy))
                    .foregroundStyle(Color(Tokens.Color.white))
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("sign-header")
            VStack(alignment: .leading, spacing: 22) {
                Text(strings.signInHeadline)
                    .font(.canvas(size: wide ? 54 : 46, weight: .heavy))
                    .tracking(-1.2)
                    .lineSpacing(-6)
                    .foregroundStyle(Color(Tokens.Color.brandLime))
                    .frame(maxWidth: wide ? 520 : 560, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("sign-headline")
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(strings.signInBenefits.enumerated()), id: \.offset) { index, benefit in
                        HStack(spacing: 12) {
                            BrandMark.Squiggle()
                                .stroke(Color([Tokens.Color.brandLavender, Tokens.Color.white, Tokens.Color.brandLime][index % 3]),
                                        style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                                .frame(width: 38, height: 38)
                                .frame(width: 26, height: 18)
                                .accessibilityHidden(true)
                            Text(benefit)
                                .font(.canvas(size: 16.8, weight: .medium))
                                .foregroundStyle(Color(Tokens.Color.panelTextStrong))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("sign-in-benefits")
            }
            .padding(.top, wide ? 72 : 28)
            .padding(.bottom, 32)
            visual(wide: wide)
                .frame(maxHeight: wide ? .infinity : 340, alignment: .top)
                .clipped()
        }
        .padding(.top, wide ? 32 : 18)
        .padding(.leading, pad)
        .padding(.trailing, wide ? 0 : pad)
        .frame(maxWidth: .infinity, maxHeight: wide ? .infinity : nil, alignment: .topLeading)
        .background(Color(Tokens.Color.brandNavy).ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sign-in-pitch")
    }

    /// A board, framed like the iPad's screen and cut off by the page's edge,
    /// and the icon's squiggle drawn once over the frame's corner.
    private func visual(wide: Bool) -> some View {
        Image("SignInBoard")
            .resizable()
            .aspectRatio(4 / 3, contentMode: .fit)
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 14, topTrailingRadius: 14))
            .padding([.top, .horizontal], 8)
            .background(UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22).fill(Color(Tokens.Color.brandNavyRaised)))
            .frame(maxWidth: wide ? 720 : 600)
            .padding(.trailing, wide ? 72 : 0)
            .overlay(alignment: .topTrailing) {
                BrandMark.Squiggle()
                    .trim(from: 0, to: drawn ? 1 : 0)
                    .stroke(Color(Tokens.Color.brandLime), style: StrokeStyle(lineWidth: 14, lineCap: .round, lineJoin: .round))
                    .frame(width: 330, height: 330)
                    .offset(x: wide ? 18 : 60, y: -96)
                    .allowsHitTesting(false)
            }
            .frame(maxWidth: .infinity, alignment: wide ? .leading : .center)
            .accessibilityHidden(true)
    }

    // ── The form ────────────────────────────────────────────────────────

    private var form: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(step == .email ? strings.signInTitle : strings.signInCodeTitle)
                .font(.canvas(size: 28, weight: .heavy))
                .foregroundStyle(look.ink)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("sign-title")
            if step == .email { emailStep } else { codeStep }
        }
        .frame(maxWidth: 400, alignment: .leading)
    }

    @ViewBuilder private var emailStep: some View {
        Group {
            if sessionEnded {
                Text(strings.signInSessionEnded)
                    .font(.canvas(size: Tokens.Font.Size.body, weight: .semibold))
                    .lineHeight(1.45, size: Tokens.Font.Size.body)
                    .foregroundStyle(look.ink)
                    .padding(.vertical, 10)
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: Tokens.Radius.control).fill(Color(Tokens.Color.brandLime).opacity(0.22))
                    )
                    .overlay(alignment: .leading) { Rectangle().fill(Color(Tokens.Color.brandLime)).frame(width: 4) }
                    .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.control))
            } else if ShareModel.shared.pendingLink != nil {
                // A shared board's link opened while signed out (collaboration §1.4).
                signText(Text(strings.signInToOpen))
            } else {
                signText(Text(strings.signInLead))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("sign-text")
        .padding(.bottom, 4)
        if !AppConfig.authProviders.isEmpty { providers }
        field(strings.signInEmail) {
            FocusedField(
                text: $email, font: .canvas(size: 16), colour: UIColor(look.ink), placeholder: strings.signInEmailPlaceholder,
                keyboard: .emailAddress, content: .emailAddress, focus: AppConfig.authProviders.isEmpty, label: strings.signInEmail,
                identifier: "sign-email", onSubmit: { if !address.isEmpty, !busy { send() } }
            )
        }
        problem
        submit(busy ? strings.signInSending : strings.signInSendCode, quiet: !AppConfig.authProviders.isEmpty, disabled: address.isEmpty || busy, action: send)
        trust
        if AppConfig.termsURL != nil || AppConfig.privacyURL != nil { terms }
    }

    @ViewBuilder private var codeStep: some View {
        let sent = strings.signInCodeSent
        signText(Text(sent.0) + Text(address).fontWeight(.bold).foregroundColor(look.ink) + Text(sent.1))
            .accessibilityIdentifier("sign-text")
            .padding(.bottom, 4)
        codeBoxes
            .id("code")
        Text(strings.signInSpamHint)
            .font(.canvas(size: 14.08))
            .foregroundStyle(look.inkSoft)
            .accessibilityIdentifier("sign-spam-hint")
        problem
        submit(busy ? strings.signInSubmitting : strings.signInSubmit, quiet: false, disabled: code.count != signInCodeLength || busy, action: verify)
        HStack(alignment: .firstTextBaseline) {
            TimelineView(.periodic(from: .now, by: 0.25)) { context in
                let wait = max(0, Int(ceil(resendAt.timeIntervalSince(context.date))))
                Button(action: resend) {
                    Text(wait > 0 ? strings.signInResendIn(wait) : strings.signInResend)
                        .font(.canvas(size: 15.2, weight: wait > 0 ? .semibold : .bold))
                        .monospacedDigit()
                        .foregroundStyle(wait > 0 ? look.inkSoft : look.link)
                }
                .buttonStyle(PlainPress())
                .disabled(wait > 0 || busy)
                .accessibilityIdentifier("sign-resend")
            }
            Spacer(minLength: 16)
            Button {
                error = nil
                notice = nil
                step = .email
            } label: {
                Text(strings.signInOtherEmail).font(.canvas(size: 15.2, weight: .bold)).foregroundStyle(look.link)
            }
            .buttonStyle(PlainPress())
            .accessibilityIdentifier("sign-back")
        }
        if let notice {
            Text(notice)
                .font(.canvas(size: 14.08))
                .foregroundStyle(look.inkSoft)
                .accessibilityIdentifier("sign-resent")
        }
    }

    /// The six digits as six boxes, over one ordinary field (so a code can be
    /// pasted or filled in from the keyboard's suggestion); what arrives is
    /// read by `codeAfterInput` (digits only; a pasted code replaces a
    /// half-typed one), and the highlighted box moves on with each digit.
    private var codeBoxes: some View {
        let digits = Array(code)
        let active = min(digits.count, signInCodeLength - 1)
        return ZStack {
            FocusedField(
                text: $code, font: .canvas(size: 16), colour: .clear, keyboard: .numberPad, content: .oneTimeCode,
                label: strings.signInCode, identifier: "sign-code",
                filter: { [code] typed in codeAfterInput(code, typed) },
                onSubmit: { if code.count == signInCodeLength, !busy { verify() } }
            )
            .frame(maxWidth: .infinity)
            .frame(height: 64)
            HStack(spacing: 10) {
                ForEach(0 ..< signInCodeLength, id: \.self) { index in
                    let filled = index < digits.count
                    let isActive = index == active
                    ZStack {
                        RoundedRectangle(cornerRadius: 12).fill(look.field)
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(isActive ? look.focus : filled ? look.ink.opacity(0.45) : look.line, lineWidth: 1.5)
                        if isActive {
                            RoundedRectangle(cornerRadius: 14).stroke(look.focus.opacity(0.3), lineWidth: 3).padding(-2.5)
                        }
                        if filled {
                            Text(String(digits[index]))
                                .font(.canvas(size: 28, weight: .heavy))
                                .monospacedDigit()
                                .foregroundStyle(look.ink)
                        } else if isActive {
                            Caret(colour: look.focus, still: reduceMotion)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 64)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            SignInMarker(identifier: "sign-code-boxes", value: "\(digits.count) \(String(digits))")
        }
    }

    /// Apple first, then Google, the relay line, and "or" above the email field.
    private var providers: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(AppConfig.authProviders, id: \.self) { provider in
                switch provider {
                case .apple:
                    AppleSignInButton(identifier: "sign-in-apple", enabled: !busy && leaving == nil) { leave(.apple) }
                        .frame(maxWidth: .infinity, minHeight: ProviderButtonMetrics.signInHeight, maxHeight: ProviderButtonMetrics.signInHeight)
                case .google:
                    GoogleSignInButton(
                        title: strings.signInGoogle, identifier: "sign-in-google", enabled: !busy && leaving == nil,
                        height: ProviderButtonMetrics.signInHeight
                    ) { leave(.google) }
                }
            }
            if AppConfig.authProviders.contains(.apple) {
                Text(strings.signInRelayNote)
                    .font(.canvas(size: 13.12))
                    .lineHeight(1.45, size: 13.12)
                    .foregroundStyle(look.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("sign-in-relay-note")
            }
            HStack(spacing: 12) {
                Rectangle().fill(look.line).frame(height: 1)
                Text(strings.signInOr).font(.canvas(size: 13.12)).foregroundStyle(look.inkSoft)
                Rectangle().fill(look.line).frame(height: 1)
            }
            .padding(.top, 6)
            .accessibilityElement(children: .combine)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sign-in-providers")
    }

    /// Free to start; on Altu's own service, where it is made and kept; open
    /// source, with the link (§14.6).
    private var trust: some View {
        VStack(alignment: .leading, spacing: 6) {
            Rectangle().fill(look.line).frame(height: 1).padding(.bottom, 8)
            trustLine(Tokens.Color.brandLime) { Text(strings.signInTrustFree) }
            if SignInLook.altuHosted {
                trustLine(Tokens.Color.brandLavender, ring: true) { Text(strings.signInTrustChalmers) }
                trustLine(Tokens.Color.brandLavender) { Text(strings.signInTrustEu) }
            }
            trustLine(Tokens.Color.brandNavyRaised) {
                HStack(spacing: 4) {
                    Text(strings.signInOpenSource)
                    Button { openURL(AppConfig.sourceURL) } label: {
                        Text(strings.signInSourceCode).fontWeight(.bold).foregroundStyle(look.link)
                    }
                    .buttonStyle(PlainPress())
                    .accessibilityIdentifier("sign-source")
                    .accessibilityValue(AppConfig.sourceURL.absoluteString)
                }
            }
        }
        .font(.canvas(size: 13.6, weight: .semibold))
        .foregroundStyle(look.ink)
        .padding(.top, 6)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sign-in-trust")
    }

    /// `ring`: an outline in the tone, readable on the white and the dark form alike.
    private func trustLine<Content: View>(_ tone: RGBA, ring: Bool = false, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Group {
                if ring { Circle().strokeBorder(Color(tone), lineWidth: 2) } else { Circle().fill(Color(tone)) }
            }
            .frame(width: 8, height: 8).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 0.5 }
            content()
        }
    }

    /// The provider's own sheet, then the server. A cancel says nothing.
    private func leave(_ provider: AuthProvider) {
        guard let auth = model.store?.auth, let base = AppConfig.supabaseURL else { return }
        error = nil
        leaving = provider
        Task {
            let outcome = await SocialSignIn.signIn(provider, auth: auth, base: base)
            leaving = nil
            if case .failed(let message) = outcome {
                let friendly = friendlyAuthMessage(message)
                // No connection is said as for the emailed code; anything else names the provider.
                error = friendly != message && friendly.hasPrefix("No connection") ? friendly : strings.signInFailed(provider.name)
            }
        }
    }

    private func signText(_ text: Text) -> some View {
        text
            .font(.canvas(size: Tokens.Font.Size.body))
            .lineHeight(1.45, size: Tokens.Font.Size.body)
            .foregroundStyle(look.inkSoft)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func field<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.canvas(size: 13.6, weight: .bold)).foregroundStyle(look.ink).accessibilityHidden(true)
            content()
                .padding(.horizontal, 14)
                .frame(height: 48)
                .background(
                    RoundedRectangle(cornerRadius: Tokens.Radius.control)
                        .fill(look.field)
                        .strokeBorder(look.line, lineWidth: 1.5)
                )
        }
    }

    @ViewBuilder private var problem: some View {
        if let error {
            Text(error)
                .font(.canvas(size: 14.4, weight: .semibold))
                .foregroundStyle(look.danger)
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
                    link.foregroundColor = look.link
                    link.font = .canvas(size: 12.8, weight: .bold)
                }
                line += link
            }
        }
        return Text(line)
            .font(.canvas(size: 12.8))
            .lineHeight(1.45, size: 12.8)
            .foregroundStyle(look.inkSoft)
            .tint(look.link)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("sign-in-terms")
    }

    /// The form's button. Beside Apple and Google the emailed code is the
    /// second way in, so its button is outlined (`quiet`).
    private func submit(_ title: String, quiet: Bool, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.canvas(size: Tokens.Font.Size.body, weight: .bold))
                .foregroundStyle(quiet ? look.ink : look.ctaInk)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(
                    RoundedRectangle(cornerRadius: Tokens.Radius.control)
                        .fill(quiet ? Color.clear : look.cta)
                        .strokeBorder(quiet ? look.ink : look.cta, lineWidth: 1.5)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(PlainPress())
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
        .accessibilityIdentifier("sign-submit")
        .id(SignInView.submitAnchor)
    }

    private static let submitAnchor = "sign-submit-anchor"

    /// With the keyboard up, the form's button stays in view above it.
    private func keepButtonInView(_ proxy: ScrollViewProxy) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { proxy.scrollTo(SignInView.submitAnchor, anchor: UnitPoint(x: 0.5, y: 0.9)) }
    }

    private func send() {
        guard let auth = model.store?.auth else { return }
        let to = address
        busy = true
        error = nil
        notice = nil
        Task {
            let problem = await auth.sendCode(to)
            busy = false
            if let problem {
                error = friendlyAuthMessage(problem)
                return
            }
            code = ""
            resendAt = Date().addingTimeInterval(SignInLook.resendSeconds)
            step = .code
        }
    }

    private func resend() {
        guard let auth = model.store?.auth else { return }
        let to = address
        busy = true
        error = nil
        notice = nil
        Task {
            let problem = await auth.sendCode(to)
            busy = false
            if let problem {
                error = friendlyAuthMessage(problem)
                return
            }
            code = ""
            resendAt = Date().addingTimeInterval(SignInLook.resendSeconds)
            notice = strings.signInResent
        }
    }

    private func verify() {
        guard let auth = model.store?.auth else { return }
        let to = address
        let typed = code
        busy = true
        error = nil
        notice = nil
        Task {
            let problem = await auth.verifyCode(to, typed)
            busy = false
            if let problem { error = friendlyAuthMessage(problem) }
        }
    }
}

/// The sign-in page's colours (the web's account.module.css `.signPage`
/// variables, light), and the facts it depends on.
struct SignInLook {
    var side: Color { Color(Tokens.Color.white) }
    var ink: Color { Color(Tokens.Color.brandNavy) }
    var inkSoft: Color { Color(Tokens.Color.libraryInkSoft) }
    var line: Color { Color(Tokens.Color.libraryLine) }
    var field: Color { Color(Tokens.Color.white) }
    var link: Color { Color(Tokens.Color.accentBase) }
    var focus: Color { link }
    var danger: Color { Color(Tokens.Color.libraryDanger) }
    var cta: Color { Color(Tokens.Color.brandNavy) }
    var ctaInk: Color { Color(Tokens.Color.white) }

    /// Seconds before "Send a new code" can be pressed: Supabase Auth's
    /// minimum interval between two codes to one address
    /// (docs/SUPABASE-CLOUD-SETUP.md §1.4, 60 s on the hosted service).
    static var resendSeconds: TimeInterval {
        #if DEBUG
        if let text = ProcessInfo.processInfo.environment["UITEST_RESEND_SECONDS"], let seconds = TimeInterval(text) { return seconds }
        #endif
        return 60
    }

    /// Altu's own service (its terms are on altu.se): where it is made and
    /// where it keeps the data are Altu's facts, which a self-hosted build
    /// does not state (the web's ALTU_HOSTED).
    static var altuHosted: Bool {
        #if DEBUG
        if let text = ProcessInfo.processInfo.environment["UITEST_ALTU_HOSTED"] { return text == "1" }
        #endif
        return AppConfig.termsURL?.host?.hasSuffix("altu.se") == true
    }
}

/// The caret in the box where the next digit goes; it blinks unless motion is reduced.
private struct Caret: View {
    let colour: Color
    let still: Bool
    @State private var on = true

    var body: some View {
        Rectangle()
            .fill(colour)
            .frame(width: 2, height: 26)
            .opacity(on ? 1 : 0)
            .task {
                guard !still else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(500))
                    on.toggle()
                }
            }
    }
}

/// A named element with a value, for the UI tests (debug builds only, as PageMarker).
private struct SignInMarker: View {
    var identifier = "sign-in-look"
    let value: String

    var body: some View {
        #if DEBUG
        Color.clear
            .accessibilityElement()
            .accessibilityIdentifier(identifier)
            .accessibilityValue(value)
            .allowsHitTesting(false)
        #else
        Color.clear
        #endif
    }
}
