// SPDX-License-Identifier: AGPL-3.0-or-later

import XCTest
@testable import CanvasEngine

/// The soft lock in the engine (collaboration §6.2): a box someone else is
/// typing in cannot be entered (the toast, nothing else), and the race when
/// two people type in one box anyway.
final class SoftLockTests: XCTestCase {
    private func box(_ text: String, x: Double = 100) -> TextBox {
        TextBox(color: "#ffffff", fontSize: 20, height: 40, id: "t1", text: text, width: 200, x: x, y: 100)
    }

    private func engine(_ clock: VirtualClock) -> BoardEngine {
        var board = Board()
        board.texts = [box("Hello")]
        let engine = BoardEngine(board, clock: clock, createId: countingIdSource())
        engine.sync.commit = { _ in }
        return engine
    }

    func testALockedBoxIsNotEnteredAndTheToastIsShown() {
        let clock = VirtualClock()
        let engine = engine(clock)
        engine.textLock = { $0 == "t1" ? "Bo is typing in this box." : nil }
        engine.setEditingText("t1")
        XCTAssertNil(engine.ui.get().editingTextId)
        XCTAssertEqual(engine.ui.get().notice, "Bo is typing in this box.")
        engine.textLock = { _ in nil }
        engine.setEditingText("t1")
        XCTAssertEqual(engine.ui.get().editingTextId, "t1")
        engine.dispose()
    }

    func testWhileTypingTheOwnTextWinsAndTheRemoteMoveStays() {
        let clock = VirtualClock()
        let engine = engine(clock)
        engine.setEditingText("t1")
        setText(engine, "t1", "Hello A")
        clock.advance(300)
        engine.applyRemote { board, _ in
            var next = board
            next.texts = [self.box("Hello B", x: 300)]
            return next
        }
        XCTAssertEqual(engine.board.texts.first?.text, "Hello A")
        XCTAssertEqual(engine.board.texts.first?.x, 300)
        engine.dispose()
    }

    func testAfterASecondStillTheRemoteTextWins() {
        let clock = VirtualClock()
        let engine = engine(clock)
        engine.setEditingText("t1")
        setText(engine, "t1", "Hello A")
        clock.advance(1200)
        engine.applyRemote { board, _ in
            var next = board
            next.texts = [self.box("Hello B")]
            return next
        }
        XCTAssertEqual(engine.board.texts.first?.text, "Hello B")
        engine.dispose()
    }
}
