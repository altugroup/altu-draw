// SPDX-License-Identifier: AGPL-3.0-or-later

import XCTest
@testable import CanvasStore

/// Sign in with Apple and with Google (OAuth.swift, and the grants of
/// Auth.swift): which providers a build offers, PKCE, the Apple nonce, the
/// authorize address, what comes back, the sign-in methods of Settings, and
/// the requests the app makes. The twin of
/// web/src/app/_lib/store/oauth.test.ts.
@MainActor
final class OAuthTests: XCTestCase {
    // ── Which providers ─────────────────────────────────────────────────

    func testNoProvidersUnlessConfigured() {
        XCTAssertEqual(parseAuthProviders(nil), [])
        XCTAssertEqual(parseAuthProviders(""), [])
        XCTAssertEqual(parseAuthProviders(" , "), [])
        XCTAssertEqual(parseAuthProviders("facebook"), [])
    }

    func testProvidersAreAppleThenGoogleWhateverTheOrderGiven() {
        XCTAssertEqual(parseAuthProviders("apple,google"), [.apple, .google])
        XCTAssertEqual(parseAuthProviders("google, apple"), [.apple, .google])
        XCTAssertEqual(parseAuthProviders(" Google "), [.google])
        XCTAssertEqual(parseAuthProviders("apple,apple,github,APPLE"), [.apple])
    }

    // ── PKCE and the nonce ──────────────────────────────────────────────

