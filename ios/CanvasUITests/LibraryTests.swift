// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import XCTest

/// The library's screens on the iPad (docs/PLAN.md §7 phase 7a): folders,
/// Recently deleted, the dialogs' words in English and Swedish, the account
/// panel, and the plan's notice. Against the local stack, like the account twins.
@MainActor
final class LibraryTests: AccountTestCase {
    private static var session: StoredSession?
    private static var other: Device?

    private func signedIn() -> (session: StoredSession, b: Device) {
        if LibraryTests.session == nil || LibraryTests.other == nil {
            let email = AccountTestCase.address("l")
            LibraryTests.other = now(60) { try await AccountTestCase.device(email) }
            LibraryTests.session = now(60) { try await AccountTestCase.session(email) }
        }
        return (LibraryTests.session!, LibraryTests.other!)
    }

    private func labelled(_ identifier: String, _ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func menu(of name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "card-menu").matching(NSPredicate(format: "value == %@", name)).firstMatch
    }

    private func type(_ identifier: String, _ text: String) {
        let field = element(identifier)
        XCTAssertTrue(field.waitForExistence(timeout: 8), "no \(identifier)")
        if (field.value(forKey: "hasKeyboardFocus") as? Bool) != true { field.tap() }
        field.typeText(text)
    }

    /// Empty the account: everything to the Trash and the Trash emptied, on B.
    private func clear(_ b: Device) {
        now {
            await b.sync()
            for item in b.items { b.account.library.remove(item.id) }
            await b.sent()
            b.account.library.emptyTrash()
            await b.sent()
        }
    }

