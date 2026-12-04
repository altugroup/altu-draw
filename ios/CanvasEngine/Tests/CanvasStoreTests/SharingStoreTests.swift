// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import XCTest
@testable import CanvasStore

/// One account on one device against the fake server's sharing rules, with
/// an open board the store feeds (as StoreTests' Device), and a live channel
/// through the fake Realtime hub.
@MainActor
final class ShareDevice {
    let account: Account
    let user: String
    var board = Board()
    var notices: [ShareNotice] = []
    private var release: (() -> Void)?
    private var detach: (() -> Void)?

    init(_ server: FakeRemote, user: String, hub: FakeRealtimeHub? = nil) async {
        self.user = user
        let queue = DbQueue(MemoryDb())
        let device = await acquireDeviceId(queue)
        account = Account(
            user: SessionUser(email: "\(user)@example.com", id: user), db: queue, remote: server.as(user), device: device, onChange: {},
            realtime: hub?.transport(user: user)
        )
        await account.load()
        account.onNotice = { [weak self] in self?.notices.append($0) }
    }

    func open(_ id: String) async throws {
        let opened = account.boards.open(id)
        release = opened.release
        board = try await opened.board.value
        detach = account.boards.attach(id, ActiveBoardHandlers(
            applyRemote: { [unowned self] apply in self.board = apply(self.board, true) }, getBoard: { [unowned self] in self.board }
        ))
        account.live.open(id)
        await account.boards.idle(id)
    }

    func close() {
        if let id = account.boards.activeId { account.live.close(id) }
        detach?()
        release?()
    }

    func edit(_ id: String, _ change: (inout Board) -> Void) async {
        change(&board)
        account.boards.commitLocal(id, board)
        await account.boards.saveNow().value
        await settle(id)
    }

    func settle(_ id: String? = nil) async {
        await account.library.lastCommit?.value
        await account.outbox.flush()
        for _ in 0..<5 {
            await Task.yield()
            if let id { await account.boards.idle(id) }
        }
    }

    func sync() async {
        await account.sync(.front)
        await settle()
    }
}

@MainActor
final class SharingStoreTests: XCTestCase {
    override func setUp() {
        Outbox.RETRY_MS = [3_600_000]
    }

    /// Anna shares a folder with a board in it with Bo (by email).
    private func sharedFolder(_ role: ShareRole = .editor, hub: FakeRealtimeHub? = nil) async throws
        -> (server: FakeRemote, anna: ShareDevice, bo: ShareDevice, folder: String, board: String)
    {
        let server = FakeRemote()
        server.sharing.emails = ["anna": "anna@example.com", "bo": "bo@example.com"]
        server.sharing.profiles = ["anna": Profile(displayName: "Anna Lind", colour: 2), "bo": Profile(displayName: "Bo", colour: 1)]
        let anna = await ShareDevice(server, user: "anna", hub: hub)
        let bo = await ShareDevice(server, user: "bo", hub: hub)
        let folder = anna.account.library.create(.folder, "Course notes", nil)
        let board = anna.account.library.create(.canvas, "Week 3", folder)
        await anna.settle()
        _ = try await server.as("anna").inviteToNode(folder, "Bo@Example.com ", role)
        await bo.sync()
        return (server, anna, bo, folder, board)
    }

    func testSharedRowsStayOutOfTheMembersLibrary() async throws {
        let (server, anna, bo, folder, board) = try await sharedFolder()
        XCTAssertEqual(server.node(folder)?.owner_id, "anna")
        // Bo's own library has nothing of Anna's; Shared with me has the folder, flat.
        XCTAssertTrue(bo.account.library.getItems().isEmpty)
        XCTAssertEqual(bo.account.shared.entries.map(\.nodeId), [folder])
        XCTAssertEqual(bo.account.shared.entries.first?.ownerName, "Anna Lind")
        XCTAssertEqual(bo.account.shared.unopened, 1)
        XCTAssertEqual(bo.account.shared.children(folder).map(\.id), [board])
        XCTAssertEqual(bo.account.shared.trail(folder).map(\.name), ["Course notes"])
        XCTAssertEqual(bo.account.shared.role(board), .editor)
        // Anna's badge counts the person.
        try await anna.account.shared.refresh()
        XCTAssertEqual(anna.account.shared.ownedCounts[folder], 1)
        XCTAssertTrue(anna.account.boardIsShared(board))

        // A board in Anna's Trash comes back to Bo as a tombstone: not shown.
        anna.account.library.remove(board)
        await anna.settle()
        await bo.sync()
        XCTAssertTrue(bo.account.shared.children(folder).isEmpty)
        XCTAssertTrue(bo.account.library.getItems().isEmpty)
        XCTAssertNil(bo.account.library.get(board))
    }

