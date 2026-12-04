// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasStore
import CommonCrypto
import CryptoKit
import XCTest

/// Sign in with Apple and with Google on the iPad (the web's
/// web/e2e/social.mjs). No real Apple or Google account can be used here, so
/// the provider's own step is stood in for (Canvas/Debug/TestSocialProvider.swift)
/// and everything around it is the app's real code:
///
/// - **Google**: the app builds the authorize address with its PKCE challenge,
///   and the test asks the local Auth server for it (which answers with a
///   redirect to accounts.google.com: the provider is switched on with dummy
///   ids). The web sheet's answer is given: a cancel, an error, or the
///   callback address with a real PKCE code that the local Auth server issued
///   for the challenge of the test's verifier. That code comes from an
///   emailed-code sign-in started with the same challenge (`/otp` +
///   `/verify`), not from Google; the app's exchange of it
///   (`grant_type=pkce`) is real.
/// - **Apple**: the system sheet's answer (an identity token and an
///   authorization code) is given. The app sends the token and the nonce to
///   Auth (`grant_type=id_token`); the local Auth server cannot check a token
///   Apple did not sign, so the app's transport answers that one request with
///   a session the test made for the account by emailed code. The test checks
///   that the nonce sent hashes to the one given to Apple.
@MainActor
final class SocialSignInTests: AccountTestCase {
    static let verifier = String(repeating: "abcdefghijKLMNOPQRST0123456789-_", count: 3).prefix(86).description
    static let relayNote = "If you choose Hide My Email with Apple, you get a separate account from the one with your own email address."

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
    }

    private var social: Row { state["social"] as? Row ?? [:] }

    private func press(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        let found = element(identifier)
        XCTAssertTrue(found.waitForExistence(timeout: 10), "no \(identifier)", file: file, line: line)
        until("\(identifier) to be enabled", file: file, line: line) { found.isEnabled && found.isHittable }
        found.tap()
    }

    private func signedOut(_ providers: String?, social script: String? = nil, extra: [String: String] = [:]) {
        environment = extra
        if let providers { environment["UITEST_AUTH_PROVIDERS"] = providers }
        if let script { environment["UITEST_SOCIAL"] = script }
        environment["UITEST_PKCE_VERIFIER"] = SocialSignInTests.verifier
        launchApp(session: nil)
        XCTAssertTrue(element("sign-in-page").waitForExistence(timeout: 10), "the sign-in page")
    }

    // ── Which buttons ───────────────────────────────────────────────────

    func test_social_001_social_002_nothingConfiguredShowsNoProviderButtons() {
        signedOut(nil)
        XCTAssertEqual(element("sign-title").label, "Sign in", "social-002")
        XCTAssertTrue(element("sign-email").exists && element("sign-submit").exists, "social-002: the email form as before")
        XCTAssertFalse(exists("sign-in-providers"), "social-001")
        XCTAssertFalse(exists("sign-in-apple"), "social-001")
        XCTAssertFalse(exists("sign-in-google"), "social-001")
        XCTAssertFalse(exists("sign-in-relay-note"), "social-001")
    }

    func test_social_004_social_005_social_006_social_008_social_009_social_011_buttonsWhenConfigured() {
        signedOut("google, apple")
        let apple = element("sign-in-apple")
        let google = element("sign-in-google")
        XCTAssertTrue(apple.waitForExistence(timeout: 5) && google.exists, "social-002")
        XCTAssertEqual(apple.label, "Sign in with Apple", "social-005")
        XCTAssertEqual(google.label, "Sign in with Google", "social-005")
        XCTAssertLessThan(apple.frame.minY, google.frame.minY, "social-004: Apple first")
        XCTAssertLessThan(google.frame.maxY, element("sign-email").frame.minY, "social-009: the emailed code below")
        XCTAssertTrue(element("sign-submit").exists, "social-009")
        XCTAssertEqual(apple.frame.height, google.frame.height, accuracy: 1, "social-006: the same size")
        XCTAssertEqual(apple.frame.width, google.frame.width, accuracy: 1, "social-006: the same size")
        XCTAssertGreaterThanOrEqual(apple.frame.height, 44, "social-006")
        XCTAssertEqual(element("sign-in-relay-note").label, SocialSignInTests.relayNote, "social-008")

        // In Swedish. Apple's own button draws its title itself, in the languages
        // the app bundle declares (English only), so it stays "Sign in with Apple";
        // the Google title and the line are the app's and follow its language.
        app.terminate()
        environment = ["UITEST_AUTH_PROVIDERS": "apple,google"]
        launchApp(session: nil, arguments: ["-altu-draw.lang", "sv", "-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"])
        XCTAssertTrue(element("sign-in-apple").waitForExistence(timeout: 10), "social-011")
        XCTAssertFalse(element("sign-in-apple").label.isEmpty, "social-011: Apple's button, with the system's title")
        XCTAssertEqual(element("sign-in-google").label, "Logga in med Google", "social-011")
        XCTAssertEqual(element("sign-in-relay-note").label, "Väljer du Dölj min e-postadress hos Apple får du ett annat konto än det med din egen e-postadress.", "social-011")

        app.terminate()
        signedOut("google")
        XCTAssertTrue(element("sign-in-google").waitForExistence(timeout: 5), "google only")
        XCTAssertFalse(exists("sign-in-apple"), "google only")
        XCTAssertFalse(exists("sign-in-relay-note"), "google only: the Hide My Email line is Apple's")
    }

    // ── Google: the web sheet ───────────────────────────────────────────

    func test_social_012_social_015_social_017_social_019_social_022_social_023_social_025_social_027_google() throws {
        let challenge = PKCEProbe.challenge(SocialSignInTests.verifier)
        // Cancelled in the sheet: back on the page, nothing said.
        signedOut("apple,google", social: #"{"google":"cancel"}"#)
        press("sign-in-google")
        until("the authorize address") { !(self.social["authorize"] as? String ?? "").isEmpty }
        let authorize = try XCTUnwrap(URLComponents(string: social["authorize"] as? String ?? ""))
        let query = Dictionary(uniqueKeysWithValues: (authorize.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual("\(authorize.scheme ?? "")://\(authorize.host ?? ""):\(authorize.port ?? 0)\(authorize.path)", "http://127.0.0.1:44321/auth/v1/authorize", "social-012")
        XCTAssertEqual(query, ["provider": "google", "redirect_to": "se.altu.draw://auth-callback", "code_challenge": challenge, "code_challenge_method": "s256"], "social-012, social-015: no scopes")
        // The local Auth server takes it and sends the browser on to Google.
        let onward = PKCEProbe.redirect(authorize.url!)
        XCTAssertEqual(onward?.status, 302, "social-012")
        XCTAssertEqual(onward?.location.host, "accounts.google.com", "social-012: \(onward?.location.absoluteString ?? "")")
        settle(1)
        XCTAssertTrue(exists("sign-in-page"), "social-017")
        XCTAssertFalse(exists("sign-error"), "social-017: a cancel says nothing")
        XCTAssertTrue(element("sign-in-google").isEnabled, "social-017: the buttons work again")

        // The Auth server came back with an error.
        app.terminate()
        signedOut(
            "apple,google",
            social: #"{"google":"se.altu.draw://auth-callback?error=server_error&error_code=unexpected_failure&error_description=Unable+to+exchange+external+code"}"#
        )
        press("sign-in-google")
        XCTAssertTrue(element("sign-error").waitForExistence(timeout: 10), "social-019")
        XCTAssertEqual(element("sign-error").label, "Signing in with Google didn't work. Try again, or use an emailed code.", "social-019")
        XCTAssertFalse(exists("library-page"), "social-019")

        // Back with a code: the app exchanges it with its verifier and is signed in.
        let email = AccountTestCase.address("google")
        let callback = try XCTUnwrap(PKCEProbe.code(email: email, challenge: challenge), "the local stack issued no PKCE code")
        app.terminate()
        signedOut("apple,google", social: "{\"google\":\"\(callback.absoluteString)\"}")
        press("sign-in-google")
        until("social-022, social-023: the library", timeout: 20) { self.exists("library-page") && self.state["accountReady"] as? Bool == true }
        XCTAssertEqual(state["email"] as? String, email, "social-023")
        XCTAssertEqual(state["session"] as? Bool, true, "social-022: the server took the code and the verifier")
        XCTAssertEqual((state["accounts"] as? [String])?.count, 1, "social-023: the account's database")
        account("settings")
        XCTAssertEqual(element("settings-email").label, email, "social-025")
        account("close")

        // Signing out wipes the device as after an emailed-code sign-in.
        element("account-button").tap()
        XCTAssertTrue(element("account-panel").waitForExistence(timeout: 5), "social-027")
        element("sign-out").tap()
        XCTAssertTrue(element("sign-out-confirm").waitForExistence(timeout: 10), "social-027")
        element("sign-out-confirm").tap()
        XCTAssertTrue(element("sign-in-page").waitForExistence(timeout: 15), "social-027")
        let left = state
        XCTAssertEqual(left["session"] as? Bool, false, "social-027")
        XCTAssertEqual(left["user"] as? String, "", "social-027")
        XCTAssertEqual((left["accounts"] as? [String]) ?? ["?"], [], "social-027: the account's database")
        XCTAssertEqual((left["support"] as? [String]) ?? ["?"], [], "social-027: Application Support")
        XCTAssertEqual((left["cacheFiles"] as? [String]) ?? ["?"], [], "social-027: Caches")
    }

    // ── Apple: the system sheet ─────────────────────────────────────────

    func test_social_017_social_019_social_023_appleIdTokenSignIn() throws {
        let email = AccountTestCase.address("apple")
        let session = try XCTUnwrap(now(60) { try await AccountTestCase.session(email) })
        let grant = SocialSignInTests.grant(session)

        signedOut("apple,google", social: #"{"apple":"cancel"}"#)
        press("sign-in-apple")
        settle(1)
        XCTAssertFalse(exists("sign-error"), "social-017: a cancel says nothing")
        XCTAssertTrue(exists("sign-in-page"), "social-017")

        app.terminate()
        signedOut("apple,google", social: #"{"apple":"fail"}"#)
        press("sign-in-apple")
        XCTAssertTrue(element("sign-error").waitForExistence(timeout: 10), "social-019")
        XCTAssertEqual(element("sign-error").label, "Signing in with Apple didn't work. Try again, or use an emailed code.", "social-019")

        app.terminate()
        signedOut("apple,google", social: #"{"apple":{"idToken":"test-apple-id-token","code":"c.test"}}"#, extra: ["UITEST_ID_TOKEN_GRANT": grant])
        press("sign-in-apple")
        until("social-023: the library", timeout: 20) { self.exists("library-page") && self.state["accountReady"] as? Bool == true }
        XCTAssertEqual(state["user"] as? String, session.user.id, "social-023")
        let hashed = social["hashedNonce"] as? String ?? ""
        XCTAssertNotNil(hashed.range(of: "^[0-9a-f]{64}$", options: .regularExpression), "Apple is given a SHA-256 (\(hashed))")
        XCTAssertEqual(social["nonceMatched"] as? String, "yes", "the server is given the nonce whose hash Apple was given")
    }

    // ── Settings ────────────────────────────────────────────────────────

    func test_social_030_social_031_social_032_settingsShowsHowTheAccountSignsIn() throws {
        // An account made by emailed code: nothing more is said (identities read from the server).
        let plain = try XCTUnwrap(now(60) { try await AccountTestCase.session(AccountTestCase.address("plain")) })
        environment = ["UITEST_AUTH_PROVIDERS": "apple,google"]
        launchApp(session: plain)
        account("settings")
        XCTAssertTrue(element("settings-email").waitForExistence(timeout: 10))
        until("the account's identities") { ((self.social["identities"] as? [Row]) ?? []).contains { $0["provider"] as? String == "email" } }
        XCTAssertFalse(exists("sign-in-methods"), "social-030")
        XCTAssertFalse(exists("change-email-hint"), "social-030")
        XCTAssertFalse(exists("relay-note"), "social-030")
        XCTAssertTrue(exists("change-email-open"), "social-030: change email stays")
        app.terminate()

        // The same address with Apple as well.
        let own = AccountTestCase.address("own")
        let both = try XCTUnwrap(now(60) { try await AccountTestCase.session(own) })
        environment = ["UITEST_AUTH_PROVIDERS": "apple,google", "UITEST_IDENTITIES": #"[{"provider":"email","email":"\#(own)"},{"provider":"apple","email":"\#(own)"}]"#]
        launchApp(session: both)
        account("settings")
        XCTAssertTrue(element("sign-in-methods").waitForExistence(timeout: 10), "social-030")
        XCTAssertEqual(element("sign-in-methods").label, "Sign-in methods: Email code · Apple (\(own))", "social-030")
        XCTAssertEqual(element("change-email-hint").label, "Sign in with Apple keeps working after the change. Codes and receipts go to the new address.", "social-032")
        XCTAssertFalse(exists("relay-note"), "social-030")
        app.terminate()

        // Apple with Hide My Email: the relay address is the account's.
        let relay = "ipad-relay-\(UUID().uuidString.prefix(8).lowercased())@privaterelay.appleid.com"
        let hidden = try XCTUnwrap(now(60) { try await AccountTestCase.session(relay) })
        environment = ["UITEST_AUTH_PROVIDERS": "apple,google", "UITEST_IDENTITIES": #"[{"provider":"apple","email":"\#(relay)"}]"#]
        launchApp(session: hidden)
        account("settings")
        XCTAssertTrue(element("sign-in-methods").waitForExistence(timeout: 10), "social-030")
        XCTAssertEqual(element("sign-in-methods").label, "Sign-in methods: Apple (\(relay))", "social-030")
        XCTAssertEqual(element("relay-note").label, "This is a private relay address from Apple (Hide My Email). Email from us reaches you through it.", "social-031")
        XCTAssertEqual(
            element("change-email-hint").label,
            "Your account's address is a private relay address from Apple. If you change it to an address of your own, you can also sign in with a code emailed there. Sign in with Apple keeps working.",
            "social-030"
        )
        XCTAssertTrue(exists("change-email-open"), "social-009: change email stays")
    }

    /// `UITEST_ID_TOKEN_GRANT`: the session the stand-in answers the id-token grant with.
    static func grant(_ session: StoredSession, idToken: String = "test-apple-id-token") -> String {
        let body: [String: Any] = [
            "idToken": idToken,
            "session": [
                "access_token": session.accessToken, "refresh_token": session.refreshToken, "expires_at": session.expiresAt, "token_type": "bearer",
                "user": ["id": session.user.id, "email": session.user.email],
            ] as [String: Any],
        ]
        return String(decoding: try! JSONSerialization.data(withJSONObject: body), as: UTF8.self)
    }
}

/// The local Auth server, asked the way a browser would (no redirect followed).
enum PKCEProbe {
    static func challenge(_ verifier: String) -> String {
        Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    private final class Stop: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    /// The status and Location of one request.
    static func redirect(_ url: URL) -> (status: Int, location: URL)? {
        let session = URLSession(configuration: .ephemeral, delegate: Stop(), delegateQueue: nil)
        var out: (Int, URL)?
        let done = DispatchSemaphore(value: 0)
        var request = URLRequest(url: url)
        request.setValue(LocalStack.anonKey, forHTTPHeaderField: "apikey")
        session.dataTask(with: request) { _, response, _ in
            if let http = response as? HTTPURLResponse, let text = http.value(forHTTPHeaderField: "Location"), let location = URL(string: text) {
                out = (http.statusCode, location)
            }
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 10)
        return out.map { (status: $0.0, location: $0.1) }
    }

    private static func sha224Hex(_ text: String) -> String {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA224_DIGEST_LENGTH))
        let bytes = Array(text.utf8)
        CC_SHA224(bytes, CC_LONG(bytes.count), &digest)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// A PKCE code the local Auth server issues for `challenge`, as the
    /// address it sends the app back to: a new account's emailed-code
    /// sign-in started with the challenge, confirmed through the link form
    /// of `/verify` (whose token is "pkce_" + SHA-224(email + code)).
    static func code(email: String, challenge: String) -> URL? {
        var otp = URLRequest(url: LocalStack.url.appendingPathComponent("auth/v1/otp"))
        otp.httpMethod = "POST"
        otp.setValue(LocalStack.anonKey, forHTTPHeaderField: "apikey")
        otp.setValue("application/json", forHTTPHeaderField: "Content-Type")
        otp.httpBody = try? JSONSerialization.data(withJSONObject: [
            "email": email, "create_user": true, "code_challenge": challenge, "code_challenge_method": "s256",
        ])
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: otp) { _, _, _ in done.signal() }.resume()
        _ = done.wait(timeout: .now() + 10)
        guard let mail = LocalStack.email(to: email), let code = LocalStack.code(in: mail.text) else { return nil }
        var verify = URLComponents(url: LocalStack.url.appendingPathComponent("auth/v1/verify"), resolvingAgainstBaseURL: false)!
        verify.queryItems = [
            URLQueryItem(name: "token", value: "pkce_" + sha224Hex(email + code)), URLQueryItem(name: "type", value: "signup"),
            URLQueryItem(name: "redirect_to", value: "se.altu.draw://auth-callback"),
        ]
        guard let back = redirect(verify.url!)?.location, back.query?.contains("code=") == true else { return nil }
        return back
    }
}