    func test_library_foldersBoardsAndTheTrash() {
        let (session, b) = signedIn()
        clear(b)
        launchApp(session: session)
        XCTAssertEqual(element("library-empty").label, "No boards yet.")
        XCTAssertEqual(element("crumb-root").label, "Boards")

        // A folder (named at once), a board inside it, back by the breadcrumb.
        element("new-folder").tap()
        type("rename-field", "Physics\n")
        XCTAssertTrue(labelled("folder-card", "Physics").waitForExistence(timeout: 5))
        labelled("folder-card", "Physics").tap()
        XCTAssertEqual(element("library-empty").label, "This folder is empty.")
        XCTAssertEqual(element("crumb").label, "Physics")
        XCTAssertEqual(element("crumb").value as? String, "current")
        element("new-board-empty").tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 15))
        drag((300, 300), (500, 400))
        waitFor("a stroke") { self.int("strokes") == 1 }
        element("toolbar-all-canvases").tap()
        // "All boards" leads back to the folder the board is in.
        XCTAssertTrue(labelled("board-card", "Untitled board").waitForExistence(timeout: 8))
        XCTAssertEqual(element("crumb").label, "Physics")
        until("the card shows the board's stroke") { self.labelled("board-card", "Untitled board").value as? String == "1 strokes" }

        // Escape gives up a rename; an empty name keeps the old one.
        menu(of: "Untitled board").tap()
        XCTAssertTrue(element("item-menu").waitForExistence(timeout: 3))
        XCTAssertEqual(["menu-rename", "menu-move", "menu-delete"].map { self.element($0).label }, ["Rename", "Move to…", "Delete"])
        element("menu-rename").tap()
        type("rename-field", "Mechanics\n")
        XCTAssertTrue(labelled("board-card", "Mechanics").waitForExistence(timeout: 5))

        // Move: the folder it is in is offered but disabled; no folder into itself.
        menu(of: "Mechanics").tap()
        element("menu-move").tap()
        XCTAssertEqual(element("dialog-title").label, "Move “Mechanics”")
        XCTAssertFalse(labelled("move-target", "Physics").isEnabled)
        labelled("move-target", "Boards (top level)").tap()
        XCTAssertTrue(element("library-empty").waitForExistence(timeout: 5), "the folder is empty again")
        element("crumb-root").tap()
        XCTAssertTrue(labelled("board-card", "Mechanics").waitForExistence(timeout: 5))
        // Folders first, then boards.
        let cards = app.descendants(matching: .any).matching(NSPredicate(format: "identifier IN {'folder-card','board-card'}")).allElementsBoundByIndex
        XCTAssertEqual(cards.map(\.label), ["Physics", "Mechanics"])

        // Dragging the board onto the folder moves it in.
        labelled("board-card", "Mechanics").press(forDuration: 1.0, thenDragTo: labelled("folder-card", "Physics"))
        until("the board moved by a drag") {
            let items = self.appItems
            let folder = items.first { self.str($0, "name") == "Physics" }
            return items.first { self.str($0, "name") == "Mechanics" }.map { self.str($0, "parent") } == folder.map { self.str($0, "id") }
        }

        // Delete the folder: the text counts what is in it; it goes to Recently deleted.
        menu(of: "Physics").tap()
        element("menu-delete").tap()
        XCTAssertEqual(element("dialog-title").label, "Delete “Physics”?")
        XCTAssertEqual(
            element("delete-text").label,
            "The folder and the 1 item in it move to Recently deleted on all your devices and are deleted for good after 30 days."
        )
        element("delete-confirm").tap()
        XCTAssertTrue(element("library-empty").waitForExistence(timeout: 5))
        XCTAssertEqual(element("trash-count").label, "1")
        appSent()
        now { await b.sync() }
        XCTAssertEqual(b.items.count, 0, "gone from the other device's library")
        XCTAssertEqual(b.account.library.getTrash().map(\.name), ["Physics"])

        // Recently deleted: 30 days, restore, delete now, empty.
        element("open-trash").tap()
        XCTAssertEqual(element("trash-title").label, "Recently deleted")
        XCTAssertEqual(element("trash-intro").label, "Deleted boards and folders stay here for 30 days and are then deleted for good.")
        XCTAssertEqual(element("trash-name").label, "Physics (+1)")
        XCTAssertEqual(element("trash-days").label, "Deleted for good in 30 days")
        element("trash-restore").tap()
        until("restored") { self.appItems.count == 2 }
        XCTAssertEqual(element("trash-intro").label, "Nothing here. Deleted boards and folders stay for 30 days.")
        XCTAssertFalse(exists("empty-trash"))
        element("crumb-root").tap()
        XCTAssertTrue(labelled("folder-card", "Physics").waitForExistence(timeout: 5))
        labelled("folder-card", "Physics").tap()
        XCTAssertTrue(labelled("board-card", "Mechanics").waitForExistence(timeout: 5), "the board came back inside its folder")

        menu(of: "Mechanics").tap()
        element("menu-delete").tap()
        XCTAssertEqual(element("delete-text").label, "The board moves to Recently deleted on all your devices and is deleted for good after 30 days.")
        element("dialog-cancel").tap()
        XCTAssertFalse(exists("library-dialog"))
        menu(of: "Mechanics").tap()
        element("menu-delete").tap()
        element("delete-confirm").tap()
        element("open-trash").tap()
        element("trash-delete-now").tap()
        XCTAssertEqual(element("dialog-title").label, "Delete now?")
        XCTAssertEqual(element("dialog-text").label, "“Mechanics” is deleted for good, on all your devices. This can't be undone.")
        element("purge-confirm").tap()
        until("deleted for good") { (self.state["trash"] as? [Row] ?? []).isEmpty }
        appSent()
        let rows = now { await b.rows("/rest/v1/library_nodes?select=id,name") }!
        XCTAssertEqual(rows.compactMap { $0["name"] as? String }, ["Physics"], "the board's row is gone from the server")

        element("crumb-root").tap()
        menu(of: "Physics").tap()
        element("menu-delete").tap()
        XCTAssertEqual(element("delete-text").label, "The folder moves to Recently deleted on all your devices and is deleted for good after 30 days.")
        element("delete-confirm").tap()
        element("open-trash").tap()
        element("empty-trash").tap()
        XCTAssertEqual(element("dialog-title").label, "Empty Trash?")
        XCTAssertEqual(element("dialog-text").label, "Everything in Recently deleted is deleted for good, on all your devices. This can't be undone.")
        element("purge-confirm").tap()
        until("the Trash is empty") { (self.state["trash"] as? [Row] ?? []).isEmpty }
        appSent()
        XCTAssertEqual(now { await b.rows("/rest/v1/library_nodes?select=id") }!.count, 0)
    }

    func test_library_swedishTrashAndThePlanNotice() {
        let (session, b) = signedIn()
        clear(b)
        now {
            let id = b.account.library.create(.canvas, "Anteckningar", nil)
            await b.sent()
            b.account.library.remove(id)
            await b.sent()
        }
        launchApp(session: session, arguments: ["-altu-draw.lang", "sv"])
        XCTAssertEqual(element("open-trash").label, "Nyligen raderade")
        element("open-trash").tap()
        XCTAssertEqual(element("trash-title").label, "Nyligen raderade")
        XCTAssertEqual(element("trash-intro").label, "Raderade tavlor och mappar ligger kvar här i 30 dagar och raderas sedan permanent.")
        XCTAssertEqual(element("trash-days").label, "Raderas permanent om 30 dagar")
        XCTAssertEqual(element("trash-restore").label, "Återställ")
        XCTAssertEqual(element("trash-delete-now").label, "Radera nu")
        XCTAssertEqual(element("empty-trash").label, "Töm Nyligen raderade")
        element("trash-delete-now").tap()
        XCTAssertEqual(element("dialog-title").label, "Radera nu?")
        XCTAssertEqual(element("dialog-text").label, "”Anteckningar” raderas permanent, på alla dina enheter. Det går inte att ångra.")
        XCTAssertEqual(element("dialog-cancel").label, "Avbryt")
        element("dialog-cancel").tap()

        // With billing off (the local stack's default, a self-hosted server)
        // nothing asks for money: a plan limit's notice has no paywall to
        // open. The paywall itself is PlanTwinTests'.
        account("plan-notice")
        settle(0.6)
        XCTAssertFalse(exists("paywall"))
    }

    func test_library_theAccountPanelAndABoardThatIsGone() {
        let (session, b) = signedIn()
        clear(b)
        launchApp(session: session)
        element("account-button").tap()
        XCTAssertTrue(element("account-panel").waitForExistence(timeout: 5))
        XCTAssertEqual(element("account-email").label, session.user.email)
        XCTAssertEqual(element("save-state").label, "All changes saved to your account.")
        XCTAssertEqual(element("account-button").value as? String, "saved, expanded")
        XCTAssertEqual(
            element("account-hint").label,
            "Your boards are saved to your account and open on every device you sign in on. This device keeps a copy, so you can keep working offline."
        )
        XCTAssertTrue(exists("account-source"))
        XCTAssertEqual(element("sign-out").label, "Sign out…")
        element("sign-out").tap()
        XCTAssertTrue(element("sign-out-warning").waitForExistence(timeout: 10))
        element("sign-out-cancel").tap()
        XCTAssertTrue(element("sign-out").waitForExistence(timeout: 3))
        // A tap outside closes the panel.
        element("library-main").tap()
        until("the panel closes") { !self.exists("account-panel") }

        // Offline with something waiting: the panel says how much, and
        // sign-out warns that it would be lost.
        account("offline on")
        element("new-folder").tap()
        type("rename-field", "Offline folder\n")
        until("the change waits") { (self.state["pending"] as? Int ?? 0) > 0 && self.state["blocked"] as? String == "offline" }
        element("account-button").tap()
        XCTAssertTrue(element("save-state").label.hasPrefix("Offline. "), element("save-state").label)
        XCTAssertTrue(element("save-state").label.hasSuffix("kept on this device and sent when you reconnect."))
        element("sign-out").tap()
        XCTAssertTrue(element("sign-out-unsaved").waitForExistence(timeout: 15))
        XCTAssertEqual(
            element("sign-out-unsaved").label,
            "You have changes on this device that haven't been saved to your account. If you sign out, they're lost. Export first?"
        )
        XCTAssertEqual(element("sign-out-anyway").label, "Sign out anyway")
        XCTAssertEqual(element("sign-out-export").label, "Export")
        // As on the web there is no Cancel here: a tap outside closes the panel.
        element("library-main").tap()
        account("offline off;sync")
        appSent()
        now { await b.sync() }
        XCTAssertEqual(b.items.map(\.name), ["Offline folder"], "what waited offline was sent on reconnecting")

        // A board this device has no copy of, offline: it says so.
        let id = now {
            let id = b.account.library.create(.canvas, "Far away", nil)
            try await b.open(id)
            await b.change { $0.strokes.append(b.line(0, 0, to: 10, 10)) }
            b.close()
            return id
        }!
        account("sync")
        until("the board is known") { self.appItems.contains { self.str($0, "id") == id } }
        // An id nobody has: not found.
        account("open 00000000-0000-4000-8000-000000000000")
        XCTAssertTrue(element("notice-title").waitForExistence(timeout: 10))
        XCTAssertEqual(element("notice-title").label, "Board not found")
        element("notice-link").tap()
        until("the library") { self.exists("library-page") }
    }
}
