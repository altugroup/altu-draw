// SPDX-License-Identifier: AGPL-3.0-or-later

import XCTest

/// Pan momentum (spec §2.2.1) through real touches: a finger flick glides on
/// after the lift, a touch stops the glide, a held finger and Reduce Motion
/// do not glide. The maths is pinned by the logic vectors `momentum.*`.
final class MomentumTests: BoardTestCase {
    /// Pencil-only on (armed by a first Pencil stroke), so a finger pans.
    private func launchPencilOnly(arguments: [String] = []) {
        launch(scripts: ["arm": "down 2 pen 200 200;move 2 pen 240 220;up 2 pen 240 220"], arguments: arguments)
        run("arm")
        waitFor("Pencil-only on") { self.int("pencilOnly") == 1 }
    }

    private var x: Double { Double(field("x")) ?? .nan }

    private func flick(hold: TimeInterval = 0, velocity: XCUIGestureVelocity = 1500) {
        at(300, 500).press(forDuration: 0.05, thenDragTo: at(500, 500), withVelocity: velocity, thenHoldForDuration: hold)
    }

    func test_aFingerFlickGlidesOnAndATouchStopsIt() {
        launchPencilOnly()
        flick()
        // The finger moved 200 pt; the board keeps going after the lift.
        waitFor("the board glides past the finger") { self.x > 230 }
        XCTAssertEqual(field("y"), "0.0", "only along the flick")

        key("o")
        waitFor("back to start") { self.field("x") == "0.0" }
        flick()
        tap(900, 700)
        let caught = x
        settle(0.6)
        XCTAssertEqual(x, caught, "a touch stops the glide at once")
    }

    func test_aHeldFingerAndReduceMotionDoNotGlide() {
        launchPencilOnly()
        flick(hold: 0.4, velocity: 400)
        settle(0.8)
        XCTAssertEqual(x, 200, accuracy: 2, "held still before lifting: no glide")

        launchPencilOnly(arguments: ["-uiTestReduceMotion", "YES"])
        flick()
        settle(0.8)
        XCTAssertEqual(x, 200, accuracy: 2, "Reduce Motion: no glide")
    }
}
