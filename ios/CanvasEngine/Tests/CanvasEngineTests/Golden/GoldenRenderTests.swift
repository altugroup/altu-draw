// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasLatex
import CanvasRender
import XCTest
@testable import CanvasEngine

/// Renders every sample board with the Core Graphics backend, with the
/// cameras in fixtures/golden/index.json, and compares the pictures with the
/// web renderer's (fixtures/golden/*.png) under the rule of
/// tools/src/fixtures/golden/diff.ts.
///
/// `GOLDEN_OUT=<dir>` writes every actual picture and difference picture
/// there (otherwise only those of failing views go to a temporary folder).
/// `GOLDEN_ONLY=<board>` runs one board.
final class GoldenRenderTests: XCTestCase {
    struct Diff {
        var pixels = 0
        var over: [Int: Int] = [0: 0, 8: 0, 32: 0, 48: 0]
        var different = 0
        var maxDelta = 0
        var sum = 0
        var masked = 0
        var ratio: Double { pixels == 0 ? 0 : Double(different) / Double(pixels) }
        func share(_ level: Int) -> Double { pixels == 0 ? 0 : Double(over[level] ?? 0) / Double(pixels) }
    }

    /// `diffImages` of tools/src/fixtures/golden/diff.ts, with an optional
    /// mask (true = leave the pixel out). Returns the statistics and the
    /// difference picture (differing pixels red over a dimmed grey copy of `a`).
    static func diff(_ a: [UInt8], _ b: [UInt8], threshold: Int, mask: [Bool]?) -> (Diff, [UInt8]) {
        var result = Diff()
        let count = a.count / 4
        var out = [UInt8](repeating: 255, count: a.count)
        var o0 = 0, o8 = 0, o32 = 0, o48 = 0
        a.withUnsafeBufferPointer { a in
            b.withUnsafeBufferPointer { b in
                for index in 0..<count {
                    let at = index * 4
                    if let mask, mask[index] {
                        result.masked += 1
                        out[at] = 0
                        out[at + 1] = 0
                        out[at + 2] = 96
                        continue
                    }
                    let dr: Int = abs(Int(a[at]) - Int(b[at]))
                    let dg: Int = abs(Int(a[at + 1]) - Int(b[at + 1]))
                    let db: Int = abs(Int(a[at + 2]) - Int(b[at + 2]))
                    let da: Int = abs(Int(a[at + 3]) - Int(b[at + 3]))
                    let delta: Int = max(max(dr, dg), max(db, da))
                    result.pixels += 1
                    result.sum += delta
                    if delta > result.maxDelta { result.maxDelta = delta }
                    if delta > 0 { o0 += 1 }
                    if delta > 8 { o8 += 1 }
                    if delta > 32 { o32 += 1 }
                    if delta > 48 { o48 += 1 }
                    if delta > threshold {
                        result.different += 1
                        out[at] = 255
                        out[at + 1] = 0
                        out[at + 2] = 0
                    } else {
                        let luma: Int = Int(a[at]) * 299 + Int(a[at + 1]) * 587 + Int(a[at + 2]) * 114
                        let grey = UInt8(luma / 3000)
                        out[at] = grey
                        out[at + 1] = grey
                        out[at + 2] = grey
                    }
                }
            }
        }
        result.over = [0: o0, 8: o8, 32: o32, 48: o48]
        return (result, out)
    }

    /// A comparison that forgives a displacement of up to `radius` pixels:
    /// a pixel counts as different only when no pixel of the other picture
    /// within `radius` of it is within `threshold` of its colour (looked at
    /// from both pictures). For the text boxes the platform draws (see
    /// `GOLDEN_PLATFORM_TEXT`). Returns the differing pixels and the area.
    static func looseDiff(_ a: [UInt8], _ b: [UInt8], width: Int, height: Int, rects: [(x0: Int, y0: Int, x1: Int, y1: Int)], threshold: Int, radius: Int) -> (different: Int, area: Int) {
        var different = 0
        var area = 0
        func near(_ p: UnsafeBufferPointer<UInt8>, _ at: Int, _ q: UnsafeBufferPointer<UInt8>, _ x: Int, _ y: Int) -> Bool {
            for dy in -radius...radius {
                let yy = y + dy
                if yy < 0 || yy >= height { continue }
                for dx in -radius...radius {
                    let xx = x + dx
                    if xx < 0 || xx >= width { continue }
                    let o = (yy * width + xx) * 4
                    if abs(Int(p[at]) - Int(q[o])) <= threshold, abs(Int(p[at + 1]) - Int(q[o + 1])) <= threshold,
                       abs(Int(p[at + 2]) - Int(q[o + 2])) <= threshold { return true }
                }
            }
            return false
        }
        a.withUnsafeBufferPointer { a in
            b.withUnsafeBufferPointer { b in
                for rect in rects {
                    for y in max(0, rect.y0)..<max(0, min(height, rect.y1)) {
                        for x in max(0, rect.x0)..<max(0, min(width, rect.x1)) {
                            area += 1
                            let at = (y * width + x) * 4
                            if !near(a, at, b, x, y) || !near(b, at, a, x, y) { different += 1 }
                        }
                    }
                }
            }
        }
        return (different, area)
    }

