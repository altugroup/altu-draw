// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CoreGraphics
import Foundation
import WebKit

#if canImport(UIKit)
import UIKit
public typealias LatexHostView = UIView
#else
import AppKit
public typealias LatexHostView = NSView
#endif

/// A text box to draw with its LaTeX rendered (spec §9.6 "LaTeX").
public struct LatexJob: Hashable, Sendable {
    public var text: String
    /// The box's width, font size and stored height, in board units.
    public var width: Double
    public var fontSize: Double
    public var minHeight: Double
    public var color: String
    /// Device pixels per board unit in the picture (zoom × screen scale).
    public var scale: Double

    public init(text: String, width: Double, fontSize: Double, minHeight: Double, color: String, scale: Double) {
        self.text = text
        self.width = width
        self.fontSize = fontSize
        self.minHeight = minHeight
        self.color = color
        self.scale = scale
    }

    public init(_ box: TextBox, scale: Double) {
        self.init(text: box.text, width: box.width, fontSize: box.fontSize, minHeight: box.height, color: box.color, scale: scale)
    }
}

/// A rendered text box.
public struct LatexPicture {
    public let image: CGImage
    /// Where the picture goes, in board units from the box's top-left
    /// corner. It covers the box and whatever reaches outside it (a formula
    /// wider than its box), with a small margin.
    public let rect: CGRect
    /// The box's height as shown (CSS `offsetHeight`), in board units: at
    /// least the stored height, more when the formula is taller.
    public let height: Double
    /// Device pixels per board unit the picture was made at (the job's
    /// scale, or less when that would be too large a bitmap).
    public let scale: Double
}

/// Where a picture goes on a surface, in device pixels with y down: the
/// box's place under `camera`, moved to whole pixels so the picture is not
/// resampled when it was made at the surface's scale.
public func latexPlacement(_ picture: LatexPicture, box: TextBox, camera: Camera, dpr: Double) -> CGRect {
    let k = camera.zoom * dpr
    let x = ((box.x + Double(picture.rect.minX)) * camera.zoom + camera.x) * dpr
    let y = ((box.y + Double(picture.rect.minY)) * camera.zoom + camera.y) * dpr
    return CGRect(x: x.rounded(), y: y.rounded(), width: Double(picture.rect.width) * k, height: Double(picture.rect.height) * k)
}

/// Where WebKit set each UTF-16 unit of a plain text (tests compare the Core
/// Text layout of `CanvasRender` with it).
public struct WebTextMeasure {
    public let height: Double
    /// x, y, width, height from the box's top-left corner; nil for a unit
    /// with no box of its own (a line feed, the second half of a pair).
    public let chars: [[Double]?]
}

/// KaTeX in an offscreen `WKWebView`, snapshotted (docs/PLAN.md §3). One web
/// view renders one box at a time; callers cache the pictures
/// (`LatexCache`). The page loads only what the app bundles, through its own
/// URL scheme; there is no script bridge into the app.
@MainActor
public final class LatexRenderer: NSObject, WKNavigationDelegate {
    /// No picture is larger than this on either side, in device pixels.
    public static let maxPixels = 4096.0
    /// Transparent margin around the content, in device pixels.
    private static let margin = 2.0

    public let webView: WKWebView
    private var loaded = false
    private var failed = false
    private var busy = false
    private var queue: [() -> Void] = []

