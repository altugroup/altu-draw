// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasStore
import XCTest

/// "Offline. n changes are kept on this device…": n is the number of
/// uploads waiting, as on the web — not the number of strokes. Strokes drawn
/// within one upload window (1.5 s after the last change) travel as one
/// patch and count once.
///
/// The numbers here were measured on the web with the same steps (a board
/// that is saved, offline, two strokes at once, 2.6 s, one more stroke,
/// 2.6 s): 1, then 2, and the text "Offline. 2 changes are kept on this
/// device and sent when you reconnect."
@MainActor
final class OfflineCountTests: AccountTestCase {
    func test_offline_theCountOfWaitingChangesIsTheWebs() {
        let email = AccountTestCase.address("count")
        guard let session = now(60, { try await AccountTestCase.session(email) }) else { return XCTFail("could not sign in on the local stack") }
        launchApp(session: session, scripts: [
            "two": "down 1 touch 300 360;move 1 touch 340 366;move 1 touch 380 372;move 1 touch 420 380;up 1 touch 420 380;"
                + "down 1 touch 300 420;move 1 touch 340 426;move 1 touch 380 432;move 1 touch 420 440;up 1 touch 420 440",
            "one": "down 1 touch 300 480;move 1 touch 340 486;move 1 touch 380 492;move 1 touch 420 500;up 1 touch 420 500",
        ])
        element("new-board-empty").tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 15))
        waitFor("the first paint") { self.int("paints") >= 1 }
        drag((300, 300), (420, 320))
        waitFor("a stroke") { self.int("strokes") == 1 }
        appSent()

        account("offline on")
        run("two")
        waitFor("two more strokes") { self.int("strokes") == 3 }
        settle(2.6)
        XCTAssertEqual(state["pending"] as? Int, 1, "two strokes in one upload window are one change, as on the web")
        run("one")
        waitFor("one more stroke") { self.int("strokes") == 4 }
        settle(2.6)
        XCTAssertEqual(state["pending"] as? Int, 2, "as on the web")
        element("toolbar-account").tap()
        XCTAssertTrue(element("save-state").waitForExistence(timeout: 5))
        XCTAssertEqual(element("save-state").label, "Offline. 2 changes are kept on this device and sent when you reconnect.")
        element("toolbar-account").tap()
        account("offline off;sync")
        appSent()
    }
}
