// SPDX-License-Identifier: AGPL-3.0-or-later

/// The stroke eraser's reach test (spec §6.7): the ids of every stroke that
/// the segment a–b touches with `radius` reach (board units). A press is the
/// zero-length segment a–a. Images are never erased; text boxes are tested
/// separately (`textsTouchedBy`).
/// Mirrors web/src/app/_lib/board/input/eraser.ts.
public func strokesTouchedBy(_ strokes: [Stroke], _ a: Point, _ b: Point, _ radius: Double) -> [String] {
    let sweep = padRect(pointsBounds([a, b]), radius)
    var touched: [String] = []
    for stroke in strokes {
        if !rectsOverlap(strokeInkBounds(stroke), sweep) { continue }
        if sweepTouchesStroke(stroke, a, b, radius) { touched.append(stroke.id) }
    }
    return touched
}

/// The text boxes the eraser removes (spec §6.7): the ids of every text box
/// (LaTeX boxes included) whose rectangle comes within `radius` of the
/// segment a–b. The whole box goes; nothing is split. Ids in board order.
public func textsTouchedBy(_ texts: [TextBox], _ a: Point, _ b: Point, _ radius: Double) -> [String] {
    texts.filter { sweepTouchesTextBox($0, a, b, radius) }.map(\.id)
}
