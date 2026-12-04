// SPDX-License-Identifier: AGPL-3.0-or-later

import AuthenticationServices
import CanvasEngine
import SwiftUI
import UIKit

/// "Sign in with Apple" and "Sign in with Google" as their owners' rules want
/// them (the web's ProviderButton.tsx draws the same two by hand):
///
/// - Apple: the system's own `ASAuthorizationAppleIDButton` (Human Interface
///   Guidelines, "Sign in with Apple"), black, with Apple's title in the
///   device's language.
/// - Google ("Sign in with Google branding guidelines"): the four-colour "G"
///   unchanged on white (GoogleG asset, drawn from Google's published
///   artwork; nothing is fetched from Google), the title in #1F1F1F, a 1 pt
///   #747775 border.
///
/// Both are the same height and width, Apple first (App Store guideline 4.8).
enum ProviderButtonMetrics {
    static let height: CGFloat = 44
    /// On the sign-in page, where they are the main way in (spec §17.1).
    static let signInHeight: CGFloat = 52
}

struct AppleSignInButton: UIViewRepresentable {
    var type: ASAuthorizationAppleIDButton.ButtonType = .signIn
    var identifier: String
    var enabled = true
    var action: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(action) }

    func makeUIView(context: Context) -> ASAuthorizationAppleIDButton {
        let button = ASAuthorizationAppleIDButton(authorizationButtonType: type, authorizationButtonStyle: .black)
        button.cornerRadius = Tokens.Radius.control
        button.accessibilityIdentifier = identifier
        button.addTarget(context.coordinator, action: #selector(Coordinator.tap), for: .touchUpInside)
        return button
    }

    func updateUIView(_ button: ASAuthorizationAppleIDButton, context: Context) {
        context.coordinator.action = action
        button.isEnabled = enabled
        button.alpha = enabled ? 1 : 0.6
    }

    final class Coordinator: NSObject {
        var action: () -> Void
        init(_ action: @escaping () -> Void) { self.action = action }
        @objc func tap() { action() }
    }
}

struct GoogleSignInButton: View {
    var title: String
    var identifier: String
    var enabled = true
    var height = ProviderButtonMetrics.height
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image("GoogleG").resizable().frame(width: 18, height: 18).accessibilityHidden(true)
                Text(title)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Color(red: 0x1F / 255, green: 0x1F / 255, blue: 0x1F / 255))
            }
            .frame(maxWidth: .infinity, minHeight: height)
            .background(RoundedRectangle(cornerRadius: Tokens.Radius.control).fill(Color.white))
            .overlay(
                RoundedRectangle(cornerRadius: Tokens.Radius.control)
                    .strokeBorder(Color(red: 0x74 / 255, green: 0x77 / 255, blue: 0x75 / 255), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainPress())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.6)
        .accessibilityLabel(title)
        .accessibilityIdentifier(identifier)
    }
}
