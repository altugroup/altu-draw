// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// "Convert to math" (spec §9.7): which selections can be converted, the
/// board after a conversion, and the conversion itself on the engine.
/// Mirrors web/src/app/_lib/board/math/convert.ts and
/// web/src/app/_lib/board/engine/mathConvert.ts.

/// The selected strokes when the selection is only strokes (and not empty); else nil.
public func convertibleStrokes(_ board: Board, _ ids: [String]) -> [Stroke]? {
    if ids.isEmpty { return nil }
    let set = Set(ids)
    if board.texts.contains(where: { set.contains($0.id) }) || board.images.contains(where: { set.contains($0.id) }) { return nil }
    let strokes = board.strokes.filter { set.contains($0.id) }
    return strokes.count == ids.count ? strokes : nil
}

/// The colour most of the ink is drawn in (ties: the first stroke's).
private func mainColour(_ strokes: [Stroke]) -> String {
    var counts: [String: Int] = [:]
    var order: [String] = []
    for stroke in strokes {
        if counts[stroke.color] == nil { order.append(stroke.color) }
        counts[stroke.color, default: 0] += 1
    }
    var best = strokes[0].color
    for color in order where counts[color]! > counts[best]! { best = color }
    return best
}

/// Font size from the handwriting's height.
public let MATH_FONT_RATIO = 0.6
private let MATH_FONT_PX = (max: 160.0, min: 14.0)

/// The text box that replaces the handwriting: display math (`$$…$$`) in
/// the ink's main colour, over the ink's box, at least the minimum box size.
public func mathTextBox(_ strokes: [Stroke], _ latex: String, zoom: Double, id: String = createItemId()) -> TextBox? {
    guard !strokes.isEmpty, let bounds = inkBounds(strokes) else { return nil }
    let inkW = bounds.maxX - bounds.minX
    let inkH = bounds.maxY - bounds.minY
    let fontSize = min(MATH_FONT_PX.max / zoom, max(MATH_FONT_PX.min / zoom, inkH * MATH_FONT_RATIO))
    let width = max(MIN_BOX_PX.width / zoom, inkW + 2 * TEXT_PADDING.x)
    let height = max(MIN_BOX_PX.height / zoom, inkH + 2 * TEXT_PADDING.y)
    return TextBox(
        color: mainColour(strokes), fontSize: fontSize, height: height, id: id, text: "$$\(latex)$$",
        width: width, x: bounds.minX + inkW / 2 - width / 2, y: bounds.minY + inkH / 2 - height / 2
    )
}

/// The board with the strokes replaced by the box.
public func replaceWithMath(_ board: Board, _ strokes: [Stroke], _ box: TextBox) -> Board {
    var next = deleteItems(board, strokes.map(\.id))
    next.texts.append(box)
    return next
}

/// Reads handwriting: a model input (`mathModelInput`) in, LaTeX out ("" = nothing read).
public protocol MathRecognizer: AnyObject {
    /// `progress` reports the first download, 0…1.
    @MainActor func recognize(_ pixels: [Float], progress: @escaping (Double) -> Void) async throws -> String
}

public let MATH_NOTICE_FAILED = "Couldn't load math recognition. Check your connection and try again."
public let MATH_NOTICE_EMPTY = "No math found in the selection."
public let MATH_NOTICE_CHANGED = "The handwriting changed while it was being read, so it was not converted."

/// Read the selected handwriting and replace it with a LaTeX text box, as
/// one undo step. The result is applied only if every selected stroke is
/// still on the board unchanged.
@MainActor
@discardableResult
public func convertSelectionToMath(_ engine: BoardEngine, _ recognizer: MathRecognizer) async -> Bool {
    if engine.readOnly || engine.state.mathConvert != nil { return false }
    let ids = engine.state.selection
    guard let strokes = convertibleStrokes(engine.board, ids), let pixels = mathModelInput(strokes) else { return false }
    let key = selectionKey(ids)
    let zoom = engine.camera.zoom

    engine.ui.set { $0.mathConvert = MathConvertState(key: key, phase: .reading, progress: 0) }
    let latex: String
    do {
        latex = try await recognizer.recognize(pixels) { progress in
            engine.ui.set { $0.mathConvert = MathConvertState(key: key, phase: progress < 1 ? .loading : .reading, progress: progress) }
        }
        engine.ui.set { $0.mathConvert = nil }
    } catch {
        engine.ui.set { $0.mathConvert = nil }
        engine.showNotice(MATH_NOTICE_FAILED)
        return false
    }

    if latex.isEmpty {
        engine.showNotice(MATH_NOTICE_EMPTY)
        return false
    }
    let board = engine.board
    let unchanged = strokes.allSatisfy { stroke in board.strokes.contains(stroke) }
    if !unchanged || engine.readOnly {
        engine.showNotice(MATH_NOTICE_CHANGED)
        return false
    }
    guard let box = mathTextBox(strokes, latex, zoom: zoom) else { return false }
    engine.commit(replaceWithMath(board, strokes, box))
    engine.select([box.id])
    return true
}
