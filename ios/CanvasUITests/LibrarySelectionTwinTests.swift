// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import XCTest

/// Selecting several boards and folders, moving and deleting them together,
/// Undo, and dragging many (rebuild-spec §17.2 "Selecting several"): the
/// twins of web/e2e/library.mjs. Against the local stack, like the account
/// twins; a second device seeds the library and reads the server.
@MainActor
final class LibrarySelectionTwinTests: AccountTestCase {
    private static var session: StoredSession?
    private static var other: Device?

    private func signedIn() -> (session: StoredSession, b: Device) {
        if Self.session == nil || Self.other == nil {
            let email = AccountTestCase.address("sel")
            Self.other = now(60) { try await AccountTestCase.device(email) }
            Self.session = now(60) { try await AccountTestCase.session(email) }
        }
        return (Self.session!, Self.other!)
    }

    /// An empty account with folders Maths, Physics ⊃ Optics and boards B1…B4
    /// at the top level; their ids by name.
    private func seeded(_ b: Device, arguments: [String] = [], physicsInMaths: Bool = false) -> [String: String] {
        let session = signedIn().session
        let ids: [String: String] = now {
            await b.sync()
            for item in b.items { b.account.library.remove(item.id) }
            await b.sent()
            b.account.library.emptyTrash()
            await b.sent()
            let library: LibraryStore = b.account.library
            var ids: [String: String] = [:]
            ids["Maths"] = library.create(.folder, "Maths", nil)
            ids["Physics"] = library.create(.folder, "Physics", nil)
            ids["Optics"] = library.create(.folder, "Optics", ids["Physics"])
            if physicsInMaths { library.update(ids["Physics"]!, parentId: .some(ids["Maths"])) }
            for name in ["B1", "B2", "B3", "B4"] { ids[name] = library.create(.canvas, name, nil) }
            await b.sent()
            return ids
        }
        launchApp(session: session, arguments: arguments)
        XCTAssertTrue(card("B4").waitForExistence(timeout: 15), "the seeded library is shown")
        return ids
    }

    private func card(_ name: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier IN {'folder-card','board-card'} AND label == %@", name)).firstMatch
    }

    private var cards: [XCUIElement] {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier IN {'folder-card','board-card'}")).allElementsBoundByIndex
    }

    private var selectedNames: [String] { cards.filter(\.isSelected).map(\.label) }
    private var count: String { element("selection-count").label }
    private var selecting: Bool { exists("selection-bar") }

    private func parent(_ id: String?) -> String {
        str(appItems.first { self.str($0, "id") == id }, "parent")
    }

    private func parentNamed(_ name: String) -> String {
        str(appItems.first { self.str($0, "name") == name }, "parent")
    }

    private func id(_ name: String) -> String { str(appItems.first { self.str($0, "name") == name }, "id") }

    private func serverRow(_ b: Device, _ id: String?) -> [String: Any] {
        now { await b.rows("/rest/v1/library_nodes?id=eq.\(id ?? "")&select=deleted,parent_id") }!.first ?? [:]
    }