    func testAnEditorsBoardInASharedFolderIsTheOwners() async throws {
        let (server, anna, bo, folder, _) = try await sharedFolder()
        let made = await bo.account.shared.create(.canvas, "Bo's board", in: folder)
        await bo.settle()
        let id = try XCTUnwrap(made)
        XCTAssertEqual(server.node(id)?.owner_id, "anna")
        // Bo draws on it; the patch is stored on Anna's board.
        try await bo.open(id)
        await bo.edit(id) { $0.strokes.append(stroke(hexId(0x51))) }
        XCTAssertEqual(try server.merged(id).strokes.map(\.id), [hexId(0x51)])
        // It is in Anna's library, and not in Bo's.
        try await anna.account.library.refresh()
        XCTAssertEqual(anna.account.library.get(id)?.parentId, folder)
        XCTAssertNil(bo.account.library.get(id))
        // Renaming the share root is the owner's: the change is taken back.
        await bo.account.shared.rename(id, "Renamed")
        await bo.settle()
        XCTAssertEqual(server.node(id)?.name, "Renamed")
        // Delete goes to Anna's Recently deleted.
        await bo.account.shared.remove(id)
        await bo.settle()
        try await anna.account.library.refresh()
        XCTAssertEqual(anna.account.library.getTrash().map(\.id), [id])
    }

    func testOwnerOnlyChangesAreTakenBack() async throws {
        let (server, _, bo, folder, board) = try await sharedFolder()
        // Moving out of the shared tree is refused (owner_only) and taken back.
        bo.account.outbox.queue([.nodeUpdate(id: board, patch: NodePatch(parent_id: .some(nil)))]).forEach { _ in }
        await bo.account.outbox.flush()
        await bo.settle()
        XCTAssertEqual(server.node(board)?.parent_id, folder)
        XCTAssertEqual(bo.notices, [.ownerOnly])
        XCTAssertEqual(bo.account.outbox.state.failed, 0)
    }

    func testAViewersEditsAreSetAsideAndSentWhenMadeEditor() async throws {
        let (server, anna, bo, _, board) = try await sharedFolder(.viewer)
        XCTAssertTrue(bo.account.shared.isReadOnly(board))
        // An edit that reached the outbox anyway (offline, before the role changed).
        try await bo.open(board)
        await bo.edit(board) { $0.strokes.append(stroke(hexId(0x51))) }
        XCTAssertEqual(bo.account.outbox.state.failed, 1)
        XCTAssertTrue(bo.account.shared.hasSetAside(board))
        XCTAssertEqual(server.patchCount(board), 0)
        XCTAssertEqual(sharedMarks(bo.account.shared.entries[0]), [.new, .notSaved])
        // Anna makes Bo an editor: the next access check sends what waited.
        let folder = bo.account.shared.entries[0].nodeId
        try await server.as("anna").setMemberRole(folder, "bo", .editor)
        _ = anna
        await bo.account.checkAccess(board)
        await bo.settle(board)
        XCTAssertEqual(bo.account.outbox.state.failed, 0)
        XCTAssertEqual(try server.merged(board).strokes.map(\.id), [hexId(0x51)])
        XCTAssertFalse(bo.account.shared.isReadOnly(board))
    }

    func testPausedShareIsReadOnlyAndSaveAsCopyKeepsTheEdits() async throws {
        let (server, _, bo, folder, board) = try await sharedFolder()
        try await bo.open(board)
        server.sharing.lapsed = ["anna"]
        await bo.edit(board) { $0.strokes.append(stroke(hexId(0x51))) }
        XCTAssertTrue(bo.account.shared.hasSetAside(board))
        await bo.account.checkAccess(board)
        XCTAssertTrue(bo.account.shared.paused(board))
        XCTAssertTrue(bo.account.shared.isReadOnly(board))
        bo.close()
        let outcome = await bo.account.saveAsCopy(board) { "\($0) (copy)" }
        await bo.settle()
        guard case .done(let copy) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(bo.account.library.get(copy)?.name, "Week 3 (copy)")
        XCTAssertEqual(server.node(copy)?.owner_id, "bo")
        // The copy has the set-aside stroke as a fresh item.
        let copied = try server.merged(copy)
        XCTAssertEqual(copied.strokes.count, 1)
        XCTAssertNotEqual(copied.strokes.first?.id, hexId(0x51))
        XCTAssertFalse(bo.account.shared.hasSetAside(board))
        _ = folder
    }

