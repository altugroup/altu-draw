// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasStore
import Foundation

/// Where the app's Supabase server is. The values come from Config.xcconfig
/// through Info.plist, so the App Store build is fixed to our server and a
/// self-hosted build to its own (docs/PLAN.md §3).
enum AppConfig {
    static let supabaseURL: URL? = {
        guard let text = Bundle.main.object(forInfoDictionaryKey: "SupabaseURL") as? String else {
            return nil
        }
        return URL(string: text)
    }()

    static let supabaseAnonKey: String =
        Bundle.main.object(forInfoDictionaryKey: "SupabaseAnonKey") as? String ?? ""

    private static func link(_ key: String) -> URL? {
        guard let text = Bundle.main.object(forInfoDictionaryKey: key) as? String, !text.isEmpty, let url = URL(string: text), url.scheme != nil
        else { return nil }
        return url
    }

    /// Where the app's source code is offered (AGPL-3.0 §13). Whoever ships a
    /// changed build sets SOURCE_URL to their own repository.
    static let sourceURL = link("SourceURL") ?? URL(string: "https://github.com/altugroup/altu-draw")!

    /// The service's terms and privacy policy, when the build names them
    /// (TERMS_URL / PRIVACY_URL): the sign-in page then shows the terms line.
    static let termsURL = link("TermsURL")
    static let privacyURL = link("PrivacyURL")

    /// The same two pages in Swedish, when the build names them
    /// (TERMS_URL_SV / PRIVACY_URL_SV); otherwise the ones above.
    static func terms(_ lang: Lang) -> URL? { lang == .sv ? link("TermsURLSv") ?? termsURL : termsURL }
    static func privacy(_ lang: Lang) -> URL? { lang == .sv ? link("PrivacyURLSv") ?? privacyURL : privacyURL }
    static func support(_ lang: Lang) -> URL? { lang == .sv ? link("SupportURLSv") ?? link("SupportURL") : link("SupportURL") }

    /// Where to write to the operator (CONTACT_EMAIL), if the build says.
    static let contactEmail: String? = {
        guard let text = Bundle.main.object(forInfoDictionaryKey: "ContactEmail") as? String, text.contains("@") else { return nil }
        return text
    }()

    /// The web server whose own routes the app calls (WEB_URL): linking an
    /// App Store purchase to the account, and account deletion. Nil: the
    /// build names none, and both answer "not available".
    static let webBaseURL: URL? = {
        #if DEBUG
        if let text = ProcessInfo.processInfo.environment["UITEST_WEB_URL"] { return text.isEmpty ? nil : URL(string: text) }
        #endif
        return link("WebBaseURL")
    }()

    /// The web server's App Review sign-in (REVIEW_SIGNIN = 1 with WEB_URL;
    /// spec §17.1): where a refused code is tried once more. The review
    /// account's address and code are on the server only.
    static let reviewSignInURL: URL? = {
        let text = (Bundle.main.object(forInfoDictionaryKey: "ReviewSignIn") as? String ?? "").lowercased()
        guard text == "1" || text == "yes" || text == "true", let webBaseURL else { return nil }
        return webBaseURL.appendingPathComponent("api/auth/review-code")
    }()

    /// Whether the web sells Plus through Stripe Managed Payments (Link is
    /// the seller) or the operator sells directly (STRIPE_MANAGED = 1, as
    /// the web's NEXT_PUBLIC_STRIPE_MANAGED). Only decides which seller's
    /// name Settings shows for a subscription bought on the web.
    static let stripeManaged: Bool = {
        let text = (Bundle.main.object(forInfoDictionaryKey: "StripeManaged") as? String ?? "").lowercased()
        return text == "1" || text == "yes" || text == "true"
    }()

    /// Which "Sign in with …" buttons the sign-in page shows beside the
    /// emailed code (AUTH_PROVIDERS: apple, google). None unless the build
    /// says so: a self-hosted build looks as it always did.
    static let authProviders: [AuthProvider] = {
        #if DEBUG
        if let text = ProcessInfo.processInfo.environment["UITEST_AUTH_PROVIDERS"] { return parseAuthProviders(text) }
        #endif
        return parseAuthProviders(Bundle.main.object(forInfoDictionaryKey: "AuthProviders") as? String)
    }()

    /// Where Supabase Auth sends the app back to after Google (it must be in
    /// the server's list of redirect addresses). Nothing registers the scheme
    /// with the system: the web sign-in sheet hands the address back itself.
    static let authCallbackScheme = "se.altu.draw"
    static let authCallback = "se.altu.draw://auth-callback"

    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
}
