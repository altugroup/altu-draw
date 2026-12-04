// SPDX-License-Identifier: AGPL-3.0-or-later

import CryptoKit
import Foundation
import Security

/// Sign in with Apple and with Google, beside the emailed code: the pieces
/// that are plain rules, with no network and no screen. The twin of
/// web/src/app/_lib/store/oauth.ts, rule for rule.
///
/// Which providers a build offers is configuration, and the default is none
/// (AUTH_PROVIDERS in ios/Config.xcconfig; the web's NEXT_PUBLIC_AUTH_PROVIDERS).

public enum AuthProvider: String, CaseIterable, Sendable {
    // The order shown: Apple first (App Store guideline 4.8).
    case apple, google

    /// The provider's own name, the same in every language.
    public var name: String { self == .apple ? "Apple" : "Google" }
}

/// "apple,google" → the providers a build offers. Unknown names are ignored,
/// a name given twice counts once, and Apple always comes before Google.
public func parseAuthProviders(_ text: String?) -> [AuthProvider] {
    let asked = Set((text ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
    return AuthProvider.allCases.filter { asked.contains($0.rawValue) }
}

func randomBytes(_ count: Int) -> Data {
    var bytes = [UInt8](repeating: 0, count: count)
    if SecRandomCopyBytes(kSecRandomDefault, count, &bytes) != errSecSuccess {
        var generator = SystemRandomNumberGenerator()
        for index in bytes.indices { bytes[index] = UInt8.random(in: 0...255, using: &generator) }
    }
    return Data(bytes)
}

public func base64url(_ data: Data) -> String {
    data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
}

/// Proof Key for Code Exchange (RFC 7636): the code the server hands back
/// after the provider is useless to anyone who does not hold the verifier.
public enum PKCE {
    /// 64 random bytes, base64url: 86 characters of the allowed alphabet.
    public static func verifier() -> String { base64url(randomBytes(64)) }

    /// BASE64URL(SHA256(ASCII(verifier))): the "S256" challenge.
    public static func challenge(_ verifier: String) -> String {
        base64url(Data(SHA256.hash(data: Data(verifier.utf8))))
    }
}

/// The nonce of Sign in with Apple: Apple is given its SHA-256 and puts that
/// in the identity token; the server is given the nonce itself and compares.
public enum AppleNonce {
    public static func raw() -> String { base64url(randomBytes(32)) }

    /// Lowercase hex SHA-256, which is what Supabase Auth computes.
    public static func hashed(_ raw: String) -> String {
        SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// Where the provider's sign-in starts: Supabase Auth's authorize address.
/// No `scopes`: Auth always asks Google for email and profile and cannot ask
/// for less (what comes back beyond the address is not kept: migration
/// 20261203000000_minimal_identity_data.sql).
public func authorizeURL(base: URL, provider: AuthProvider, redirectTo: String, challenge: String) -> URL {
    var components = URLComponents(url: base, resolvingAgainstBaseURL: false)!
    components.path = (components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path) + "/auth/v1/authorize"
    components.queryItems = [
        URLQueryItem(name: "provider", value: provider.rawValue),
        URLQueryItem(name: "redirect_to", value: redirectTo),
        URLQueryItem(name: "code_challenge", value: challenge),
        URLQueryItem(name: "code_challenge_method", value: "s256"),
    ]
    // URLComponents leaves ":" and "/" in a query value; the server reads either form. "+" would be read as a space.
    components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
    return components.url!
}

public enum AuthCallback: Equatable, Sendable {
    /// Not an answer from the server.
    case none
    case code(String)
    case error(cancelled: Bool, code: String, description: String)
}

/// What came back from the server after the provider: a code to exchange, or
/// an error. Read from the query and from the fragment (Auth uses both).
public func parseAuthCallback(_ url: URL) -> AuthCallback {
    var values: [String: String] = [:]
    func read(_ text: String?) {
        guard let text, !text.isEmpty else { return }
        var components = URLComponents()
        components.percentEncodedQuery = text
        for item in components.queryItems ?? [] where values[item.name] == nil {
            values[item.name] = (item.value ?? "").replacingOccurrences(of: "+", with: " ")
        }
    }
    let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
    read(components?.percentEncodedQuery)
    read(components?.percentEncodedFragment)
    if let error = values["error"], !error.isEmpty {
        let code = values["error_code"] ?? ""
        let description = values["error_description"] ?? ""
        let said = description.range(of: "cancel|denied", options: [.regularExpression, .caseInsensitive]) != nil
        let cancelled = error == "user_cancelled_authorize" || (error == "access_denied" && (code.isEmpty || said))
        return .error(cancelled: cancelled, code: code.isEmpty ? error : code, description: description)
    }
    if let code = values["code"], !code.isEmpty { return .code(code) }
    return .none
}

/// An address Apple made for "Hide My Email": mail to it is passed on to the
/// person's own address, and it is another account than that address's.
public func isAppleRelay(_ email: String) -> Bool {
    email.lowercased().hasSuffix("@privaterelay.appleid.com")
}

/// One way the account is known to the server: the provider and the address
/// the provider gave.
public struct AuthIdentity: Codable, Equatable, Sendable {
    public var provider: String
    public var email: String

    public init(provider: String, email: String) {
        self.provider = provider
        self.email = email
    }
}

public enum SignInMethodKind: String, Sendable {
    case email, apple, google
}

public struct SignInMethod: Equatable, Sendable {
    public var kind: SignInMethodKind
    public var email: String

    public init(kind: SignInMethodKind, email: String) {
        self.kind = kind
        self.email = email
    }
}

/// The ways into the account, for Settings: the emailed code first — when the
/// account has an `email` identity, or its address is one a code can be typed
/// for (not an Apple relay address) — then Apple, then Google, each with the
/// address that provider gave.
public func signInMethods(identities: [AuthIdentity], email: String) -> [SignInMethod] {
    var out: [SignInMethod] = []
    if identities.contains(where: { $0.provider == "email" }) || (!email.isEmpty && !isAppleRelay(email)) {
        out.append(SignInMethod(kind: .email, email: email))
    }
    for kind in [SignInMethodKind.apple, .google] {
        if let identity = identities.first(where: { $0.provider == kind.rawValue }) {
            out.append(SignInMethod(kind: kind, email: identity.email))
        }
    }
    return out
}
