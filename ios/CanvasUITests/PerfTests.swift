// SPDX-License-Identifier: AGPL-3.0-or-later

import XCTest

/// The measurements of docs/DEVELOPMENT.md § "iPad performance": a long
/// stroke on the handwriting-page sample (2 000 strokes already on the
/// board), with the simulator's real touches. The numbers are printed, and
/// only the generous limits below can fail the test: a simulator on a busy
/// Mac says little about an iPad, so the real judgement is the checklist's
/// (ios/REAL-DEVICE-CHECKLIST.md).
final class PerfTests: BoardTestCase {
    func test_perf_aLongStrokeOnTheHandwritingPage() {
        measure(board: "handwriting-page")
        XCTAssertGreaterThan(int("strokes"), 100, "the sample has the page of handwriting")
    }

    /// The same over text boxes, formulas and pictures (phase 6): the text
    /// layer and the pictures are cached bitmaps, so a stroke over them
    /// should cost what it costs on an empty board.
    func test_perf_aLongStrokeOverTextAndPictures() {
        measure(board: "mixed-notes")
        XCTAssertGreaterThan(int("texts"), 0, "the sample has text boxes")
        XCTAssertGreaterThan(int("images"), 0, "the sample has pictures")
    }

    private func measure(board: String) {
        launch(board: board, scripts: ["zero": "reset-perf"])
        let before = int("strokes")
        settle(1.5) // formulas and pictures arrive
        run("zero")

        // Three slow strokes, a few seconds of the finger on the glass.
        for row in 0..<3 {
            let y = 300.0 + Double(row) * 120
            at(200, y).press(forDuration: 0.05, thenDragTo: at(1000, y + 60), withVelocity: 260, thenHoldForDuration: 0)
        }
        waitFor("the three strokes") { self.int("strokes") == before + 3 }

        let state = fields
        let line = [
            "strokesOnBoard", "perfBatches", "perfInputAvgUs", "perfInputMaxUs", "perfDraws", "perfDrawAvgUs", "perfDrawMaxUs", "perfFrames",
            "perfSlowFrames", "perfFrameMaxMs",
        ].map { "\($0)=\($0 == "strokesOnBoard" ? "\(before)" : state[$0] ?? "?")" }.joined(separator: " ")
        print("PERF \(board) \(line)")
        let attachment = XCTAttachment(string: line)
        attachment.lifetime = .keepAlways
        add(attachment)

        XCTAssertGreaterThan(int("perfBatches"), 30, "touch batches were measured")
        XCTAssertLessThan(int("perfInputAvgUs"), 4000, "a batch of touch samples takes well under a frame")
        XCTAssertLessThan(int("perfDrawAvgUs"), 8000, "repainting the live stroke takes under a frame")
    }
}
