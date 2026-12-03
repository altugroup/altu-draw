// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import XCTest

/// The phase-7b pictures under design/captures/phase7b: the paywall, Settings,
/// a read-only board with its notice, and the library with read-only boards.
/// Against the local stack with billing on, through the plan runner (it
/// passes the service-role key); skipped unless a folder is named:
///
///     TEST_RUNNER_CAPTURE_DIR=/abs/path node ios/e2e-plan.mjs CanvasUITests/PlanCaptureTests
///
/// Landscape; nothing of the test bridge is in the pictures (`quiet`). With
/// the simulator on Settings → Multitasking & Gestures → Full Screen Apps
/// there is no window-resize handle in the bottom right corner. The
/// account is anna@example.com on the local stack, whose Plus ended with
/// five boards; the prices are those of the StoreKit configuration.
@MainActor
final class PlanCaptureTests: PlanTestCase {
    func test_capture_phase7b_plan() throws {
        guard let folder = ProcessInfo.processInfo.environment["CAPTURE_DIR"], !folder.isEmpty else {
            throw XCTSkip("no CAPTURE_DIR: nothing to capture")
        }
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }

        let email = "anna@example.com"
        let b: Device = now(60) { try await AccountTestCase.device(email) }
        let session: StoredSession = now(60) { try await AccountTestCase.session(email) }
        let user = session.user.id
        addTeardownBlock { Service.removeUser(user) }
        // Whatever an earlier run left.
        Service.call("/rest/v1/library_nodes?owner_id=eq.\(user)", method: "DELETE")
        Service.setBilling(true)
        Service.subscribe(user)
        let boards: [(String, Board)] = [
            ("Entropy", notes("Entropy", colour: "#ff8a4c")), ("Lab 2", notes("Lab 2", colour: "#F7B5A6")),
            ("Pythagoras", geometry()), ("Lecture 4 notes", notes("Lecture 4", colour: "#FFDE59")), ("Waves", waves()),
        ]
        let ids: [String] = now(120) {
            var ids: [String] = []
            for (name, board) in boards { ids.append(try await self.make(b, name, in: nil, board)) }
            await b.sent()
            return ids
        }
        // The two first were edited longest ago: they are the read-only ones.
        for (index, id) in ids.enumerated() { editedAt(id, minutesAgo: Double(50 - index * 10)) }
        Service.lapse(user)

        captureStart(session: session, reset: true)
        XCTAssertTrue(element("library-page").waitForExistence(timeout: 30))
        let cards = app.descendants(matching: .any).matching(identifier: "board-card")
        waitFor("the boards", timeout: 30) { cards.count == 5 }
        waitFor("the read-only boards", timeout: 30) { self.badges == 2 }
        settle(4) // the pictures of the boards
        try capture("04-library-read-only", in: folder)

        // The paywall, from "New board" at the free plan's limit.
        element("new-board").tap()
        paywallOpen()
        pricesShown()
        try capture("01-paywall", in: folder)
        element("paywall-not-now").tap()
        waitFor("the paywall to close") { !self.exists("paywall") }

        // Settings.
        element("account-button").tap()
        XCTAssertTrue(element("open-settings").waitForExistence(timeout: 5))
        element("open-settings").tap()
        XCTAssertTrue(element("settings").waitForExistence(timeout: 8))
        XCTAssertEqual(label("settings-email"), email)
        try capture("02-settings", in: folder)
        element("settings-close").tap()
        waitFor("Settings to close") { !self.exists("settings") }

        // A read-only board with its notice.
        cards.matching(NSPredicate(format: "label == %@", "Entropy")).firstMatch.tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 20), "the board did not open")
        XCTAssertTrue(element("read-only-banner").waitForExistence(timeout: 10), "no read-only notice")
        settle(2)
        try capture("03-read-only-board", in: folder)
        app.terminate()
    }
}
