// swift-tools-version: 5.9
// SPDX-License-Identifier: AGPL-3.0-or-later

import PackageDescription

// The board engine: a Swift port of the web app's pure TypeScript
// (web/src/app/_lib), with the same file and function names. No UIKit, so
// `swift test` runs on macOS without a simulator.
let package = Package(
    name: "CanvasEngine",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "CanvasEngine", targets: ["CanvasEngine"]),
        .library(name: "CanvasRender", targets: ["CanvasRender"]),
        .library(name: "CanvasLatex", targets: ["CanvasLatex"]),
        .library(name: "CanvasMath", targets: ["CanvasMath"]),
        .library(name: "CanvasCas", targets: ["CanvasCas"]),
        .library(name: "CanvasStore", targets: ["CanvasStore"]),
    ],
    dependencies: [
        // The device's copy of an account is a SQLite database (docs/PLAN.md §3).
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.0.0"),
    ],
    targets: [
        // The engine: model, codec, geometry, camera, rules and the renderer
        // as draw lists. Foundation only; no UIKit, no Core Graphics drawing.
        .target(name: "CanvasEngine"),
        // The Core Graphics backend that executes the engine's draw lists
        // (Core Graphics + ImageIO, so it runs in macOS tests and on iPad).
        .target(name: "CanvasRender", dependencies: ["CanvasEngine"]),
        // LaTeX as the web shows it: KaTeX in an offscreen WKWebView, drawn to
        // a picture (docs/PLAN.md §3). Resources/katex is copied from the web
        // app's package by ios/katex-sync.mjs and is not committed.
        .target(name: "CanvasLatex", dependencies: ["CanvasEngine"], resources: [.copy("Resources/katex")]),
        // "Convert to math" (spec §9.7): the web app's on-device model and
        // runtime (ONNX Runtime Web) in an offscreen WKWebView. Resources/ort
        // is copied from the web app's package by ios/math-sync.mjs and is
        // not committed; the model is downloaded on first use (MathModel.swift).
        .target(name: "CanvasMath", dependencies: ["CanvasEngine"], resources: [.copy("Resources/ort")]),
        // "Autocomplete" (spec §9.7): the web app's computer algebra
        // (cas.ts with the Compute Engine) run in JavaScriptCore. Resources/cas
        // is bundled from the web app's code by ios/cas-sync.mjs and is not committed.
        .target(name: "CanvasCas", dependencies: ["CanvasEngine"], resources: [.copy("Resources/cas")]),
        // Accounts, the library, saving and the offline outbox: a port of the
        // web's store (web/src/app/_lib/store), file for file. Foundation,
        // CryptoKit and GRDB only, so its tests run on macOS against a fake server.
        .target(
            name: "CanvasStore",
            dependencies: ["CanvasEngine", .product(name: "GRDB", package: "GRDB.swift")]
        ),
        .testTarget(name: "CanvasEngineTests", dependencies: ["CanvasEngine", "CanvasRender", "CanvasLatex", "CanvasMath", "CanvasCas", "CanvasStore"]),
        .testTarget(name: "CanvasStoreTests", dependencies: ["CanvasEngine", "CanvasStore"]),
    ]
)
