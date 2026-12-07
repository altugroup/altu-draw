// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Sign-in (docs/PLAN.md §5 "Accounts"): Supabase Auth with a one-time code
/// sent by email and typed into the app — the same requests supabase-js makes
/// for the web app (web/src/app/_lib/store/auth.ts).
///
/// The app needs an account: everything is stored per account. Once signed
/// in, the device remembers who (the stored session), so the app opens — on
/// this device's copy — with no network, when the token cannot be refreshed.
/// Only a real sign-out ends that: the user's own, or the server ending the
/// session.
public struct SessionUser: Codable, Equatable, Sendable {
    public var email: String
    public var id: String

    public init(email: String, id: String) {
        self.email = email
        self.id = id
    }
}

public struct StoredSession: Codable, Equatable, Sendable {
    public var accessToken: String
    public var refreshToken: String
    /// Seconds since 1970.
    public var expiresAt: Double
    public var user: SessionUser

    public init(accessToken: String, refreshToken: String, expiresAt: Double, user: SessionUser) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.user = user
    }
}

/// Where the session is kept between launches (the Keychain in the app).
public protocol SessionStorage: AnyObject, Sendable {
    func load() -> StoredSession?
    func save(_ session: StoredSession?)
}

public final class MemorySessionStorage: SessionStorage, @unchecked Sendable {
    private var session: StoredSession?
    public init(_ session: StoredSession? = nil) {
        self.session = session
    }

    public func load() -> StoredSession? { session }
    public func save(_ session: StoredSession?) { self.session = session }
}

public struct AuthState: Equatable, Sendable {
    /// The server ended the session (it expired or was revoked).
    public var ended = false
    /// Whether the first look at stored sessions has happened.
    public var ready = false
    public var user: SessionUser?
}

@MainActor
public final class Auth {
    public private(set) var state = AuthState()
    private var session: StoredSession?
    private var listeners: [Int: () -> Void] = [:]
    private var nextListener = 0
    private var refreshing: Task<String?, Never>?
    /// Told every new access token after a refresh (the live channels need
    /// it pushed: collaboration §4.7).
    public var onToken: ((String) -> Void)?

    private let url: URL
    private let anonKey: String
    private let transport: HTTPTransport
    private let storage: SessionStorage

    public init(url: URL, anonKey: String, transport: HTTPTransport, storage: SessionStorage) {
        self.url = url
        self.anonKey = anonKey
        self.transport = transport
        self.storage = storage
    }

    public func start() {
        session = storage.load()
        set(AuthState(ended: false, ready: true, user: session?.user))
    }

    public func subscribe(_ listener: @escaping () -> Void) -> () -> Void {
        nextListener += 1
        let id = nextListener
        listeners[id] = listener
        return { [weak self] in self?.listeners[id] = nil }
    }

    private func set(_ next: AuthState) {
        state = next
        for listener in listeners.values { listener() }
    }

    // ── Requests ────────────────────────────────────────────────────────

    private struct Answer {
        var json: [String: Any]
        var status: Int
        var message: String? {
            (json["msg"] as? String) ?? (json["error_description"] as? String) ?? (json["message"] as? String) ?? (json["error"] as? String)
        }
    }

    /// Nil when the server was not reached.
    private func post(_ path: String, _ query: String? = nil, _ body: [String: Any], bearer: String? = nil, method: String = "POST") async -> Answer? {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        components.path = (components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path) + "/auth/v1" + path
        components.query = query
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.setValue(anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(bearer ?? anonKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if method != "GET" { request.httpBody = try? JSONSerialization.data(withJSONObject: body) }
        guard let (data, response) = try? await transport.send(request) else { return nil }
        return Answer(json: ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]) ?? [:], status: response.statusCode)
    }

    private func sessionOf(_ json: [String: Any]) -> StoredSession? {
        guard let access = json["access_token"] as? String, let refresh = json["refresh_token"] as? String,
              let user = json["user"] as? [String: Any], let id = user["id"] as? String
        else { return nil }
        let expires = (json["expires_at"] as? NSNumber)?.doubleValue
            ?? Date().timeIntervalSince1970 + ((json["expires_in"] as? NSNumber)?.doubleValue ?? 3600)
        return StoredSession(accessToken: access, refreshToken: refresh, expiresAt: expires, user: SessionUser(email: user["email"] as? String ?? "", id: id))
    }

    private static let noConnection = "Failed to fetch"

