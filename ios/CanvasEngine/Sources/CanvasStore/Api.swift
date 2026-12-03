// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// The answer of one of the web server's own routes (web: `ApiResult`).
public struct ApiResult: @unchecked Sendable {
    /// Nil when the route answered 2xx; else its `{ "error": … }` code,
    /// `not_configured` for a bare 404 (the route is not set up on this
    /// deployment), `failed` for anything else, `offline` when the server
    /// was not reached.
    public var error: String?
    public var json: [String: Any]
    public var status: Int

    public init(error: String?, json: [String: Any] = [:], status: Int) {
        self.error = error
        self.json = json
        self.status = status
    }
}

/// Calls to the web server's own routes (`/api/**`): linking an App Store
/// purchase, account deletion. They carry identifiers only — never notes,
/// images or exports — and the account's Supabase access token as a bearer
/// token. Mirrors web/src/app/_lib/api.ts.
///
/// The server's address is part of the build (WEB_URL in Config.xcconfig). A
/// build without one has no such routes: every call answers `not_configured`,
/// which is also what a self-hosted server without the keys answers.
public final class ApiClient: @unchecked Sendable {
    private let base: URL?
    private let transport: HTTPTransport
    private let token: () async -> String?

    public init(base: URL?, transport: HTTPTransport, token: @escaping () async -> String?) {
        self.base = base
        self.transport = transport
        self.token = token
    }

    public var configured: Bool { base != nil }

    public func call(_ path: String, _ body: [String: Any] = [:]) async -> ApiResult {
        guard let base, var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            return ApiResult(error: "not_configured", status: 404)
        }
        components.path = (components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path) + path
        guard let url = components.url else { return ApiResult(error: "not_configured", status: 404) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(await token() ?? "")", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, response) = try? await transport.send(request) else { return ApiResult(error: "offline", status: 0) }
        // Not JSON (a 404 page): the route is not set up on this deployment.
        let json = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]) ?? [:]
        let ok = (200..<300).contains(response.statusCode)
        let error = ok ? nil : (json["error"] as? String) ?? (response.statusCode == 404 ? "not_configured" : "failed")
        return ApiResult(error: error, json: json, status: response.statusCode)
    }
}