    func test_library_001_library_002_library_003_library_004_library_005_library_006_library_007_library_011_selectingCards() {
        let (_, b) = signedIn()
        _ = seeded(b)
        element("select-button").tap()
        XCTAssertTrue(element("selection-bar").waitForExistence(timeout: 3))
        XCTAssertEqual(count, "0 selected")
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "folder-card").count + app.descendants(matching: .any).matching(identifier: "board-card").count, 6)
        XCTAssertFalse(exists("card-menu"), "no ⋯ menus while selecting")

        card("B1").tap()
        card("B2").tap()
        XCTAssertEqual(count, "2 selected")
        XCTAssertEqual(selectedNames, ["B1", "B2"])
        XCTAssertTrue(exists("library-page"), "tapping a board while selecting opens nothing")
        XCTAssertFalse(canvas.exists)
        card("B1").tap()
        XCTAssertEqual(count, "1 selected")
        XCTAssertEqual(selectedNames, ["B2"])

        element("selection-all").tap()
        XCTAssertEqual(count, "6 selected")
        XCTAssertEqual(element("selection-all").label, "Deselect all")
        element("selection-all").tap()
        XCTAssertEqual(count, "0 selected")
        XCTAssertTrue(selecting, "Deselect all stays in selection mode")
        element("selection-done").tap()
        until("selecting ended") { !self.selecting }
        XCTAssertTrue(exists("select-button"))
        XCTAssertTrue(exists("card-menu"))

        // A hardware keyboard: ⌘A selects everything. (Escape, which ends
        // selecting, cannot be checked here: typed by XCUITest it never
        // reaches the app — BoardTestCase.escape(). The web suite checks it.)
        key("a", .command)
        until("⌘A selects everything") { self.selecting && self.count == "6 selected" }
        element("selection-done").tap()
        until("Done ends selecting") { !self.selecting }
    }

    func test_library_aLongPressStartsSelectingWithThatCard() {
        let (_, b) = signedIn()
        _ = seeded(b)
        card("B3").press(forDuration: 1.2)
        until("a long press starts selecting") { self.selecting }
        XCTAssertEqual(selectedNames, ["B3"])
        XCTAssertEqual(count, "1 selected")
    }

    func test_library_013_library_014_library_015_library_016_library_017_library_018_library_019_moveTo() {
        let (_, b) = signedIn()
        let ids = seeded(b)
        element("select-button").tap()
        card("B1").tap()
        card("B2").tap()
        element("selection-move").tap()
        XCTAssertEqual(element("dialog-title").label, "Move 2 items")
        let targets = app.descendants(matching: .any).matching(identifier: "move-target").allElementsBoundByIndex
        XCTAssertEqual(targets.map(\.label), ["Boards (top level)", "Maths", "Physics", "Physics / Optics"])
        XCTAssertFalse(targets[0].isEnabled, "they are at the top level already")
        XCTAssertTrue(exists("move-new-folder"))
        XCTAssertEqual(element("move-new-folder").label, "New folder…")
        targets[2].tap()
        until("both boards moved") { self.parent(ids["B1"]) == ids["Physics"] && self.parent(ids["B2"]) == ids["Physics"] }
        until("selecting ended") { !self.selecting }
        XCTAssertEqual(element("folder-count").label, "3 items", "the folder's count shows what is in it now")
        appSent()
        XCTAssertEqual(serverRow(b, ids["B1"])["parent_id"] as? String, ids["Physics"])
        XCTAssertEqual(serverRow(b, ids["B2"])["parent_id"] as? String, ids["Physics"])

        // A folder is never offered for itself or a folder inside it.
        element("select-button").tap()
        card("Physics").tap()
        element("selection-move").tap()
        let offered = app.descendants(matching: .any).matching(identifier: "move-target").allElementsBoundByIndex.map(\.label)
        XCTAssertFalse(offered.contains("Physics"))
        XCTAssertFalse(offered.contains("Physics / Optics"))
        XCTAssertTrue(offered.contains("Maths"))
        element("dialog-cancel").tap()

        // New folder… makes a folder here, moves the items in and names it.
        card("B3").tap()
        element("selection-move").tap()
        element("move-new-folder").tap()
        let field = element("rename-field")
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Lab\n")
        XCTAssertTrue(card("Lab").waitForExistence(timeout: 5))
        until("Physics and B3 are in Lab") { self.parentNamed("Physics") == self.id("Lab") && self.parentNamed("B3") == self.id("Lab") }
    }

    func test_library_020_library_021_library_022_library_023_library_024_library_025_deleteAndUndo() {
        let (_, b) = signedIn()
        let ids = seeded(b)
        element("select-button").tap()
        card("Maths").tap()
        card("B4").tap()
        element("selection-delete").tap()
        XCTAssertEqual(element("dialog-title").label, "Move 2 items to Recently deleted?")
        XCTAssertEqual(
            element("delete-text").label,
            "They move to Recently deleted on all your devices, with everything in them, and are deleted for good after 30 days."
        )
        element("delete-many-confirm").tap()
        until("both went to Recently deleted") { !self.card("Maths").exists && !self.card("B4").exists }
        XCTAssertEqual(element("trash-count").label, "2")
        XCTAssertTrue(element("undo-toast").waitForExistence(timeout: 3))
        XCTAssertEqual(element("undo-toast-text").label, "2 items moved to Recently deleted")
        appSent()
        XCTAssertEqual(serverRow(b, ids["Maths"])["deleted"] as? Bool, true)
        XCTAssertEqual(serverRow(b, ids["B4"])["deleted"] as? Bool, true)

        element("undo-button").tap()
        until("Undo brought both back") { self.card("Maths").exists && self.card("B4").exists }
        XCTAssertFalse(exists("trash-count"), "Recently deleted is empty again")
        appSent()
        XCTAssertEqual(serverRow(b, ids["Maths"])["deleted"] as? Bool, false)
        XCTAssertEqual(serverRow(b, ids["B4"])["deleted"] as? Bool, false)
    }

    func test_library_026_library_027_library_028_library_029_library_031_library_032_draggingMany() {
        let (_, b) = signedIn()
        let ids = seeded(b)
        // Select two, pick one up: both come along.
        element("select-button").tap()
        card("B4").tap()
        card("Physics").tap()
        card("B4").press(forDuration: 1.0, thenDragTo: card("Maths"))
        until("both moved into Maths") { self.parent(ids["B4"]) == ids["Maths"] && self.parent(ids["Physics"]) == ids["Maths"] }
        until("selecting ended") { !self.selecting }

        // A folder dropped on itself: refused, nothing moves.
        card("Maths").tap()
        XCTAssertTrue(card("Physics").waitForExistence(timeout: 5))
        let physics = card("Physics")
        physics.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3))
            .press(forDuration: 1.0, thenDragTo: physics.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.7)))
        until("the refusal is said") { self.element("undo-toast-text").exists && self.element("undo-toast-text").label == "A folder can't go into itself." }
        XCTAssertEqual(parent(ids["Physics"]), ids["Maths"])

        // Onto a breadcrumb: to the top level.
        card("B4").press(forDuration: 1.0, thenDragTo: element("crumb-root"))
        until("B4 is at the top level") { self.parent(ids["B4"]).isEmpty }

        // Onto Recently deleted: deleted, with Undo.
        element("crumb-root").tap()
        XCTAssertTrue(card("Maths").waitForExistence(timeout: 5))
        card("Maths").press(forDuration: 1.0, thenDragTo: element("open-trash"))
        until("Maths went to Recently deleted") { !self.card("Maths").exists }
        XCTAssertTrue(element("undo-button").waitForExistence(timeout: 3))
        element("undo-button").tap()
        until("Undo brought Maths back with Physics inside") { self.card("Maths").exists && self.parent(ids["Physics"]) == ids["Maths"] }
    }

    func test_library_030_aPileHeldOverAFolderOpensIt() {
        let (_, b) = signedIn()
        let ids = seeded(b, physicsInMaths: true)
        // Maths is the first card on the top level, Physics the first inside
        // Maths: held over Maths, the folder opens with Physics under the pile,
        // and the pile drops into Physics.
        card("B2").press(forDuration: 1.0, thenDragTo: card("Maths"), withVelocity: .default, thenHoldForDuration: 1.0)
        until("Maths opened") { self.element("crumb").exists && self.element("crumb").label == "Maths" }
        until("B2 went into Physics, inside Maths") { self.parent(ids["B2"]) == ids["Physics"] }
    }

    func test_library_033_inSwedish() {
        let (_, b) = signedIn()
        _ = seeded(b, arguments: ["-altu-draw.lang", "sv"])
        XCTAssertEqual(element("select-button").label, "Välj")
        XCTAssertEqual(element("new-folder").label, "Ny mapp")
        XCTAssertEqual(element("new-board").label, "Ny tavla")
        // The account panel: Sign out… asks first, and Avbryt keeps you signed in.
        element("account-button").tap()
        XCTAssertTrue(element("sign-out").waitForExistence(timeout: 5))
        XCTAssertEqual(element("sign-out").label, "Logga ut…")
        element("sign-out").tap()
        XCTAssertTrue(element("sign-out-confirm").waitForExistence(timeout: 10))
        XCTAssertEqual(element("sign-out-confirm").label, "Logga ut")
        XCTAssertEqual(element("sign-out-cancel").label, "Avbryt")
        element("sign-out-cancel").tap()
        element("account-button").tap()
        until("the account panel closed") { !self.exists("account-panel") }
        element("select-button").tap()
        element("selection-all").tap()
        XCTAssertEqual(count, "6 markerade")
        XCTAssertEqual(element("selection-all").label, "Avmarkera alla")
        XCTAssertEqual(element("selection-move").label, "Flytta till…")
        XCTAssertEqual(element("selection-delete").label, "Radera")
        XCTAssertEqual(element("selection-done").label, "Klar")
    }
}