    /// Email a 6-digit code. Creates the account on first use. Returns the problem, if any.
    public func sendCode(_ email: String) async -> String? {
        guard let answer = await post("/otp", nil, ["email": email, "create_user": true]) else { return Auth.noConnection }
        return (200..<300).contains(answer.status) ? nil : (answer.message ?? "HTTP \(answer.status)")
    }

    /// Sign in with the code from the email. Returns the problem, if any.
    public func verifyCode(_ email: String, _ code: String) async -> String? {
        guard let answer = await post("/verify", nil, ["email": email, "token": code, "type": "email"]) else { return Auth.noConnection }
        guard (200..<300).contains(answer.status), let session = sessionOf(answer.json) else {
            let message = answer.message ?? "HTTP \(answer.status)"
            // App Review's demo account (spec §17.1): Auth refused the code as
            // wrong or expired, so the web server may know it. Whatever it
            // says, a refusal is shown as Auth's own.
            if reviewSignInURL != nil, message.range(of: "expired|invalid", options: [.regularExpression, .caseInsensitive]) != nil,
               let review = await reviewSession(email, code) {
                adopt(review)
                return nil
            }
            return message
        }
        adopt(session)
        return nil
    }

    /// The web server's App Review sign-in (`POST /api/auth/review-code`),
    /// when the build has it (REVIEW_SIGNIN with WEB_URL). Nil: never asked.
    public var reviewSignInURL: URL?