    /// - Parameter fontURL: Hanken Grotesk, for the text around formulas.
    public init(fontURL: URL) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(LatexSchemeHandler(fontURL: fontURL), forURLScheme: LatexPage.scheme)
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.suppressesIncrementalRendering = true
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 512, height: 512), configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        #if canImport(UIKit)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.isUserInteractionEnabled = false
        webView.accessibilityElementsHidden = true
        #else
        webView.setValue(false, forKey: "drawsBackground")
        #endif
        webView.load(URLRequest(url: LatexPage.url))
    }

    /// On iPad a web view only paints inside a window: put it under the
    /// board, where it is never seen and takes no touches.
    public func attach(to host: LatexHostView) {
        #if canImport(UIKit)
        if webView.superview?.superview === host { return }
        // The web view itself stays fully opaque (a snapshot carries its
        // alpha); the view around it is what hides it.
        let cover = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        cover.alpha = 0.011 // just above the threshold under which UIKit stops painting a view
        cover.isUserInteractionEnabled = false
        cover.accessibilityElementsHidden = true
        cover.addSubview(webView)
        host.insertSubview(cover, at: 0)
        #else
        if webView.superview === host { return }
        host.addSubview(webView)
        #endif
        webView.frame.origin = CGPoint(x: 0, y: 0)
    }

    // ── Navigation: this page and nothing else ─────────────────────────

    public func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.request.url?.scheme == LatexPage.scheme ? .allow : .cancel)
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded = true
        next()
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { fail() }
    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { fail() }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // The system took the page's process (memory): load it again; the
        // job that was running reports nothing and its caller asks again.
        loaded = false
        busy = false
        webView.load(URLRequest(url: LatexPage.url))
    }

    private func fail() {
        failed = true
        next()
    }

    // ── Jobs, one at a time ────────────────────────────────────────────

    private func enqueue(_ job: @escaping () -> Void) {
        queue.append(job)
        next()
    }

    private func next() {
        guard (loaded || failed), !busy, !queue.isEmpty else { return }
        busy = true
        queue.removeFirst()()
    }

    private func done() {
        busy = false
        next()
    }

    private var hostScale: Double {
        #if canImport(UIKit)
        return Double(webView.window?.screen.scale ?? webView.traitCollection.displayScale)
        #else
        return Double(webView.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1)
        #endif
    }

    private func show(_ job: [String: Any], _ completion: @escaping ([String: Any]?) -> Void) {
        if failed {
            completion(nil)
            return
        }
        webView.callAsyncJavaScript("return await show(job)", arguments: ["job": job], in: nil, in: .page) { result in
            switch result {
            case .success(let value): completion(value as? [String: Any])
            case .failure: completion(nil)
            }
        }
    }

    private func jobFields(_ job: LatexJob, plain: Bool, cssScale: Double) -> [String: Any] {
        var fields: [String: Any] = [
            "color": job.color, "fontSize": job.fontSize, "left": 0, "lineHeight": TEXT_LINE_HEIGHT, "minHeight": job.minHeight,
            "padX": TEXT_PADDING.x, "padY": TEXT_PADDING.y, "scale": cssScale, "top": 0, "width": job.width,
        ]
        if plain {
            fields["plain"] = job.text
        } else {
            fields["segments"] = splitLatex(job.text).map { segment -> [String: Any] in
                switch segment {
                case .text(let text): return ["text": text]
                case .math(let display, let tex): return ["display": display, "tex": tex]
                }
            }
        }
        return fields
    }

    /// Render one box. `completion` gets nil when the page could not be
    /// loaded or the picture not taken.
    public func render(_ job: LatexJob, completion: @escaping (LatexPicture?) -> Void) {
        enqueue { [self] in
            let host = hostScale
            // First at scale 1 to learn how large the content is.
            show(jobFields(job, plain: false, cssScale: 1)) { [self] measured in
                guard let measured, let height = measured["height"] as? Double, let minX = measured["minX"] as? Double,
                      let minY = measured["minY"] as? Double, let maxX = measured["maxX"] as? Double, let maxY = measured["maxY"] as? Double
                else {
                    completion(nil)
                    done()
                    return
                }
                // Glyphs reach a little outside their boxes (an integral sign, an italic's tail).
                let margin = max(Self.margin, (0.3 * job.fontSize * min(job.scale, 8)).rounded(.up))
                var scale = job.scale
                let widest = max(maxX - minX, maxY - minY)
                if widest * scale + 2 * margin > Self.maxPixels { scale = (Self.maxPixels - 2 * margin) / widest }
                // Whole points for the web view: a multiple of the screen's scale in pixels.
                let step = max(1, host.rounded(.up))
                let pixelWidth = (((maxX - minX) * scale + 2 * margin) / step).rounded(.up) * step
                let pixelHeight = (((maxY - minY) * scale + 2 * margin) / step).rounded(.up) * step
                let viewSize = CGSize(width: pixelWidth / host, height: pixelHeight / host)
                webView.frame.size = viewSize
                var fields = jobFields(job, plain: false, cssScale: scale / host)
                fields["left"] = (margin - minX * scale) / host
                fields["top"] = (margin - minY * scale) / host
                show(fields) { [self] placed in
                    guard placed != nil else {
                        completion(nil)
                        done()
                        return
                    }
                    let configuration = WKSnapshotConfiguration()
                    configuration.rect = CGRect(origin: .zero, size: viewSize)
                    configuration.snapshotWidth = NSNumber(value: Double(viewSize.width))
                    webView.takeSnapshot(with: configuration) { [self] image, _ in
                        var picture: LatexPicture?
                        #if canImport(UIKit)
                        let cgImage = image?.cgImage
                        #else
                        let cgImage = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                        #endif
                        if let cgImage {
                            // The picture's own pixel size says what scale it was taken at.
                            let actual = scale * Double(cgImage.width) / pixelWidth
                            picture = LatexPicture(
                                image: cgImage,
                                rect: CGRect(
                                    x: minX - margin / scale, y: minY - margin / scale, width: pixelWidth / scale, height: pixelHeight / scale
                                ),
                                height: height, scale: actual
                            )
                        }
                        completion(picture)
                        done()
                    }
                }
            }
        }
    }

    /// Where WebKit sets a plain text box (tests).
    public func measurePlain(text: String, width: Double, fontSize: Double, completion: @escaping (WebTextMeasure?) -> Void) {
        enqueue { [self] in
            var fields = jobFields(
                LatexJob(text: text, width: width, fontSize: fontSize, minHeight: 0, color: "#ffffff", scale: 1), plain: true, cssScale: 1
            )
            fields["measure"] = true
            webView.frame.size = CGSize(width: 1024, height: 1024)
            show(fields) { [self] result in
                if let result, let height = result["height"] as? Double, let chars = result["chars"] as? [Any] {
                    completion(WebTextMeasure(height: height, chars: chars.map { ($0 as? [NSNumber])?.map(\.doubleValue) }))
                } else {
                    completion(nil)
                }
                done()
            }
        }
    }
}

/// Serves the page, KaTeX and the font from the app: the only things the
/// web view can load.
final class LatexSchemeHandler: NSObject, WKURLSchemeHandler {
    private let fontURL: URL
    private let katex: URL?

    init(fontURL: URL) {
        self.fontURL = fontURL
        katex = Bundle.module.url(forResource: "katex", withExtension: nil)
    }

    private static let types = ["css": "text/css", "html": "text/html", "js": "text/javascript", "ttf": "font/ttf", "woff2": "font/woff2"]

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let path = url.path
        var data: Data?
        if path == "/index.html" {
            data = Data(LatexPage.html.utf8)
        } else if path == "/font/HankenGrotesk.ttf" {
            data = try? Data(contentsOf: fontURL)
        } else if path.hasPrefix("/katex/"), !path.contains(".."), let katex {
            data = try? Data(contentsOf: katex.appendingPathComponent(String(path.dropFirst("/katex/".count))))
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
