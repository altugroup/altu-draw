// SPDX-License-Identifier: AGPL-3.0-or-later

import XCTest
@testable import CanvasEngine

/// Where the move grips go (spec §9.6, §10.5; issue #9). Twin of
/// web/src/app/_lib/board/grip.test.ts.
final class GripTests: XCTestCase {
    func testSits28PxAboveTheBox() {
        XCTAssertEqual(gripTop(300), 272)
        XCTAssertEqual(gripTop(26), -2)
    }

    func testMovesInsideTheBoxNearTheTopOfTheView() {
        XCTAssertEqual(gripTop(25), 29)
        XCTAssertEqual(gripTop(0), 4)
        XCTAssertEqual(gripTop(-500), 4, "a box reaching above the view: 4 px below the top")
    }

    func testStaysBelowTheClearLine() {
        // A tall page centred in a landscape view (top 232 px above it),
        // with the status bar 24 px tall: the grip stays where it can be pressed.
        XCTAssertEqual(gripTop(-232, clear: 24), 28)
        XCTAssertEqual(gripTop(40, clear: 24), 44, "inside the box when 28 px above it would be under the line")
        XCTAssertEqual(gripTop(50, clear: 24), 22, "28 px above when that clears the line")
        XCTAssertEqual(gripTop(-232, clear: 70), 74)
    }

    func testTheClearLineIsTheToolbarsBottomOnlyUnderTheToolbar() {
        let toolbar = Rect(minX: 142, minY: 24, maxX: 1068, maxY: 68)
        XCTAssertEqual(gripClearLine(left: 121, safeTop: 24, toolbar: toolbar), 68, "overlaps its left end")
        XCTAssertEqual(gripClearLine(left: 600, safeTop: 24, toolbar: toolbar), 68)
        XCTAssertEqual(gripClearLine(left: 106, safeTop: 24, toolbar: toolbar), 24, "36 px wide: ends at the toolbar's left edge")
        XCTAssertEqual(gripClearLine(left: 1068, safeTop: 24, toolbar: toolbar), 24)
        XCTAssertEqual(gripClearLine(left: 600, safeTop: 0, toolbar: nil), 0)
        XCTAssertEqual(gripClearLine(left: 600, safeTop: 24, toolbar: Rect(minX: 0, minY: 0, maxX: 0, maxY: 0)), 24, "not measured yet")
    }
}