    /// A session for the review account's address and code; nil for anything else.
    private func reviewSession(_ email: String, _ code: String) async -> StoredSession? {
        guard let reviewSignInURL else { return nil }
        var request = URLRequest(url: reviewSignInURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["email": email, "code": code])
        guard let (data, response) = try? await transport.send(request), (200..<300).contains(response.statusCode),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return nil }
        return sessionOf(json)
    }

    /// Email a code to the signed-in account's own address, to prove it is
    /// the owner asking (account deletion). Never creates an account.
    public func sendReauthCode() async -> String? {
        guard let email = state.user?.email, !email.isEmpty else { return "Not signed in" }
        guard let answer = await post("/otp", nil, ["email": email, "create_user": false]) else { return Auth.noConnection }
        return (200..<300).contains(answer.status) ? nil : (answer.message ?? "HTTP \(answer.status)")
    }

    /// Ask to change the account's email: a code is sent to the new address.
    public func requestEmailChange(_ email: String) async -> String? {
        guard let token = await freshToken() else { return "Not signed in" }
        guard let answer = await post("/user", nil, ["email": email], bearer: token, method: "PUT") else { return Auth.noConnection }
        return (200..<300).contains(answer.status) ? nil : (answer.message ?? "HTTP \(answer.status)")
    }

    /// Confirm the new address with the code sent to it.
    public func confirmEmailChange(_ email: String, _ code: String) async -> String? {
        guard let answer = await post("/verify", nil, ["email": email, "token": code, "type": "email_change"]) else { return Auth.noConnection }
        guard (200..<300).contains(answer.status), let session = sessionOf(answer.json) else {
            return answer.message ?? "HTTP \(answer.status)"
        }
        adopt(session)
        return nil
    }

    // ── Sign in with Apple and with Google (OAuth.swift) ────────────────

    /// How proving again who is signed in ended (account deletion).
    public enum Reauth: Equatable, Sendable {
        case ok
        /// The provider vouched for another account than the one signed in:
        /// nothing was changed, and that sign-in was ended again.
        case otherAccount
        case problem(String)
    }

    /// One of the token grants that answer with a session. With
    /// `expectedUserId`, a session of anyone else is not taken.
    private func grant(_ type: String, _ body: [String: Any], expectedUserId: String?) async -> Reauth {
        guard let answer = await post("/token", "grant_type=\(type)", body) else { return .problem(Auth.noConnection) }
        guard (200..<300).contains(answer.status), let session = sessionOf(answer.json) else {
            return .problem(answer.message ?? "HTTP \(answer.status)")
        }
        if let expectedUserId, session.user.id != expectedUserId {
            _ = await post("/logout", "scope=local", [:], bearer: session.accessToken)
            return .otherAccount
        }
        adopt(session)
        return .ok
    }

    private func problem(_ outcome: Reauth) -> String? {
        if case .problem(let message) = outcome { return message }
        return nil
    }

    /// Sign in with an identity token the system got from the provider
    /// (Sign in with Apple on the device). `nonce` is the nonce itself; the
    /// provider was given its SHA-256. Returns the problem, if any.
    public func signInWithIdToken(provider: AuthProvider, idToken: String, nonce: String) async -> String? {
        problem(await grant("id_token", ["provider": provider.rawValue, "id_token": idToken, "nonce": nonce], expectedUserId: nil))
    }

    /// Sign in with the code the server handed back after the provider
    /// (PKCE): only the holder of the verifier can exchange it.
    public func exchangeCode(_ code: String, verifier: String) async -> String? {
        problem(await grant("pkce", ["auth_code": code, "code_verifier": verifier], expectedUserId: nil))
    }

    /// Prove again who is signed in, with the provider: the new session is
    /// taken only when it is the same account's.
    public func reauthenticateWithIdToken(provider: AuthProvider, idToken: String, nonce: String, expectedUserId: String) async -> Reauth {
        await grant("id_token", ["provider": provider.rawValue, "id_token": idToken, "nonce": nonce], expectedUserId: expectedUserId)
    }

    public func reauthenticateWithCode(_ code: String, verifier: String, expectedUserId: String) async -> Reauth {
        await grant("pkce", ["auth_code": code, "code_verifier": verifier], expectedUserId: expectedUserId)
    }

    /// The ways the account is known to the server (`GET /auth/v1/user`);
    /// nil when the server was not reached or nobody is signed in.
    public func identities() async -> [AuthIdentity]? {
        guard let token = await freshToken() else { return nil }
        guard let answer = await post("/user", nil, [:], bearer: token, method: "GET"), (200..<300).contains(answer.status) else { return nil }
        return (answer.json["identities"] as? [[String: Any]] ?? []).compactMap { identity in
            guard let provider = identity["provider"] as? String else { return nil }
            let data = identity["identity_data"] as? [String: Any]
            return AuthIdentity(provider: provider, email: data?["email"] as? String ?? identity["email"] as? String ?? "")
        }
    }

    /// Take a session as signed in (after `verifyCode`; also the UI tests,
    /// which sign in through the API).
    public func adopt(_ session: StoredSession) {
        self.session = session
        storage.save(session)
        set(AuthState(ended: false, ready: true, user: session.user))
    }

    /// A valid access token, refreshed when it is about to expire; nil when
    /// nobody is signed in. With no network the stored token is answered as it
    /// is (the request it is for will fail and be retried).
    public func freshToken() async -> String? {
        guard let session else { return nil }
        if session.expiresAt - Date().timeIntervalSince1970 > 60 { return session.accessToken }
        if let refreshing { return await refreshing.value }
        let task = Task { @MainActor () -> String? in
            defer { self.refreshing = nil }
            guard let answer = await self.post("/token", "grant_type=refresh_token", ["refresh_token": session.refreshToken]) else {
                return session.accessToken
            }
            if let next = self.sessionOf(answer.json), (200..<300).contains(answer.status) {
                // Signed out, or signed in as someone else, while this was on its way.
                guard self.session?.refreshToken == session.refreshToken else { return self.session?.accessToken }
                self.session = next
                self.storage.save(next)
                if next.user != self.state.user { self.set(AuthState(ended: false, ready: true, user: next.user)) }
                self.onToken?(next.accessToken)
                return next.accessToken
            }
            if answer.status >= 500 || answer.status == 429 { return session.accessToken }
            // Not ours: the session expired or was revoked. The account's data
            // stays on the device for when the same person signs in again.
            if self.session?.refreshToken == session.refreshToken {
                self.session = nil
                self.storage.save(nil)
                self.set(AuthState(ended: true, ready: true, user: nil))
            }
            return nil
        }
        refreshing = task
        return await task.value
    }

    /// End the session on this device. The caller clears the device's copy.
    public func signOut() async {
        let token = session?.accessToken
        session = nil
        storage.save(nil)
        if let token { _ = await post("/logout", "scope=local", [:], bearer: token) }
        if state.user != nil || state.ended { set(AuthState(ended: false, ready: true, user: nil)) }
    }
}

/// Supabase's messages, in the app's words where they are common
/// (web/src/app/_components/SignIn.tsx).
public func friendlyAuthMessage(_ message: String) -> String {
    func has(_ pattern: String) -> Bool { message.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
    if has("expired|invalid") { return "That code is wrong or has expired. Check it, or ask for a new one." }
    if has("rate limit|security purposes|too many") { return "Too many tries. Wait a minute and try again." }
    if has("fetch|network|load failed") { return "No connection. Signing in needs the internet." }
    return message
}