    private func percent(_ value: Double) -> String { String(format: "%.3f%%", value * 100) }

    @MainActor
    func testGoldenRenders() throws {
        let fontURL = Fixtures.repoRoot.appendingPathComponent("ios/Canvas/Resources/Fonts/HankenGrotesk.ttf")
        let latex = LatexRenderer(fontURL: fontURL)
        let index = try Fixtures.json("golden", "index.json")
        let viewportJson = try index.get("viewport")
        let viewport = Viewport(dpr: try viewportJson.num("dpr"), height: try viewportJson.num("height"), width: try viewportJson.num("width"))
        let pixels = try index.get("pixels")
        let only = ProcessInfo.processInfo.environment["GOLDEN_ONLY"]
        let outDir = ProcessInfo.processInfo.environment["GOLDEN_OUT"].map { URL(fileURLWithPath: $0) }
        let failDir = outDir ?? FileManager.default.temporaryDirectory.appendingPathComponent("altu-golden-\(ProcessInfo.processInfo.processIdentifier)")

        var rows: [String] = []
        var failures: [String] = []
        var boardsWithPlatformText = Set<String>()
        var compared = 0
        let shots = try index.list("shots")
        XCTAssertFalse(shots.isEmpty)

        for shot in shots {
            let name = try shot.str("board")
            if let only, only != name { continue }
            let file = try shot.str("file")
            var board = try Board(Fixtures.json("boards", "\(name).json"))
            // On light paper, default white text is shown near-black (spec §13).
            let light = isLightColor(backgroundOf(board).color)
            board.texts = board.texts.map { box in
                var shown = box
                shown.color = shownInk(box.color, light)
                return shown
            }
            // Pictures come from fixtures/files by content hash, as the app
            // will get them from its file cache.
            let images = ImageStore()
            let missing = images.load(board.images, from: Fixtures.url("files"))
            XCTAssertTrue(missing.isEmpty, "\(name): pictures not found: \(missing)")

            let camera = try Camera(shot.get("camera"))
            let scene = BoardScene(board: board, camera: camera, grid: try shot.flag("grid"), viewport: viewport)
            let renderer = BoardRenderer(images: images)
            let surface = try XCTUnwrap(BitmapSurface(width: try pixels.get("width").int(), height: try pixels.get("height").int()))
            var executor = DrawListRenderer(image: images.image)
            if let q = ProcessInfo.processInfo.environment["GOLDEN_INTERP"] {
                executor.imageInterpolation = ["none": .none, "low": .low, "medium": .medium, "high": .high, "default": .default][q] ?? .low
            }
            let boardOps = renderer.drawList(.board, scene)
            executor.draw(boardOps, on: surface)
            if board.images.contains(where: { $0.layer == .front }) {
                // The front-images canvas sits over the board canvas.
                let front = try XCTUnwrap(renderer.render(.frontImages, scene)?.makeImage())
                surface.context.draw(front, in: CGRect(x: 0, y: 0, width: surface.width, height: surface.height))
            }
            // The text layer sits above every canvas: plain text boxes are
            // set with Core Text (boxes with LaTeX: see below).
            BoardFont.register(fontURL)
            let painter = TextBoxPainter()
            let plain = board.texts.filter { !hasLatex($0.text) }
            painter.draw(plain, camera: camera, dpr: viewport.dpr, in: surface.context, height: surface.height) { layoutTextBox($0) }
            // Boxes with LaTeX: KaTeX in a web view, as the app draws them.
            for box in board.texts where hasLatex(box.text) {
                let job = LatexJob(box, scale: camera.zoom * viewport.dpr)
                let done = expectation(description: "latex")
                var picture: LatexPicture?
                latex.render(job) {
                    picture = $0
                    done.fulfill()
                }
                wait(for: [done], timeout: 60)
                let rendered = try XCTUnwrap(picture, "\(name): LaTeX box \(box.id) was not rendered")
                let place = latexPlacement(rendered, box: box, camera: camera, dpr: viewport.dpr)
                // The bitmap context's origin is at the bottom left.
                surface.context.draw(
                    rendered.image,
                    in: CGRect(x: place.minX, y: CGFloat(surface.height) - place.maxY, width: place.width, height: place.height)
                )
            }
            XCTAssertEqual(sizeCanvas(viewport).width, surface.width)
            XCTAssertEqual(sizeCanvas(viewport).height, surface.height)
            let actual = surface.rgba()

            let golden = try XCTUnwrap(decodeRGBA(Data(contentsOf: Fixtures.url("golden", file))), file)
            XCTAssertEqual(golden.width, surface.width, file)
            XCTAssertEqual(golden.height, surface.height, file)
            if golden.width != surface.width || golden.height != surface.height { continue }

            // Text the platform draws (`GOLDEN_PLATFORM_TEXT`) is left out
            // of the strict comparison and compared forgivingly instead.
            var mask: [Bool]?
            var loose: (different: Int, area: Int)?
            let platform = board.texts.filter { goldenPlatformText($0) }
            if !platform.isEmpty {
                boardsWithPlatformText.insert(name)
                var bits = [Bool](repeating: false, count: surface.width * surface.height)
                var rects: [(x0: Int, y0: Int, x1: Int, y1: Int)] = []
                let pad = 2.0
                // A formula can be wider than its box; the mask follows it.
                let overflow = (GOLDEN_TEXT_OVERFLOW_RIGHT[name] ?? 0) * camera.zoom
                for box in platform {
                    let x0 = Int((((box.x * camera.zoom + camera.x) - pad) * viewport.dpr).rounded(.down))
                    let y0 = Int((((box.y * camera.zoom + camera.y) - pad) * viewport.dpr).rounded(.down))
                    let x1 = Int(((((box.x + box.width) * camera.zoom + camera.x) + pad + overflow) * viewport.dpr).rounded(.up))
                    let y1 = Int(((((box.y + box.height) * camera.zoom + camera.y) + pad) * viewport.dpr).rounded(.up))
                    guard x1 > 0, y1 > 0, x0 < surface.width, y0 < surface.height else { continue }
                    rects.append((x0, y0, x1, y1))
                    for y in max(0, y0)..<min(surface.height, y1) {
                        for x in max(0, x0)..<min(surface.width, x1) { bits[y * surface.width + x] = true }
                    }
                }
                mask = bits
                loose = Self.looseDiff(
                    golden.pixels, actual, width: surface.width, height: surface.height, rects: rects,
                    threshold: GOLDEN_PLATFORM_TEXT.threshold, radius: GOLDEN_PLATFORM_TEXT.radius
                )
            }

            let tolerance = GOLDEN_TOLERANCE[file] ?? GOLDEN_DEFAULT
            let (result, picture) = Self.diff(golden.pixels, actual, threshold: tolerance.threshold, mask: mask)
            compared += 1
            let looseRatio = loose.map { Double($0.different) / Double(max(1, $0.area)) } ?? 0
            let ok = result.ratio <= tolerance.maxRatio && looseRatio <= GOLDEN_PLATFORM_TEXT.maxRatio
            let total = surface.width * surface.height
            let looseText: String = loose == nil ? "–" : percent(looseRatio)
            rows.append(
                "| `\(file.replacingOccurrences(of: ".png", with: ""))` | \(percent(result.share(0))) | \(percent(result.share(8))) | "
                    + "\(percent(result.share(32))) | \(percent(result.share(48))) | \(result.maxDelta) | "
                    + String(format: "%.2f", Double(result.sum) / Double(max(1, result.pixels)))
                    + " | \(mask == nil ? "–" : percent(Double(result.masked) / Double(total))) | "
                    + looseText + " | "
                    + "\(tolerance.threshold) / \(percent(tolerance.maxRatio)) | \(ok ? "ok" : "FAIL") |"
            )
            if !ok || outDir != nil {
                try FileManager.default.createDirectory(at: failDir, withIntermediateDirectories: true)
                let base = file.replacingOccurrences(of: ".png", with: "")
                try pngData(rgba: actual, width: surface.width, height: surface.height)?
                    .write(to: failDir.appendingPathComponent("\(base).actual.png"))
                try pngData(rgba: picture, width: surface.width, height: surface.height)?
                    .write(to: failDir.appendingPathComponent("\(base).diff.png"))
            }
            if !ok {
                failures.append(
                    "\(file): \(result.different) pixels (\(percent(result.ratio))) differ by more than \(tolerance.threshold), platform text \(percent(looseRatio)); "
                        + "allowed \(percent(tolerance.maxRatio)). Pictures: \(failDir.path)"
                )
            }
        }

        print("golden renders: \(compared) pictures compared")
        print("| Picture | > 0 | > 8 | > 32 | > 48 | Largest | Mean | Platform text (share of picture) | Platform text, differing | Tolerance | |")
        print("|---|---:|---:|---:|---:|---:|---:|---:|---:|---|---|")
        rows.forEach { print($0) }
        if only == nil {
            XCTAssertEqual(compared, shots.count)
            XCTAssertEqual(boardsWithPlatformText, GOLDEN_TEXT_MASKED_BOARDS, "the list must name exactly the boards that hold text the platform draws")
        }
        XCTAssertTrue(failures.isEmpty, "\n" + failures.joined(separator: "\n"))
    }
}
