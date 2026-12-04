// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import Foundation
import JavaScriptCore

/// The computer algebra behind "Autocomplete" (spec §9.7): the web app's own
/// code (web/src/app/_lib/board/math/cas.ts, with the Compute Engine) run in
/// JavaScriptCore, so both apps offer the same results. `Resources/cas/cas.js`
/// is bundled by ios/cas-sync.mjs and is not committed. Everything runs on
/// the device, on a queue of its own; the script is loaded on first use.
public final class JavaScriptCas: AutocompleteEngine, @unchecked Sendable {
    public enum Failure: Error { case missingScript, scriptFailed(String) }

    private let queue = DispatchQueue(label: "se.altu.draw.cas", qos: .userInitiated)
    private let scriptURL: URL?
    /// Made on `queue` and used only there.
    private var context: JSContext?
    private var function: JSValue?

    /// The bundled script.
    public static var bundledScript: URL? { Bundle.module.url(forResource: "cas", withExtension: "js", subdirectory: "cas") }

    /// `scriptURL` nil: the bundled script.
    public init(scriptURL: URL? = nil) {
        self.scriptURL = scriptURL ?? Self.bundledScript
    }

    public func autocompleteOptions(_ latex: String) async throws -> [AutocompleteOption]? {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                continuation.resume(with: Result { try run(latex) })
            }
        }
    }

    /// On `queue`.
    private func run(_ latex: String) throws -> [AutocompleteOption]? {
        let call = try loaded()
        guard let json = call.call(withArguments: [latex])?.toString(), let data = json.data(using: .utf8) else {
            throw Failure.scriptFailed(context?.exception?.toString() ?? "no result")
        }
        if let exception = context?.exception, !exception.isUndefined {
            context?.exception = nil
            throw Failure.scriptFailed(exception.toString())
        }
        return try JSONDecoder().decode([AutocompleteOption]?.self, from: data)
    }

    /// The script's `altuAutocomplete`, loading the script the first time.
    private func loaded() throws -> JSValue {
        if let function { return function }
        guard let scriptURL, let source = try? String(contentsOf: scriptURL, encoding: .utf8) else { throw Failure.missingScript }
        guard let context = JSContext() else { throw Failure.scriptFailed("no JavaScript context") }
        context.evaluateScript(source, withSourceURL: scriptURL)
        if let exception = context.exception, !exception.isUndefined { throw Failure.scriptFailed(exception.toString()) }
        guard let call = context.objectForKeyedSubscript("altuAutocomplete"), call.isObject else {
            throw Failure.scriptFailed("altuAutocomplete is missing")
        }
        self.context = context
        function = call
        return call
    }
}