    func testDuplicateAFolderAndThePaywall() async throws {
        let (server, anna, bo, folder, board) = try await sharedFolder(.viewer)
        try await anna.open(board)
        await anna.edit(board) { $0.strokes.append(stroke(hexId(0xa1))) }
        let outcome = await bo.account.duplicateToMine(folder) { "\($0) (copy)" }
        await bo.settle()
        guard case .done(let top) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(bo.account.library.get(top)?.name, "Course notes (copy)")
        let inside = bo.account.library.getItems().filter { $0.parentId == top }
        XCTAssertEqual(inside.map(\.name), ["Week 3"])
        XCTAssertEqual(try server.merged(inside[0].id).strokes.count, 1)
        // A free plan full of boards: nothing is copied, the paywall opens.
        server.maxCanvases = 1
        try await bo.account.billing.refresh()
        let refused = await bo.account.duplicateToMine(folder) { "\($0) (copy)" }
        XCTAssertEqual(refused, .paywall)
    }

    func testRemovedMemberLosesTheBoardOnTheDevice() async throws {
        let (server, _, bo, folder, board) = try await sharedFolder()
        try await bo.open(board)
        let held = await bo.account.boards.stored(board)
        XCTAssertNotNil(held)
        try await server.as("anna").removeMember(folder, "bo")
        await bo.account.checkAccess(board)
        XCTAssertEqual(bo.notices, [.accessLost(board)])
        bo.close()
        await bo.sync()
        XCTAssertTrue(bo.account.shared.entries.isEmpty)
        let after = await bo.account.boards.stored(board)
        XCTAssertNil(after)
    }

    func testLinkAndLeave() async throws {
        let server = FakeRemote()
        server.sharing.profiles = ["anna": Profile(displayName: "Anna", colour: 0), "cy": Profile(displayName: "Cy", colour: 3)]
        let anna = await ShareDevice(server, user: "anna")
        let cy = await ShareDevice(server, user: "cy")
        let board = anna.account.library.create(.canvas, "Shared board", nil)
        await anna.settle()
        let link = try await server.as("anna").setLinkAccess(board, "link", .viewer)
        // Without the key: no access, and nothing says whether it exists.
        let without = await cy.account.openLink(SharedLink(kind: .board, id: board))
        XCTAssertEqual(without, .needAccess)
        let with = await cy.account.openLink(SharedLink(kind: .board, id: board, key: link.key))
        XCTAssertEqual(with, .open(.board, board))
        XCTAssertEqual(cy.account.shared.entries.map(\.source), ["link"])
        try await cy.account.shared.leave(board)
        XCTAssertTrue(cy.account.shared.entries.isEmpty)
        XCTAssertTrue(server.sharing.members.isEmpty)
    }

    func testInvitesAreRedeemedAfterSignIn() async throws {
        let server = FakeRemote()
        server.sharing.profiles = ["anna": Profile(displayName: "Anna", colour: 0)]
        let anna = await ShareDevice(server, user: "anna")
        let board = anna.account.library.create(.canvas, "Plan", nil)
        await anna.settle()
        // Dee has no account yet: the invite waits.
        _ = try await server.as("anna").inviteToNode(board, "dee@example.com", .editor)
        XCTAssertTrue(server.sharing.members.isEmpty)
        let people = try await server.as("anna").nodePeople(board)
        XCTAssertEqual(people.map(\.status), ["owner", "invited"])
        server.sharing.emails["dee"] = "dee@example.com"
        let dee = await ShareDevice(server, user: "dee")
        await dee.account.sync(.start)
        XCTAssertEqual(dee.account.shared.entries.map(\.nodeId), [board])
        XCTAssertTrue(server.calls.contains("redeemInvites"))
    }

    func testSharingStaysOffUntilTheServerSaysSo() async throws {
        let server = FakeRemote()
        server.sharing.enabled = false
        let anna = await ShareDevice(server, user: "anna")
        await anna.sync()
        XCTAssertFalse(anna.account.sharingConfig.sharingEnabled)
        server.sharing.enabled = true
        await anna.sync()
        XCTAssertTrue(anna.account.sharingConfig.sharingEnabled)
    }
}
