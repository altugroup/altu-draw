// SPDX-License-Identifier: AGPL-3.0-or-later

import AuthenticationServices
import CanvasStore
import UIKit

/// Sign in with Apple and with Google on the iPad, beside the emailed code.
///
/// - **Apple** is the system's own: `ASAuthorizationAppleIDProvider`, asking
///   for the email address only (no name), with the SHA-256 of a nonce. The
///   identity token it gives goes to Supabase Auth with the nonce itself
///   (`grant_type=id_token`).
/// - **Google** has no SDK in the app: the system's web sign-in sheet
///   (`ASWebAuthenticationSession`) opens Supabase Auth's authorize address
///   with a PKCE challenge, and Auth sends it back to
///   `se.altu.draw://auth-callback?code=…`, which the app exchanges with the
///   verifier (`grant_type=pkce`). The sheet is ephemeral: it shares no
///   cookies with Safari and keeps none, so signing out leaves no Google
///   session behind on a shared iPad (the app could not remove Safari's).
///
/// The provider's own step sits behind `SocialProvider`, so the UI tests can
/// stand in for Apple and Google (Canvas/Debug/TestSocialProvider.swift);
/// everything before and after it is the same code.

struct AppleCredential {
    /// The identity token (a JWT signed by Apple) for Supabase Auth.
    var idToken: String
    /// A single-use code, valid a few minutes: the web server exchanges it to
    /// revoke the sign-in at Apple when the account is deleted.
    var authorizationCode: String
}

enum SocialSignInError: Error {
    /// The person closed the sheet: nothing is said.
    case cancelled
    case failed(String)
}

@MainActor
protocol SocialProvider {
    func apple(hashedNonce: String) async throws -> AppleCredential
    /// Opens `url` and answers the address the server sent the app back to.
    func web(url: URL, callbackScheme: String) async throws -> URL
}

@MainActor
enum SocialSignIn {
    enum Outcome: Equatable {
        case signedIn
        case cancelled
        /// The provider vouched for another account than the one signed in (re-authentication only).
        case otherAccount
        /// The provider's or the server's message.
        case failed(String)
    }

    static let provider: SocialProvider = {
        #if DEBUG
        if let test = TestSocialProvider.fromEnvironment() { return test }
        #endif
        return SystemSocialProvider()
    }()

    private static func verifier() -> String {
        #if DEBUG
        if let fixed = ProcessInfo.processInfo.environment["UITEST_PKCE_VERIFIER"], !fixed.isEmpty { return fixed }
        #endif
        return PKCE.verifier()
    }

    /// Sign in (or make the account) with a provider.
    static func signIn(_ which: AuthProvider, auth: Auth, base: URL) async -> Outcome {
        switch which {
        case .apple:
            return await apple(auth: auth, expectedUserId: nil).outcome
        case .google:
            let verifier = verifier()
            let url = authorizeURL(base: base, provider: .google, redirectTo: AppConfig.authCallback, challenge: PKCE.challenge(verifier))
            #if DEBUG
            DebugSocial.shared.lastAuthorizeURL = url.absoluteString
            #endif
            do {
                let back = try await provider.web(url: url, callbackScheme: AppConfig.authCallbackScheme)
                switch parseAuthCallback(back) {
                case .code(let code):
                    if let problem = await auth.exchangeCode(code, verifier: verifier) { return .failed(problem) }
                    return .signedIn
                case .error(let cancelled, let code, let description):
                    return cancelled ? .cancelled : .failed(description.isEmpty ? code : description)
                case .none:
                    return .failed("no code")
                }
            } catch SocialSignInError.cancelled {
                return .cancelled
            } catch SocialSignInError.failed(let message) {
                return .failed(message)
            } catch {
                return .failed(error.localizedDescription)
            }
        }
    }

