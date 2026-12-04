// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import XCTest
@testable import CanvasStore

/// The board's background in the store (spec §13, board-format §6.4).
/// Mirrors `describe("boards: background")` in web/src/app/_lib/store/store.test.ts.
@MainActor
final class BackgroundStoreTests: XCTestCase {
    private let paper = BoardBackground(color: "#ffffff", pattern: .dot)

    override func setUp() {
        Outbox.RETRY_MS = [3_600_000]
    }

    private func records(_ remote: FakeRemote, _ id: String) throws -> [LiveRecord] {
        guard let board = remote.serverBoard(id) else { return [] }
        let snapshot = try board.snapshot.map { try unpackSnapshot($0) }
        let patches = try board.patches.map { try unpackPatch($0.body) }
        return (snapshot.map { [$0] } ?? []).flatMap(\.records) + patches.flatMap(\.records)
    }

    func testANewCanvasStartsWithTheDevicesBackgroundSentAsItsFirstPatch() async throws {
        let remote = FakeRemote()
        let a = await Device(remote)
        let id = a.account.library.create(.canvas, "Paper", nil, background: paper)
        await a.settle()
        try await a.open(id)
        XCTAssertEqual(a.board.background, paper)
        a.close()
        await a.settle()
        XCTAssertEqual(try records(remote, id).map { [$0.item.k, $0.id] }, [["background", BACKGROUND_ID]])

        let b = await Device(remote)
        try await b.account.library.refresh()
        try await b.open(id)
        XCTAssertEqual(b.board.background, paper)
    }

    func testACanvasWithoutOneStoresNothingForIt() async throws {
        let remote = FakeRemote()
        let a = await Device(remote)
        let id = await a.newBoard()
        try await a.open(id)
        await a.edit(id) { $0.strokes.append(stroke(hexId(1))) }
        XCTAssertEqual(try records(remote, id).map(\.item.k), ["stroke"])
        XCTAssertNil(a.board.background)
    }

    func testAChangeIsOneRecordReachesTheOtherDeviceAndSurvivesClearing() async throws {
        let remote = FakeRemote()
        let a = await Device(remote)
        let id = await a.newBoard()
        try await a.open(id)
        let b = await Device(remote)
        try await b.account.library.refresh()
        try await b.open(id)

        await a.edit(id) {
            $0.strokes.append(stroke(hexId(1)))
            $0.background = self.paper
        }
        await b.account.boards.checkActive()
        XCTAssertEqual(b.board.background, paper)

        // B clears the board: the strokes go, the background stays.
        await b.edit(id) {
            $0.images = []
            $0.strokes = []
            $0.texts = []
        }
        await a.account.boards.checkActive()
        XCTAssertEqual(a.board.strokes, [])
        XCTAssertEqual(a.board.background, paper)

        // Changing it again rewrites the same record (same id, creation stamp kept).
        var lined = paper
        lined.pattern = .lined
        lined.margin = true
        await b.edit(id) { $0.background = lined }
        await a.account.boards.checkActive()
        XCTAssertEqual(a.board.background, lined)
        let written = try records(remote, id).filter { $0.item.k == "background" }
        XCTAssertEqual(written.map(\.id), [BACKGROUND_ID, BACKGROUND_ID])
        XCTAssertEqual(Set(written.map { "\($0.oc)/\($0.op)" }).count, 1)
    }
}
