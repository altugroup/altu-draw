// SPDX-License-Identifier: AGPL-3.0-or-later

/// Whole-content operations shared by stickers, the clipboard and selection:
/// bounds, moving and re-identifying a set of items.
/// Mirrors web/src/app/_lib/board/content.ts.

/// Selection padding for a stroke's box (spec §9.7).
public func strokeSelectionPad(_ stroke: Stroke) -> Double { jsMax(4, 2 * stroke.width) }

/// The combined box of the content, strokes padded as for a selection.
public func contentBounds(_ content: BoardContent) -> Rect? {
    var rect: Rect?
    for stroke in content.strokes {
        rect = unionRect(rect, padRect(geometryBounds(stroke.geometry), strokeSelectionPad(stroke)))
    }
    for box in content.texts {
        rect = unionRect(rect, Rect(minX: box.x, minY: box.y, maxX: box.x + box.width, maxY: box.y + box.height))
    }
    for box in content.images {
        rect = unionRect(rect, Rect(minX: box.x, minY: box.y, maxX: box.x + box.width, maxY: box.y + box.height))
    }
    return rect
}

/// The content moved by (dx, dy); with `freshIds`, every item gets a new id
/// from `createId`, asked for in the order images, strokes, texts.
public func translateContent(
    _ content: BoardContent, _ dx: Double, _ dy: Double, freshIds: Bool = false, createId: IdSource = createItemId
) -> BoardContent {
    func id(_ old: String) -> String { freshIds ? createId() : old }
    let images = content.images.map { image -> BoardImage in
        var next = image
        next.id = id(image.id)
        next.x = image.x + dx
        next.y = image.y + dy
        return next
    }
    let strokes = content.strokes.map { stroke -> Stroke in
        var next = stroke
        next.geometry = translateGeometry(stroke.geometry, dx, dy)
        next.id = id(stroke.id)
        return next
    }
    let texts = content.texts.map { box -> TextBox in
        var next = box
        next.id = id(box.id)
        next.x = box.x + dx
        next.y = box.y + dy
        return next
    }
    return BoardContent(images: images, strokes: strokes, texts: texts)
}