    /// Sign in with Apple. With `expectedUserId` it proves again who is signed
    /// in (account deletion): a session of another account is not taken. The
    /// authorization code comes back for the server to revoke with.
    static func apple(auth: Auth, expectedUserId: String?) async -> (outcome: Outcome, code: String?) {
        let raw = AppleNonce.raw()
        let hashed = AppleNonce.hashed(raw)
        #if DEBUG
        DebugSocial.shared.lastHashedNonce = hashed
        #endif
        do {
            let credential = try await provider.apple(hashedNonce: hashed)
            if let expectedUserId {
                switch await auth.reauthenticateWithIdToken(provider: .apple, idToken: credential.idToken, nonce: raw, expectedUserId: expectedUserId) {
                case .ok: return (.signedIn, credential.authorizationCode)
                case .otherAccount: return (.otherAccount, nil)
                case .problem(let message): return (.failed(message), nil)
                }
            }
            if let problem = await auth.signInWithIdToken(provider: .apple, idToken: credential.idToken, nonce: raw) { return (.failed(problem), nil) }
            return (.signedIn, credential.authorizationCode)
        } catch SocialSignInError.cancelled {
            return (.cancelled, nil)
        } catch SocialSignInError.failed(let message) {
            return (.failed(message), nil)
        } catch {
            return (.failed(error.localizedDescription), nil)
        }
    }
}

// ── The system's providers ──────────────────────────────────────────────

@MainActor
final class SystemSocialProvider: NSObject, SocialProvider {
    private var running: AnyObject?

    fileprivate static var window: ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first ?? ASPresentationAnchor()
    }

    func apple(hashedNonce: String) async throws -> AppleCredential {
        let request = ASAuthorizationAppleIDProvider().createRequest()
        // The address only: the app has no use for a name and asks for none.
        request.requestedScopes = [.email]
        request.nonce = hashedNonce
        let controller = ASAuthorizationController(authorizationRequests: [request])
        return try await withCheckedThrowingContinuation { continuation in
            let run = AppleRun(continuation) { [weak self] in self?.running = nil }
            running = run
            controller.delegate = run
            controller.presentationContextProvider = run
            controller.performRequests()
        }
    }

    func web(url: URL, callbackScheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let context = WebContext()
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: callbackScheme) { [weak self] back, error in
                Task { @MainActor in self?.running = nil }
                if let back {
                    continuation.resume(returning: back)
                } else if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
                    continuation.resume(throwing: SocialSignInError.cancelled)
                } else {
                    continuation.resume(throwing: SocialSignInError.failed(error?.localizedDescription ?? "no answer"))
                }
            }
            // No cookies shared with Safari and none kept (see the top of this file).
            session.prefersEphemeralWebBrowserSession = true
            session.presentationContextProvider = context
            running = WebRun(session: session, context: context)
            if !session.start() {
                running = nil
                continuation.resume(throwing: SocialSignInError.failed("the sign-in sheet could not be shown"))
            }
        }
    }
}

private final class WebContext: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated { SystemSocialProvider.window }
    }
}

private final class WebRun {
    let session: ASWebAuthenticationSession
    let context: WebContext
    init(session: ASWebAuthenticationSession, context: WebContext) {
        self.session = session
        self.context = context
    }
}

private final class AppleRun: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    private var continuation: CheckedContinuation<AppleCredential, Error>?
    private let done: @MainActor () -> Void

    init(_ continuation: CheckedContinuation<AppleCredential, Error>, done: @escaping @MainActor () -> Void) {
        self.continuation = continuation
        self.done = done
    }

    private func finish(_ result: Result<AppleCredential, Error>) {
        continuation?.resume(with: result)
        continuation = nil
        Task { @MainActor in self.done() }
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        MainActor.assumeIsolated { SystemSocialProvider.window }
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
              let token = credential.identityToken.flatMap({ String(data: $0, encoding: .utf8) }), !token.isEmpty
        else {
            finish(.failure(SocialSignInError.failed("Apple gave no identity token")))
            return
        }
        let code = credential.authorizationCode.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        finish(.success(AppleCredential(idToken: token, authorizationCode: code)))
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        if let error = error as? ASAuthorizationError, error.code == .canceled {
            finish(.failure(SocialSignInError.cancelled))
        } else {
            finish(.failure(SocialSignInError.failed(error.localizedDescription)))
        }
    }
}
