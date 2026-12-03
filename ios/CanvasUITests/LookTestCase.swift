// SPDX-License-Identifier: AGPL-3.0-or-later

import XCTest

/// What the look twins share. XCUITest reads no CSS, so a look is checked
/// three ways, in this order of preference:
///
/// - **frames** of real elements, for sizes, gaps, paddings and offsets;
/// - **pixels** of a screenshot, for colours of flat areas (converted to
///   sRGB, the space the tokens are written in);
/// - the bridge's **look-dump** (`LookProbe` in the app), for what neither
///   shows: radii, font sizes and weights, shadows, durations and the hints
///   that stand in for the web's tooltips. Each control writes there what
///   its view is drawing with, as it draws.
class LookTestCase: BoardTestCase {
    override func setUp() {
        // The checks of a look are independent: report them all.
        continueAfterFailure = true
    }

    /// The look notes, by accessibility identifier.
    var look: [String: Row] {
        let text = element("look-dump").value as? String ?? "{}"
        return (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Row] ?? [:]
    }

    func note(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) -> Row {
        let row = look[identifier]
        XCTAssertNotNil(row, "no look note for \(identifier)", file: file, line: line)
        return row ?? [:]
    }

    /// A picture of the screen to read colours from.
    func shot() -> Shot {
        guard let shot = Shot(XCUIScreen.main.screenshot().image) else {
            XCTFail("no screenshot")
            return Shot.empty
        }
        return shot
    }

    func assertColour(
        _ actual: [Int], _ expected: [Int], _ what: String, tolerance: Int = 3, file: StaticString = #filePath, line: UInt = #line
    ) {
        let near = actual.count == 3 && zip(actual, expected).allSatisfy { abs($0 - $1) <= tolerance }
        XCTAssertTrue(near, "\(what): \(actual) is not \(expected)", file: file, line: line)
    }

    /// `b` over `a`, as the screen composes them.
    func over(_ top: [Int], _ alpha: Double, _ under: [Int]) -> [Int] {
        zip(top, under).map { Int((Double($0) * alpha + Double($1) * (1 - alpha)).rounded()) }
    }

    func assertNear(_ actual: Any?, _ expected: Double, _ what: String, accuracy: Double = 0.01, file: StaticString = #filePath, line: UInt = #line) {
        let value = (actual as? NSNumber)?.doubleValue ?? .nan
        XCTAssertEqual(value, expected, accuracy: accuracy, what, file: file, line: line)
    }

    // The tokens the checks name (web/e2e/stage3.mjs).
    static let panel = [14, 16, 32] // #0e1020
    static let border = [42, 47, 69] // #2a2f45
    static let accent = [43, 68, 183] // #2b44b7
    static let panelText = [195, 200, 218] // #c3c8da
    static let raised = [26, 31, 58] // #1a1f3a
    static let strong = [236, 238, 247] // #eceef7
    static let inset = [21, 26, 48] // #151a30
    static let white = [255, 255, 255]
    static let black = [0, 0, 0]
}

/// A screenshot as sRGB bytes, addressed in screen points.
struct Shot {
    let width: Int
    let height: Int
    let scale: Double
    private let bytes: [UInt8]

    static let empty = Shot(width: 0, height: 0, scale: 1, bytes: [])

    private init(width: Int, height: Int, scale: Double, bytes: [UInt8]) {
        self.width = width
        self.height = height
        self.scale = scale
        self.bytes = bytes
    }

    init?(_ image: UIImage) {
        guard let picture = image.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var bytes = [UInt8](repeating: 0, count: picture.width * picture.height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: picture.width, height: picture.height, bitsPerComponent: 8, bytesPerRow: picture.width * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(picture, in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
            return true
        }
        guard drawn else { return nil }
        // Device pixels per point: the picture's own scale. (The test
        // runner's `UIScreen` is not the app's: it reports another size.)
        self.init(width: picture.width, height: picture.height, scale: Double(image.scale), bytes: bytes)
    }

    /// Red, green, blue of a device pixel.
    func device(_ px: Int, _ py: Int) -> [Int] {
        guard px >= 0, py >= 0, px < width, py < height else { return [] }
        let at = (py * width + px) * 4
        return [Int(bytes[at]), Int(bytes[at + 1]), Int(bytes[at + 2])]
    }

    /// The colour at a point of the screen.
    func pixel(_ x: Double, _ y: Double) -> [Int] { device(Int((x * scale).rounded(.down)), Int((y * scale).rounded(.down))) }

    /// The lightest colour inside a rectangle: the colour of text or an icon on a darker ground.
    func lightest(in rect: CGRect) -> [Int] {
        var best: [Int] = []
        for py in Int(Double(rect.minY) * scale)..<Int(Double(rect.maxY) * scale) {
            for px in Int(Double(rect.minX) * scale)..<Int(Double(rect.maxX) * scale) {
                let colour = device(px, py)
                if colour.count == 3, colour.reduce(0, +) > best.reduce(0, +) { best = colour }
            }
        }
        return best
    }

    /// How many points of the column at `x`, between two heights, have this colour.
    func run(ofColour colour: [Int], atX x: Double, fromY: Double, toY: Double, tolerance: Int = 3) -> Double {
        var count = 0
        for py in Int(fromY * scale)..<Int(toY * scale) {
            let found = device(Int((x * scale).rounded(.down)), py)
            if found.count == 3, zip(found, colour).allSatisfy({ abs($0 - $1) <= tolerance }) { count += 1 }
        }
        return Double(count) / scale
    }
}
