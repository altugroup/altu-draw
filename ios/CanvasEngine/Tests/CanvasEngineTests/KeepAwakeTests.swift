// SPDX-License-Identifier: AGPL-3.0-or-later

import XCTest
@testable import CanvasEngine

/// Keeping the screen awake (spec §17.9). Twin of
/// web/src/app/_lib/board/keepAwake.test.ts.
final class KeepAwakeTests: XCTestCase {
    private final class Rig {
        let clock = VirtualClock()
        var calls: [Bool] = []
        lazy var keep = KeepAwake(clock: clock) { [unowned self] in self.calls.append($0) }
    }

    func testIs15Minutes() {
        XCTAssertEqual(KEEP_AWAKE_IDLE_MS, 900_000)
    }

    func testKeepsAwakeWhileShowingAndLetsGoWhenNoLongerShowing() {
        let rig = Rig()
        rig.keep.setShowing(true)
        XCTAssertEqual(rig.calls, [true])
        rig.keep.setShowing(true)
        XCTAssertEqual(rig.calls, [true])
        rig.keep.setShowing(false)
        XCTAssertEqual(rig.calls, [true, false])
        XCTAssertEqual(rig.clock.pending, 0)
    }

    func testLetsGoAfter15MinutesWithoutInputAndTheNextInputTakesItBack() {
        let rig = Rig()
        rig.keep.setShowing(true)
        rig.clock.advance(KEEP_AWAKE_IDLE_MS - 1)
        XCTAssertEqual(rig.calls, [true])
        rig.clock.advance(1)
        XCTAssertEqual(rig.calls, [true, false])
        rig.keep.input()
        XCTAssertEqual(rig.calls, [true, false, true])
    }

    func testEachInputStartsThe15MinutesAgain() {
        let rig = Rig()
        rig.keep.setShowing(true)
        rig.clock.advance(10 * 60_000)
        rig.keep.input()
        rig.clock.advance(10 * 60_000)
        XCTAssertEqual(rig.calls, [true])
        rig.clock.advance(5 * 60_000)
        XCTAssertEqual(rig.calls, [true, false])
    }

    func testInputWhileNotShowingDoesNothingAndComingBackCountsAsInput() {
        let rig = Rig()
        rig.keep.setShowing(true)
        rig.keep.setShowing(false)
        rig.keep.input()
        XCTAssertEqual(rig.calls, [true, false])
        rig.clock.advance(2 * KEEP_AWAKE_IDLE_MS)
        rig.keep.setShowing(true)
        XCTAssertEqual(rig.calls, [true, false, true])
        rig.keep.dispose()
        XCTAssertEqual(rig.calls, [true, false, true, false])
        XCTAssertEqual(rig.clock.pending, 0)
    }
}
