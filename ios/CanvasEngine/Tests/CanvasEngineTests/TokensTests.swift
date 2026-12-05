// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import XCTest
@testable import CanvasEngine

/// The generated Swift tokens must say what spec/tokens.json says. This reads
/// the JSON straight from the repo, so a stale Tokens.generated.swift fails.
final class TokensTests: XCTestCase {
    private func specTokens() throws -> [String: Any] {
        // …/ios/CanvasEngine/Tests/CanvasEngineTests/TokensTests.swift → repo root
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        url.appendPathComponent("spec/tokens.json")
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testVersionMatchesSpec() throws {
        let meta = try XCTUnwrap(specTokens()["meta"] as? [String: Any])
        XCTAssertEqual(meta["version"] as? Int, Tokens.version)
    }

    func testInkPaletteMatchesSpec() throws {
        let ink = try XCTUnwrap(specTokens()["ink"] as? [String: Any])
        XCTAssertEqual(ink["palette"] as? [String], Tokens.Ink.palette)
        XCTAssertEqual(ink["quickColours"] as? [String], Tokens.Ink.quickColours)
        XCTAssertEqual(ink["defaultColour"] as? String, Tokens.Ink.defaultColour)
        XCTAssertEqual(Tokens.Ink.palette.count, 15)
        for colour in Tokens.Ink.palette {
            XCTAssertNotNil(RGBA(hex: colour), "\(colour) is not #rrggbb")
        }
    }

    func testBrushRangesMatchSpec() throws {
        let ink = try XCTUnwrap(specTokens()["ink"] as? [String: Any])
        let size = try XCTUnwrap(ink["size"] as? [String: Double])
        XCTAssertEqual(Tokens.Ink.size.defaultValue, size["default"])
        XCTAssertEqual(Tokens.Ink.size.min, size["min"])
        XCTAssertEqual(Tokens.Ink.size.max, size["max"])
        XCTAssertEqual(Tokens.Ink.size.step, size["step"])
        XCTAssertEqual(Tokens.Ink.size.clamp(10_000), 600)
        XCTAssertEqual(Tokens.Ink.opacity.clamp(0), 0.05)
    }

    func testColoursMatchSpec() throws {
        let color = try XCTUnwrap(specTokens()["color"] as? [String: Any])
        let brand = try XCTUnwrap(color["brand"] as? [String: String])
        let panel = try XCTUnwrap(color["panel"] as? [String: String])
        let accent = try XCTUnwrap(color["accent"] as? [String: Any])
        XCTAssertEqual(Tokens.Color.brandNavy.hexString, brand["navy"])
        XCTAssertEqual(Tokens.Color.brandLime.hexString, brand["lime"])
        XCTAssertEqual(Tokens.Color.brandLavender.hexString, brand["lavender"])
        XCTAssertEqual(Tokens.Color.panelBackground.hexString, panel["background"])
        XCTAssertEqual(Tokens.Color.panelBorder.hexString, panel["border"])
        XCTAssertEqual(Tokens.Color.accentBase.hexString, accent["base"] as? String)

        let ring = try XCTUnwrap(accent["ring"] as? [String: Any])
        XCTAssertEqual(Tokens.Color.accentRing.hexString, ring["hex"] as? String)
        XCTAssertEqual(Tokens.Color.accentRing.alpha, ring["alpha"] as? Double)
    }

    func testShadowRadiusAndDurationMatchSpec() throws {
        let tokens = try specTokens()
        let radius = try XCTUnwrap(tokens["radius"] as? [String: Double])
        XCTAssertEqual(Tokens.Radius.panel, radius["panel"])
        XCTAssertEqual(Tokens.Radius.control, radius["control"])

        let duration = try XCTUnwrap(tokens["duration"] as? [String: Double])
        XCTAssertEqual(Tokens.Duration.base, try XCTUnwrap(duration["base"]) / 1000, accuracy: 1e-9)

        let shadow = try XCTUnwrap((tokens["shadow"] as? [String: Any])?["panel"] as? [String: Any])
        XCTAssertEqual(Tokens.Shadow.panel.y, shadow["y"] as? Double)
        XCTAssertEqual(Tokens.Shadow.panel.blur, shadow["blur"] as? Double)
        XCTAssertEqual(Tokens.Shadow.panel.color.alpha, 0.6)
    }

    func testHexRoundTrip() {
        XCTAssertEqual(RGBA(0x333b61).hexString, "#333b61")
        XCTAssertEqual(RGBA(hex: "#333B61"), RGBA(0x333b61))
        XCTAssertNil(RGBA(hex: "333b61"))
        XCTAssertNil(RGBA(hex: "#33"))
        XCTAssertEqual(RGBA(0x000000, alpha: 0.6).alpha, 0.6)
    }

    func testEngineStub() {
        XCTAssertEqual(CanvasEngine.boardVersion, 1)
    }
}
