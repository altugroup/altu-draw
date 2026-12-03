// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasRender
import XCTest
@testable import CanvasEngine

/// A calibration aid, not a check: `GOLDEN_PROBE=<board>@<view>` moves every
/// line of every plain text box up and down by fractions of a device pixel
/// and prints the shift under which it matches the golden picture best.
/// It is how the vertical rules of `layoutTextBox` were found.
final class GoldenTextProbe: XCTestCase {
    func testProbe() throws {
        guard let target = ProcessInfo.processInfo.environment["GOLDEN_PROBE"] else { throw XCTSkip("set GOLDEN_PROBE=<board>@<view>") }
        let index = try Fixtures.json("golden", "index.json")
        let shot = try XCTUnwrap(try index.list("shots").first { (try? $0.str("file")) == "\(target).png" })
        let name = try shot.str("board")
        let board = try Board(Fixtures.json("boards", "\(name).json"))
        let camera = try Camera(shot.get("camera"))
        let dpr = 2.0
        BoardFont.register(Fixtures.repoRoot.appendingPathComponent("ios/Canvas/Resources/Fonts/HankenGrotesk.ttf"))
        let golden = try XCTUnwrap(decodeRGBA(Data(contentsOf: Fixtures.url("golden", "\(target).png"))))
        for box in board.texts where !hasLatex(box.text) && !box.text.isEmpty {
            let layout = layoutTextBox(box)
            for (number, line) in layout.lines.enumerated() {
                let top = Int((((box.y + line.baseline - box.fontSize * 1.1) * camera.zoom + camera.y) * dpr).rounded(.down))
                let bottom = Int((((box.y + line.baseline + box.fontSize * 0.4) * camera.zoom + camera.y) * dpr).rounded(.up))
                let left = Int(((box.x * camera.zoom + camera.x) * dpr).rounded(.down))
                let right = Int((((box.x + box.width + 60) * camera.zoom + camera.x) * dpr).rounded(.up))
                guard bottom > 0, top < golden.height, right > 0, left < golden.width else { continue }
                var best = (count: Int.max, dx: 0.0, dy: 0.0)
                var atZero = 0
                for dy in stride(from: -2.0, through: 2.0, by: 0.5) {
                    for dx in [-0.5, 0.0, 0.5] {
                        let surface = try XCTUnwrap(BitmapSurface(width: golden.width, height: golden.height))
                        surface.context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
                        surface.context.fill(CGRect(x: 0, y: 0, width: golden.width, height: golden.height))
                        surface.context.translateBy(x: dx, y: -dy)
                        TextBoxPainter().draw([box], camera: camera, dpr: dpr, in: surface.context, height: surface.height) { _ in
                            TextBoxLayout(lines: [line], height: layout.height, right: layout.right)
                        }
                        let mine = surface.rgba()
                        var count = 0
                        for y in max(0, top)..<min(golden.height, bottom) {
                            for x in max(0, left)..<min(golden.width, right) {
                                let at = (y * golden.width + x) * 4
                                // The grid is under the golden's text: compare where either has ink.
                                let g = max(Int(golden.pixels[at]), Int(golden.pixels[at + 1]), Int(golden.pixels[at + 2]))
                                let m = max(Int(mine[at]), Int(mine[at + 1]), Int(mine[at + 2]))
                                if abs(g - m) > 64 { count += 1 }
                            }
                        }
                        if dx == 0, dy == 0 { atZero = count }
                        if count < best.count { best = (count, dx, dy) }
                    }
                }
                print(String(
                    format: "probe %@ “%@” line %d size %g: best dx %+.1f dy %+.1f device px (%d pixels; unshifted %d)", target,
                    String(box.text.prefix(12)).replacingOccurrences(of: "\n", with: "⏎"), number, box.fontSize, best.dx, best.dy, best.count, atZero
                ))
            }
        }
    }
}
