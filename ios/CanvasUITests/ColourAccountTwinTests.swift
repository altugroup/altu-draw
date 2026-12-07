// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import XCTest

/// Twins of the account parts of the colour checks of web/e2e/stage2.mjs
/// (spec §9.3, §20): the quick colours are kept in the account
/// (`user_preferences`), and Settings resets them. Device B reads the
/// server's row. Needs the local stack (`pnpm db:start`).
@MainActor
final class ColourAccountTwinTests: AccountTestCase {
    private var quick: [String] { field("quick").split(separator: ",").map(String.init) }

    func test_stage2_098_stage2_109_theAccountsColours() {
        let email = AccountTestCase.address("colours")
        guard let b = now(60, { try await AccountTestCase.device(email) }), let session = now(60, { try await AccountTestCase.session(email) }) else {
            XCTFail("could not sign in on the local stack (is `pnpm db:start` running?)")
            return
        }
        let id: String = now {
            let id = b.account.library.create(.canvas, "Colours", nil)
            await b.sent()
            return id
        }
        launchApp(session: session)
        until("the board in the app's library") { self.appItems.contains { self.str($0, "id") == id } }
        openBoard(id)
        XCTAssertEqual(quick, ColourTwinTests.six)

        element("toolbar-palette").tap()
        XCTAssertTrue(element("palette-menu").waitForExistence(timeout: 3))
        let q1 = frame("swatch-#171C38")
        let q2 = frame("swatch-#e4572e")
        let between = CGVector(dx: (q1.maxX + q2.minX) / 2, dy: q1.midY)
        element("palette-#7b2cbf").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.6, thenDragTo: app.coordinate(withNormalizedOffset: .zero).withOffset(between), withVelocity: 300, thenHoldForDuration: 0.3)
        waitFor("dropped") { self.quick.count == 7 }
        appSent()
        let onServer: [String] = now {
            try await b.account.preferences.refresh()
            return b.account.preferences.get().quick
        }
        XCTAssertEqual(onServer, ["#ffffff", "#171C38", "#7b2cbf", "#e4572e", "#2563eb", "#2e7d32", "#f5c542"], "stage2-098")

        // B adds one of My colours; the app catches up; then Settings resets both.
        now {
            b.account.preferences.set(ColourPrefs(custom: ["#12ab9f"], quick: onServer))
            await b.account.preferences.lastCommit?.value
            await b.sent()
        }
        account("sync")
        waitFor("B's colour reached the app") { self.field("custom") == "#12ab9f" }
        account("settings")
        XCTAssertTrue(element("settings-reset-colours").waitForExistence(timeout: 8))
        element("settings-reset-colours").tap()
        XCTAssertTrue(element("settings-reset-colours-done").waitForExistence(timeout: 3))
        account("close")
        appSent()
        XCTAssertEqual(quick, ColourTwinTests.six, "stage2-109")
        XCTAssertEqual(field("custom"), "", "stage2-109")
        let reset: ColourPrefs = now {
            try await b.account.preferences.refresh()
            return b.account.preferences.get()
        }
        XCTAssertEqual(reset.quick, ColourTwinTests.six, "stage2-109: on the account too")
        XCTAssertEqual(reset.custom, [], "stage2-109: on the account too")
        now { b.close() }
    }
}
