// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import Foundation
import WebKit

#if canImport(UIKit)
import UIKit
public typealias MathHostView = UIView
#else
import AppKit
public typealias MathHostView = NSView
#endif

/// On-device handwritten-math recognition for the iPad (spec §9.7): the
/// same model and the same runtime as the web app (ONNX Runtime Web, in
/// WebAssembly), run in an offscreen `WKWebView`, the way `CanvasLatex`
/// runs KaTeX. The page loads only what the app itself serves through the
/// `altu-math:` scheme: the runtime it bundles (Resources/ort, copied from
/// the web app's package by ios/math-sync.mjs) and the model files
/// (`MathModelFiles`). Its content security policy allows nothing else, so
/// nothing it reads can leave the device.
///
/// The page runs the encoder and the decoder's greedy loop and returns the
/// token ids; decoding them to LaTeX is `MathTokenizer`, shared with tests.
@MainActor
public final class WebMathRecognizer: NSObject, MathRecognizer, WKNavigationDelegate {
    private let bundledModel: URL?
    private let server: URL?
    private var webView: WKWebView?
    private var handler: MathSchemeHandler?
    private var tokenizer: MathTokenizer?
    private var pageReady: CheckedContinuation<Void, Error>?
    private var loading: Task<Void, Error>?
    private weak var host: MathHostView?

    /// - Parameters:
    ///   - bundledModel: a folder with the model files in the app, if any (Debug builds)
    ///   - server: the web app's origin to download the model from (WEB_URL)
    public init(bundledModel: URL?, server: URL?) {
        self.bundledModel = bundledModel
        self.server = server
        super.init()
    }

    /// On iPad a web view runs reliably only inside a window: keep it under
    /// the board, where it is never seen and takes no touches.
    public func attach(to host: MathHostView) {
        self.host = host
        guard let webView else { return }
        place(webView, in: host)
    }

    private func place(_ webView: WKWebView, in host: MathHostView) {
        #if canImport(UIKit)
        if webView.superview?.superview === host { return }
        webView.superview?.removeFromSuperview()
        let cover = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        cover.alpha = 0.011
        cover.isUserInteractionEnabled = false
        cover.accessibilityElementsHidden = true
        cover.addSubview(webView)
        host.insertSubview(cover, at: 0)
        #else
        if webView.superview === host { return }
        host.addSubview(webView)
        #endif
    }

    // ── Loading ────────────────────────────────────────────────────────

    /// Download the model if needed, then start the page and its sessions. Shared by concurrent callers.
    public func load(progress: @escaping (Double) -> Void) async throws {
        if let loading { return try await loading.value }
        let task = Task { @MainActor in
            let report: @Sendable (Double) -> Void = { value in Task { @MainActor in progress(value) } }
            let directory = try await MathModelFiles.ensure(bundled: bundledModel, server: server, progress: report)
            tokenizer = try MathTokenizer(json: Data(contentsOf: directory.appendingPathComponent("tokenizer.json")))
            try await startPage(model: directory)
            let result = try await run("return await load()", [:])
            guard (result as? Bool) == true else { throw CocoaError(.featureUnsupported) }
            progress(1)
        }
        loading = task
        do {
            try await task.value
        } catch {
            loading = nil
            throw error
        }
    }

    private func startPage(model: URL) async throws {
        let handler = MathSchemeHandler(model: model)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(handler, forURLScheme: MathPage.scheme)
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 16, height: 16), configuration: configuration)
        webView.navigationDelegate = self
        #if canImport(UIKit)
        webView.isUserInteractionEnabled = false
        webView.accessibilityElementsHidden = true
        #endif
        self.handler = handler
        self.webView = webView
        if let host { place(webView, in: host) }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            pageReady = continuation
            webView.load(URLRequest(url: MathPage.url))
        }
    }

    // ── Reading ────────────────────────────────────────────────────────

    public func recognize(_ pixels: [Float], progress: @escaping (Double) -> Void) async throws -> String {
        try await load(progress: progress)
        guard let tokenizer else { throw CocoaError(.featureUnsupported) }
        let base64 = pixels.withUnsafeBufferPointer { Data(buffer: $0) }.base64EncodedString()
        let result = try await run("return await recognize(pixels)", ["pixels": base64])
        guard let ids = result as? [NSNumber] else { throw CocoaError(.coderReadCorrupt) }
        return tokenizer.decode(ids.map(\.intValue))
    }

    /// Call into the page. The completion-handler form, which reports the
    /// page's own exception (the async overlay turned it into an
    /// unexplained "InvalidTransition").
    private func run(_ body: String, _ arguments: [String: Any]) async throws -> Any? {
        guard let webView else { throw CocoaError(.featureUnsupported) }
        return try await withCheckedThrowingContinuation { continuation in
            webView.callAsyncJavaScript(body, arguments: arguments, in: nil, in: .page) { result in
                switch result {
                case .success(let value): continuation.resume(returning: value)
                case .failure(let error): continuation.resume(throwing: error)
                }
            }
        }
    }

    // ── Navigation: this page and nothing else ─────────────────────────

    public func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.request.url?.scheme == MathPage.scheme ? .allow : .cancel)
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pageReady?.resume()
        pageReady = nil
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failPage(error) }
    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failPage(error) }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // The system took the page's process (memory): start again next time.
        failPage(CocoaError(.featureUnsupported))
        #if canImport(UIKit)
        webView.superview?.removeFromSuperview()
        #else
        webView.removeFromSuperview()
        #endif
        self.webView = nil
        loading = nil
    }

    private func failPage(_ error: Error) {
        pageReady?.resume(throwing: error)
        pageReady = nil
    }
}

