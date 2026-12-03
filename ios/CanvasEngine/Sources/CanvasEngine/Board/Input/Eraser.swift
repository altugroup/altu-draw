// SPDX-License-Identifier: AGPL-3.0-or-later

/// The stroke eraser's reach test (spec §6.7): the ids of every stroke that
/// the segment a–b touches with `radius` reach (board units). A press is the
/// zero-length segment a–a. Text boxes and images are never erased.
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
