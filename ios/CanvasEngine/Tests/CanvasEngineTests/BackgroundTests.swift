// SPDX-License-Identifier: AGPL-3.0-or-later

import XCTest
@testable import CanvasEngine

/// The board's background (spec §13; board-format §6.4).
/// Mirrors web/src/app/_lib/board/background.test.ts.
final class BackgroundTests: XCTestCase {
    private let device = "00000000000000a1"
    private let other = "00000000000000b2"
    private let cream = BoardBackground(color: "#f6f0e1", pattern: .lined)

    private func dot(_ id: String, _ color: String = "#ffffff") -> Stroke {
        Stroke(color: color, geometry: .freehand(points: [Point(x: 1, y: 2)]), id: id, width: 1.5, precision: 3)
    }

    func testLightIsWhereBlackContrastsMoreThanWhite() {
        for light in ["#ffffff", "#f6f0e1", "#FFDE59", "#C8F169", "#b9adff", "#cccccc", "#aaa", "#777777"] { XCTAssertTrue(isLightColor(light), light) }
        for dark in ["#000000", "#333B61", "#333b61", "#171C38", "#2a3160", "#0e1020", "#555555", "#2563eb"] { XCTAssertFalse(isLightColor(dark), dark) }
        XCTAssertFalse(isLightColor("not a colour"))
    }

    func testDefaultWhiteInkShowsNearBlackOnLightPaper() {
        XCTAssertEqual(shownInk("#ffffff", true), LIGHT_BOARD_INK)
        XCTAssertEqual(shownInk("#FFFFFF", true), LIGHT_BOARD_INK)
        XCTAssertEqual(shownInk("#ffffff", false), "#ffffff")
        XCTAssertEqual(shownInk("#fffffe", true), "#fffffe")
        XCTAssertEqual(shownInk("#e4572e", true), "#e4572e")
        var filled = dot("1111111111111111")
        filled.fill = "#ffffff"
        var expected = filled
        expected.color = LIGHT_BOARD_INK
        expected.fill = LIGHT_BOARD_INK
        XCTAssertEqual(shownStroke(filled, true), expected)
        XCTAssertEqual(shownStroke(filled, false), filled)
        let coloured = dot("1111111111111111", "#2563eb")
        XCTAssertEqual(shownStroke(coloured, true), coloured)
    }

    func testTheLastChoiceIsKeptAsJSONInTheWebsShape() throws {
        let data = backgroundJSON(cream)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["color", "grid", "lineOpacity", "major", "margin", "pattern", "spacing"])
        XCTAssertEqual(parseBackground(data), cream)
        XCTAssertNil(parseBackground(Data("{not json".utf8)))
        var bad = object
        bad["color"] = "#ffffff80"
        XCTAssertNil(parseBackground(bad))
        bad = object
        bad["pattern"] = "staff"
        XCTAssertNil(parseBackground(bad))
        bad = object
        bad["lineOpacity"] = 2
        XCTAssertNil(parseBackground(bad))
    }

    // ── The record ─────────────────────────────────────────────────────

    func testABoardWithoutABackgroundWritesNoneAndOneWithItOneRecord() {
        let replica = BoardReplica(device)
        XCTAssertEqual(replica.commit(Board(strokes: [dot("1111111111111111")])).map(\.id), ["1111111111111111"])
        var board = replica.board()
        board.background = cream
        let changed = replica.commit(board)
        XCTAssertEqual(changed, [.live(LiveRecord(.background(cream), c: 2, oc: 2, op: device, p: device))])
        XCTAssertEqual(replica.board().background, cream)
        XCTAssertEqual(replica.commit(replica.board()), [])
    }

    func testItIsNeverDeletedABoardWithoutItWritesTheDefaultBack() {
        let replica = BoardReplica(device)
        _ = replica.commit(Board(background: cream))
        let changed = replica.commit(Board())
        XCTAssertEqual(changed.count, 1)
        guard case .live(let record)? = changed.first, case .background(let d, _) = record.item else { return XCTFail("not a background") }
        XCTAssertEqual(d, DEFAULT_BACKGROUND)
        XCTAssertEqual(record.id, BACKGROUND_ID)
        XCTAssertEqual(record.oc, 1)
    }

    func testAnotherDevicesBackgroundLandsInEveryUndoStep() {
        let replica = BoardReplica(device)
        let won = replica.merge([.live(LiveRecord(.background(cream), c: 5, oc: 5, op: other, p: other))])
        let step = Board(strokes: [dot("1111111111111111")])
        XCTAssertEqual(replica.applyTo(step, won, true).background, cream)
        XCTAssertEqual(replica.applyTo(step, won, false).background, cream)
        XCTAssertEqual(replica.applyTo(step, won, false).strokes, step.strokes)
    }

    // ── BoardEngine.setBackground ──────────────────────────────────────

    func testSetBackgroundIsNotAnUndoStep() {
        let engine = BoardEngine(Board())
        var commits: [Board] = []
        engine.sync.commit = { commits.append($0) }
        engine.commit(Board(strokes: [dot("1111111111111111")]))
        XCTAssertTrue(engine.setBackground(cream))
        XCTAssertEqual(commits.last?.background, cream)
        XCTAssertFalse(engine.state.canRedo)
        engine.undo()
        XCTAssertEqual(engine.board.strokes, [])
        XCTAssertEqual(engine.board.background, cream)
        engine.redo()
        XCTAssertEqual(engine.board.background, cream)
        XCTAssertFalse(engine.setBackground(cream))
    }

    func testTheGridTileSwitchesThePaperOffAndBack() {
        let engine = BoardEngine(Board(background: cream))
        XCTAssertTrue(engine.state.grid)
        engine.toggleGrid()
        var blank = cream
        blank.grid = false
        XCTAssertEqual(engine.background, blank)
        XCTAssertFalse(engine.state.grid)
        engine.toggleGrid()
        XCTAssertEqual(engine.background, cream)
        XCTAssertTrue(engine.state.grid)
    }

    func testItIsRefusedOnAReadOnlyBoard() {
        let engine = BoardEngine(Board())
        engine.setReadOnly(true)
        XCTAssertFalse(engine.setBackground(cream))
        engine.toggleGrid()
        XCTAssertNil(engine.board.background)
    }
}
