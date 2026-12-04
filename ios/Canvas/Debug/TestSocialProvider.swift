// SPDX-License-Identifier: AGPL-3.0-or-later

#if DEBUG
import CanvasStore
import Foundation

/// The UI tests' Apple and Google (Debug builds only): what the provider's
/// own step answers is given in the launch environment, and everything
/// around it — the nonce, the authorize address, reading the answer, the
/// exchange with the server — is the app's real code.
///
/// `UITEST_SOCIAL` is JSON:
/// - `"apple"`: `"cancel"`, `"fail"`, or `{"idToken": "…", "code": "…"}`
///   (what the system's sheet would hand back);
/// - `"google"`: `"cancel"`, or the address the web sign-in sheet would come
///   back with (`se.altu.draw://auth-callback?code=…`).
///
/// With it go `UITEST_PKCE_VERIFIER` (the verifier is this instead of a
/// random one, so a test can have a matching code made beforehand),
/// `UITEST_ID_TOKEN_GRANT` (see `AppTransport`) and `UITEST_IDENTITIES`
/// (`DebugSocial.identities`).
@MainActor
final class TestSocialProvider: SocialProvider {
    private let script: [String: Any]

    private init(_ script: [String: Any]) {
        self.script = script
    }

    static func fromEnvironment() -> TestSocialProvider? {
        guard let text = ProcessInfo.processInfo.environment["UITEST_SOCIAL"],
              let script = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
        else { return nil }
        return TestSocialProvider(script)
    }

    func apple(hashedNonce: String) async throws -> AppleCredential {
        if let credential = script["apple"] as? [String: Any], let token = credential["idToken"] as? String {
            return AppleCredential(idToken: token, authorizationCode: credential["code"] as? String ?? "")
        }
        if script["apple"] as? String == "fail" { throw SocialSignInError.failed("The operation couldn’t be completed.") }
        throw SocialSignInError.cancelled
    }

    func web(url: URL, callbackScheme: String) async throws -> URL {
        if let text = script["google"] as? String, text != "cancel", let back = URL(string: text) { return back }
        throw SocialSignInError.cancelled
    }
}

/// What the tests read back about the provider sign-ins, and what they put
/// in place of the server's answers. Debug builds only.
final class DebugSocial: @unchecked Sendable {
    static let shared = DebugSocial()

    private let lock = NSLock()
    private var values: [String: Any] = [:]

    private func get<T>(_ key: String) -> T? { lock.withLock { values[key] as? T } }
    private func set(_ key: String, _ value: Any?) { lock.withLock { values[key] = value } }

    /// The address the web sign-in sheet was (or would have been) opened with.
    var lastAuthorizeURL: String {
        get { get("authorize") ?? "" }
        set { set("authorize", newValue) }
    }

    /// What Apple was given as the nonce.
    var lastHashedNonce: String {
        get { get("hashed") ?? "" }
        set { set("hashed", newValue) }
    }

    /// Whether the nonce of the last id-token request to the server hashes to `lastHashedNonce`; nil before any.
    var nonceMatched: Bool? {
        get { get("matched") }
        set { set("matched", newValue) }
    }

    /// The body of the last request to `/api/account/delete`.
    var deleteBody: [String: Any]? {
        get { get("delete") }
        set { set("delete", newValue) }
    }

    /// Every body sent to `/api/account/delete`, in order.
    var deleteBodies: [[String: Any]] {
        get { get("deletes") ?? [] }
        set { set("deletes", newValue) }
    }

    static let appleUnreachable = Int(ProcessInfo.processInfo.environment["UITEST_APPLE_UNREACHABLE"] ?? "") ?? 0

    /// `UITEST_IDENTITIES`: what the app takes as the account's identities
    /// instead of asking the server (the local stack cannot be given an Apple
    /// or a Google identity without Apple or Google).
    static let identities: [AuthIdentity]? = {
        guard let text = ProcessInfo.processInfo.environment["UITEST_IDENTITIES"] else { return nil }
        return try? JSONDecoder().decode([AuthIdentity].self, from: Data(text.utf8))
    }()

    /// `UITEST_ID_TOKEN_GRANT`: `{"idToken": "…", "session": {…}}`.
    private static let grant: (idToken: String, session: Data)? = {
        guard let text = ProcessInfo.processInfo.environment["UITEST_ID_TOKEN_GRANT"],
              let json = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
              let token = json["idToken"] as? String, let session = json["session"],
              let data = try? JSONSerialization.data(withJSONObject: session)
        else { return nil }
        return (token, data)
    }()

    /// Looks at a request on its way out. Notes what the tests read back, and
    /// answers in the server's place in one case: the id-token grant for the
    /// token the test named, from Apple, with a nonce — local Supabase Auth
    /// cannot check an Apple token that Apple did not sign.
    func intercept(_ request: URLRequest) -> (Data, HTTPURLResponse)? {
        // Only the two requests this is about are looked at; every other one goes on untouched.
        guard let url = request.url else { return nil }
        let isDelete = url.path.hasSuffix("/api/account/delete")
        let isIdToken = url.path.hasSuffix("/auth/v1/token") && url.query == "grant_type=id_token"
        guard isDelete || isIdToken else { return nil }
        let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
        if isDelete {
            deleteBody = body
            deleteBodies.append(body)
            // `UITEST_APPLE_UNREACHABLE=n`: the server's answer when it cannot reach Apple, for the first n deletions.
            if deleteBodies.count <= DebugSocial.appleUnreachable,
               let response = HTTPURLResponse(url: url, statusCode: 500, httpVersion: nil, headerFields: ["Content-Type": "application/json"]) {
                return (Data(#"{"error":"deletion_failed","step":"apple"}"#.utf8), response)
            }
        }
        guard isIdToken else { return nil }
        let nonce = body["nonce"] as? String ?? ""
        nonceMatched = !nonce.isEmpty && AppleNonce.hashed(nonce) == lastHashedNonce
        guard let grant = DebugSocial.grant, body["id_token"] as? String == grant.idToken, body["provider"] as? String == "apple", !nonce.isEmpty,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])
        else { return nil }
        return (grant.session, response)
    }
}
#endif