    func testChallengeIsTheVectorOfRfc7636() {
        XCTAssertEqual(PKCE.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"), "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    func testVerifierIsLongRandomAndUrlSafe() {
        let one = PKCE.verifier()
        let two = PKCE.verifier()
        XCTAssertNotEqual(one, two)
        XCTAssertEqual(one.count, 86)
        XCTAssertNil(one.range(of: "[^A-Za-z0-9_-]", options: .regularExpression))
        XCTAssertEqual(PKCE.challenge(one).count, 43)
    }

    func testNonceIsHashedAsLowercaseHexSha256() {
        XCTAssertEqual(AppleNonce.hashed("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        let raw = AppleNonce.raw()
        XCTAssertNotEqual(raw, AppleNonce.raw())
        XCTAssertGreaterThanOrEqual(raw.count, 32)
        XCTAssertNil(raw.range(of: "[^A-Za-z0-9_-]", options: .regularExpression))
    }

    // ── The authorize address ───────────────────────────────────────────

    func testAuthorizeAddress() {
        let url = authorizeURL(base: URL(string: "https://x.supabase.co/")!, provider: .google, redirectTo: "se.altu.draw://auth-callback", challenge: "abc-_123")
        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.host, "x.supabase.co")
        XCTAssertEqual(url.path, "/auth/v1/authorize")
        let items = Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(items, [
            "provider": "google", "redirect_to": "se.altu.draw://auth-callback", "code_challenge": "abc-_123", "code_challenge_method": "s256",
        ])
        // Nothing more is asked for: no scopes, no state of the app's own.
        XCTAssertEqual(authorizeURL(base: URL(string: "http://127.0.0.1:44321")!, provider: .apple, redirectTo: "se.altu.draw://auth-callback", challenge: "c").absoluteString,
                       "http://127.0.0.1:44321/auth/v1/authorize?provider=apple&redirect_to=se.altu.draw://auth-callback&code_challenge=c&code_challenge_method=s256")
    }

    // ── What comes back ─────────────────────────────────────────────────

    func testCallbackWithACode() {
        XCTAssertEqual(parseAuthCallback(URL(string: "se.altu.draw://auth-callback?code=1234-abcd")!), .code("1234-abcd"))
        XCTAssertEqual(parseAuthCallback(URL(string: "se.altu.draw://auth-callback#code=in-fragment")!), .code("in-fragment"))
    }

    func testCallbackWithNothing() {
        XCTAssertEqual(parseAuthCallback(URL(string: "se.altu.draw://auth-callback")!), .none)
        XCTAssertEqual(parseAuthCallback(URL(string: "se.altu.draw://auth-callback?code=")!), .none)
        XCTAssertEqual(parseAuthCallback(URL(string: "se.altu.draw://auth-callback?folder=abc")!), .none)
    }

    func testCallbackCancelled() {
        XCTAssertEqual(
            parseAuthCallback(URL(string: "se.altu.draw://auth-callback?error=user_cancelled_authorize")!),
            .error(cancelled: true, code: "user_cancelled_authorize", description: "")
        )
        XCTAssertEqual(
            parseAuthCallback(URL(string: "se.altu.draw://auth-callback?error=access_denied")!),
            .error(cancelled: true, code: "access_denied", description: "")
        )
        XCTAssertEqual(
            parseAuthCallback(URL(string: "se.altu.draw://auth-callback?error=access_denied&error_code=unexpected_failure&error_description=User+denied+access")!),
            .error(cancelled: true, code: "unexpected_failure", description: "User denied access")
        )
    }

    func testCallbackRefused() {
        XCTAssertEqual(
            parseAuthCallback(URL(string: "se.altu.draw://auth-callback?error=access_denied&error_code=signup_disabled&error_description=Signups%20not%20allowed%20for%20this%20instance")!),
            .error(cancelled: false, code: "signup_disabled", description: "Signups not allowed for this instance")
        )
        XCTAssertEqual(
            parseAuthCallback(URL(string: "se.altu.draw://auth-callback?error=server_error&error_description=Unable+to+exchange+external+code")!),
            .error(cancelled: false, code: "server_error", description: "Unable to exchange external code")
        )
        // An error in the fragment, and an error beside a code: the error wins.
        XCTAssertEqual(
            parseAuthCallback(URL(string: "se.altu.draw://auth-callback?code=x#error=server_error&error_code=bad_oauth_state")!),
            .error(cancelled: false, code: "bad_oauth_state", description: "")
        )
    }

    // ── Settings: the ways in ───────────────────────────────────────────

    func testRelayAddress() {
        XCTAssertTrue(isAppleRelay("abc123@privaterelay.appleid.com"))
        XCTAssertTrue(isAppleRelay("ABC@PrivateRelay.AppleID.com"))
        XCTAssertFalse(isAppleRelay("anna@icloud.com"))
        XCTAssertFalse(isAppleRelay("privaterelay.appleid.com@example.com"))
        XCTAssertFalse(isAppleRelay(""))
    }

    func testSignInMethods() {
        let relay = "abc@privaterelay.appleid.com"
        // An emailed-code account.
        XCTAssertEqual(signInMethods(identities: [AuthIdentity(provider: "email", email: "a@example.com")], email: "a@example.com"),
                       [SignInMethod(kind: .email, email: "a@example.com")])
        // Google only: a code emailed to that address signs in too.
        XCTAssertEqual(signInMethods(identities: [AuthIdentity(provider: "google", email: "a@gmail.com")], email: "a@gmail.com"),
                       [SignInMethod(kind: .email, email: "a@gmail.com"), SignInMethod(kind: .google, email: "a@gmail.com")])
        // Apple with Hide My Email: no code can be typed for a relay address.
        XCTAssertEqual(signInMethods(identities: [AuthIdentity(provider: "apple", email: relay)], email: relay), [SignInMethod(kind: .apple, email: relay)])
        // …until the account has an address of its own.
        XCTAssertEqual(
            signInMethods(identities: [AuthIdentity(provider: "apple", email: relay), AuthIdentity(provider: "email", email: "a@example.com")], email: "a@example.com"),
            [SignInMethod(kind: .email, email: "a@example.com"), SignInMethod(kind: .apple, email: relay)]
        )
        // All three, in the fixed order whatever the server's.
        XCTAssertEqual(
            signInMethods(
                identities: [AuthIdentity(provider: "google", email: "a@gmail.com"), AuthIdentity(provider: "apple", email: "a@icloud.com"), AuthIdentity(provider: "email", email: "a@gmail.com")],
                email: "a@gmail.com"
            ).map(\.kind),
            [.email, .apple, .google]
        )
        // Not known yet (offline): the emailed code, by the address alone.
        XCTAssertEqual(signInMethods(identities: [], email: "a@example.com"), [SignInMethod(kind: .email, email: "a@example.com")])
        XCTAssertEqual(signInMethods(identities: [], email: relay), [])
    }

    // ── The requests ────────────────────────────────────────────────────

    private final class FakeTransport: HTTPTransport, @unchecked Sendable {
        struct Call {
            var method: String
            var path: String
            var query: String
            var body: [String: Any]
            var bearer: String
        }

        var calls: [Call] = []
        var answers: [(Int, [String: Any])] = []
        var offline = false

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            if offline { throw URLError(.notConnectedToInternet) }
            let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
            calls.append(Call(
                method: request.httpMethod ?? "", path: request.url?.path ?? "", query: request.url?.query ?? "", body: body,
                bearer: request.value(forHTTPHeaderField: "Authorization") ?? ""
            ))
            let (status, json) = answers.isEmpty ? (200, [:]) : answers.removeFirst()
            return (try JSONSerialization.data(withJSONObject: json), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    private func session(_ id: String, _ email: String, token: String = "access") -> [String: Any] {
        ["access_token": token, "refresh_token": "refresh-\(id)", "expires_in": 3600, "user": ["id": id, "email": email]]
    }

    private func make(_ stored: StoredSession? = nil) -> (Auth, FakeTransport, MemorySessionStorage) {
        let transport = FakeTransport()
        let storage = MemorySessionStorage(stored)
        let auth = Auth(url: URL(string: "http://server.test")!, anonKey: "anon", transport: transport, storage: storage)
        auth.start()
        return (auth, transport, storage)
    }

    private func stored(_ id: String, _ email: String) -> StoredSession {
        StoredSession(accessToken: "old-access", refreshToken: "old-refresh", expiresAt: Date().timeIntervalSince1970 + 3600, user: SessionUser(email: email, id: id))
    }

    func testIdTokenSignInSendsTheRawNonceAndAdoptsTheSession() async {
        let (auth, transport, storage) = make()
        transport.answers = [(200, session("u1", "abc@privaterelay.appleid.com"))]
        let problem = await auth.signInWithIdToken(provider: .apple, idToken: "id.token.jwt", nonce: "raw-nonce")
        XCTAssertNil(problem)
        XCTAssertEqual(transport.calls.count, 1)
        XCTAssertEqual(transport.calls[0].method, "POST")
        XCTAssertEqual(transport.calls[0].path, "/auth/v1/token")
        XCTAssertEqual(transport.calls[0].query, "grant_type=id_token")
        XCTAssertEqual(transport.calls[0].body as? [String: String], ["provider": "apple", "id_token": "id.token.jwt", "nonce": "raw-nonce"])
        XCTAssertEqual(transport.calls[0].bearer, "Bearer anon")
        XCTAssertEqual(auth.state.user, SessionUser(email: "abc@privaterelay.appleid.com", id: "u1"))
        XCTAssertEqual(storage.load()?.refreshToken, "refresh-u1")
    }

    func testARefusedCodeIsTriedAtTheReviewSignInWhenTheBuildHasIt() async {
        let (auth, transport, storage) = make()
        auth.reviewSignInURL = URL(string: "https://web.test/api/auth/review-code")
        let wrong: [String: Any] = ["code": 403, "error_code": "otp_expired", "msg": "Token has expired or is invalid"]
        transport.answers = [(403, wrong), (200, session("u-review", "review@altu.se"))]
        let problem = await auth.verifyCode("review@altu.se", "424242")
        XCTAssertNil(problem)
        XCTAssertEqual(transport.calls.count, 2)
        XCTAssertEqual(transport.calls[0].path, "/auth/v1/verify")
        XCTAssertEqual(transport.calls[1].path, "/api/auth/review-code")
        XCTAssertEqual(transport.calls[1].body as? [String: String], ["email": "review@altu.se", "code": "424242"])
        XCTAssertEqual(storage.load()?.user.id, "u-review")

        // The route refuses: Auth's own refusal is what the form shows.
        let (other, otherTransport, otherStorage) = make()
        other.reviewSignInURL = URL(string: "https://web.test/api/auth/review-code")
        otherTransport.answers = [(403, wrong), (401, wrong)]
        let refused = await other.verifyCode("a@b.c", "111111")
        XCTAssertEqual(refused, "Token has expired or is invalid")
        XCTAssertNil(otherStorage.load())
    }

    func testWithoutReviewSignInARefusedCodeIsNotTriedAgain() async {
        let (auth, transport, _) = make()
        transport.answers = [(403, ["msg": "Token has expired or is invalid"])]
        let refused = await auth.verifyCode("a@b.c", "111111")
        XCTAssertEqual(refused, "Token has expired or is invalid")
        XCTAssertEqual(transport.calls.count, 1)
        // Too many tries is not a wrong code: not tried again either.
        auth.reviewSignInURL = URL(string: "https://web.test/api/auth/review-code")
        transport.answers = [(429, ["msg": "Request rate limit reached"])]
        _ = await auth.verifyCode("a@b.c", "111111")
        XCTAssertEqual(transport.calls.count, 2)
    }

    func testCodeExchangeSendsTheVerifier() async {
        let (auth, transport, storage) = make()
        transport.answers = [(200, session("u2", "a@gmail.com"))]
        let problem = await auth.exchangeCode("the-code", verifier: "the-verifier")
        XCTAssertNil(problem)
        XCTAssertEqual(transport.calls[0].path, "/auth/v1/token")
        XCTAssertEqual(transport.calls[0].query, "grant_type=pkce")
        XCTAssertEqual(transport.calls[0].body as? [String: String], ["auth_code": "the-code", "code_verifier": "the-verifier"])
        XCTAssertEqual(storage.load()?.user.id, "u2")
    }

    func testARefusedGrantSignsNobodyIn() async {
        let (auth, transport, storage) = make()
        transport.answers = [(400, ["code": 400, "error_code": "bad_code_verifier", "msg": "code challenge does not match previously saved code verifier"])]
        let refused = await auth.exchangeCode("the-code", verifier: "wrong")
        XCTAssertEqual(refused, "code challenge does not match previously saved code verifier")
        XCTAssertNil(auth.state.user)
        XCTAssertNil(storage.load())
        transport.offline = true
        let unreachable = await auth.signInWithIdToken(provider: .apple, idToken: "t", nonce: "n")
        XCTAssertEqual(unreachable.map(friendlyAuthMessage), "No connection. Signing in needs the internet.")
        XCTAssertNil(storage.load())
    }

    func testReauthenticationTakesTheSameAccountsSession() async {
        let (auth, transport, storage) = make(stored("u1", "a@icloud.com"))
        transport.answers = [(200, session("u1", "a@icloud.com", token: "new-access"))]
        let outcome = await auth.reauthenticateWithIdToken(provider: .apple, idToken: "t", nonce: "n", expectedUserId: "u1")
        XCTAssertEqual(outcome, .ok)
        XCTAssertEqual(storage.load()?.accessToken, "new-access")
        XCTAssertEqual(transport.calls.count, 1)
    }

    func testReauthenticationAsAnotherAccountChangesNothingAndEndsThatSignIn() async {
        let (auth, transport, storage) = make(stored("u1", "a@icloud.com"))
        transport.answers = [(200, session("u9", "other@icloud.com", token: "other-access")), (204, [:])]
        let outcome = await auth.reauthenticateWithIdToken(provider: .apple, idToken: "t", nonce: "n", expectedUserId: "u1")
        XCTAssertEqual(outcome, .otherAccount)
        XCTAssertEqual(storage.load()?.accessToken, "old-access")
        XCTAssertEqual(auth.state.user?.id, "u1")
        XCTAssertEqual(transport.calls.count, 2)
        XCTAssertEqual(transport.calls[1].path, "/auth/v1/logout")
        XCTAssertEqual(transport.calls[1].query, "scope=local")
        XCTAssertEqual(transport.calls[1].bearer, "Bearer other-access")

        transport.answers = [(200, session("u9", "other@icloud.com")), (204, [:])]
        let byCode = await auth.reauthenticateWithCode("c", verifier: "v", expectedUserId: "u1")
        XCTAssertEqual(byCode, .otherAccount)
        transport.answers = [(400, ["msg": "invalid id token"])]
        let refused = await auth.reauthenticateWithIdToken(provider: .apple, idToken: "t", nonce: "n", expectedUserId: "u1")
        XCTAssertEqual(refused, .problem("invalid id token"))
        XCTAssertEqual(auth.state.user?.id, "u1")
    }

    func testIdentitiesAreReadFromTheServer() async {
        let (auth, transport, _) = make(stored("u1", "a@example.com"))
        transport.answers = [(200, [
            "id": "u1",
            "identities": [
                ["provider": "google", "identity_data": ["email": "a@gmail.com", "sub": "1"]],
                ["provider": "email", "identity_data": ["email": "a@example.com"]],
                ["provider": "apple", "email": "abc@privaterelay.appleid.com"],
            ],
        ])]
        let identities = await auth.identities()
        XCTAssertEqual(identities, [
            AuthIdentity(provider: "google", email: "a@gmail.com"), AuthIdentity(provider: "email", email: "a@example.com"),
            AuthIdentity(provider: "apple", email: "abc@privaterelay.appleid.com"),
        ])
        XCTAssertEqual(transport.calls[0].method, "GET")
        XCTAssertEqual(transport.calls[0].path, "/auth/v1/user")
        XCTAssertEqual(transport.calls[0].bearer, "Bearer old-access")
        XCTAssertTrue(transport.calls[0].body.isEmpty)
        transport.offline = true
        let unreachable = await auth.identities()
        XCTAssertNil(unreachable)
        let (nobody, _, _) = make()
        let none = await nobody.identities()
        XCTAssertNil(none)
    }
}