/// The page: ONNX Runtime Web and a greedy decoder, the twin of
/// web/src/app/_lib/board/math/recognizer.ts `OnDeviceMathRecognizer`.
enum MathPage {
    static let scheme = "altu-math"
    static let url = URL(string: "\(scheme)://app/index.html")!

    static let html = """
    <!DOCTYPE html>
    <html>
    <head>
    <meta charset="utf-8">
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src \(scheme): 'unsafe-inline' 'wasm-unsafe-eval'; connect-src \(scheme):">
    <script>
    // A classic script, so `load` and `recognize` exist once the page has
    // loaded (a module script may run after the navigation has finished).
    const START = 1, END = 2, MAX_TOKENS = 256, SIDE = 384;
    let ort = null, encoder = null, decoder = null;
    window.load = async () => {
      if (encoder) return true;
      ort = await import("./ort/ort.wasm.min.mjs");
      ort.env.wasm.wasmPaths = "\(scheme)://app/ort/";
      ort.env.wasm.numThreads = 1;
      const options = { executionProviders: ["wasm"], graphOptimizationLevel: "all" };
      encoder = await ort.InferenceSession.create("\(scheme)://app/model/encoder_model.onnx", options);
      decoder = await ort.InferenceSession.create("\(scheme)://app/model/decoder_model.onnx", options);
      return true;
    };
    window.recognize = async (base64) => {
      const bytes = Uint8Array.from(atob(base64), (c) => c.charCodeAt(0));
      const pixels = new Float32Array(bytes.buffer);
      const input = new ort.Tensor("float32", pixels, [1, 3, SIDE, SIDE]);
      const encoded = (await encoder.run({ pixel_values: input })).last_hidden_state;
      const ids = [START];
      try {
        while (ids.length <= MAX_TOKENS) {
          const inputIds = new ort.Tensor("int64", BigInt64Array.from(ids, BigInt), [1, ids.length]);
          const logits = (await decoder.run({ encoder_hidden_states: encoded, input_ids: inputIds })).logits;
          const [, length, vocab] = logits.dims;
          const data = logits.data, offset = (length - 1) * vocab;
          let best = 0;
          for (let i = 1; i < vocab; i += 1) if (data[offset + i] > data[offset + best]) best = i;
          logits.dispose();
          inputIds.dispose();
          if (best === END) break;
          ids.push(best);
        }
      } finally {
        encoded.dispose();
        input.dispose();
      }
      return ids;
    };
    </script>
    </head>
    <body></body>
    </html>
    """
}

/// Serves the page, the runtime and the model: the only things the web view can load.
final class MathSchemeHandler: NSObject, WKURLSchemeHandler {
    private let model: URL
    private let ort: URL?

    init(model: URL) {
        self.model = model
        ort = Bundle.module.url(forResource: "ort", withExtension: nil)
    }

    private static let types = ["html": "text/html", "mjs": "text/javascript", "wasm": "application/wasm", "onnx": "application/octet-stream"]

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let path = url.path
        var data: Data?
        if path == "/index.html" {
            data = Data(MathPage.html.utf8)
        } else if path.hasPrefix("/ort/"), !path.contains(".."), let ort {
            data = try? Data(contentsOf: ort.appendingPathComponent(String(path.dropFirst("/ort/".count))), options: .mappedIfSafe)
        } else if path.hasPrefix("/model/"), !path.contains("..") {
            data = try? Data(contentsOf: model.appendingPathComponent(String(path.dropFirst("/model/".count))), options: .mappedIfSafe)
        }
        guard let data else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let type = Self.types[url.pathExtension] ?? "application/octet-stream"
        let response = HTTPURLResponse(
            url: url, statusCode: 200, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": type + (type.hasPrefix("text/") ? "; charset=utf-8" : ""), "Content-Length": "\(data.count)", "Access-Control-Allow-Origin": "*"]
        )!
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}
