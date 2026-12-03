// SPDX-License-Identifier: AGPL-3.0-or-later

/// Stickers and the board clipboard (spec §9.8, §11).
/// Mirrors the pure part of web/src/app/_lib/stickers.ts. Where stickers are
/// kept (per account, PLAN §5) is the store's business in phase 6–7.

public struct Sticker: Equatable, Sendable {
    public var createdAt: Double
    public var height: Double
    public var id: String
    public var images: [BoardImage]
    public var number: Int
    public var strokes: [Stroke]
    public var texts: [TextBox]
    public var width: Double

    public init(
        createdAt: Double, height: Double, id: String, images: [BoardImage], number: Int, strokes: [Stroke], texts: [TextBox],
        width: Double
    ) {
        self.createdAt = createdAt
        self.height = height
        self.id = id
        self.images = images
        self.number = number
        self.strokes = strokes
        self.texts = texts
        self.width = width
    }

    public var content: BoardContent { BoardContent(images: images, strokes: strokes, texts: texts) }
}

/// A box in board units: top-left and size.
public struct Bounds: Equatable, Sendable {
    public var height: Double
    public var width: Double
    public var x: Double
    public var y: Double

    public init(height: Double, width: Double, x: Double, y: Double) {
        self.height = height
        self.width = width
        self.x = x
        self.y = y
    }
}

/// Content as a sticker: moved so its bounds start at (0, 0).
public func createSticker(_ content: BoardContent, _ bounds: Bounds, _ number: Int = 0, now: Double, createId: IdSource) -> Sticker {
    let moved = translateContent(content, -bounds.x, -bounds.y)
    return Sticker(
        createdAt: now, height: bounds.height, id: createId(), images: moved.images, number: number, strokes: moved.strokes,
        texts: moved.texts, width: bounds.width
    )
}

/// The sticker's content centred on `center`, with fresh ids.
public func instantiateSticker(_ sticker: Sticker, _ center: Point, createId: IdSource = createItemId) -> BoardContent {
    translateContent(sticker.content, center.x - sticker.width / 2, center.y - sticker.height / 2, freshIds: true, createId: createId)
}

/// The lowest sticker number not in use, from 1.
public func lowestFreeNumber(_ numbers: [Int]) -> Int {
    let taken = Set(numbers)
    var number = 1
    while taken.contains(number) { number += 1 }
    return number
}

// ── Board clipboard ────────────────────────────────────────────────────

public let CLIPBOARD_MARKER = "altu-canvas-selection:"

/// What was last copied on this device. The system clipboard only carries a
/// marker naming it (`altu-canvas-selection:<id>`), so pasting foreign text
/// never places board content.
public final class BoardClipboard {
    public private(set) var copied: Sticker?

    public init() {}

    /// Keep `content` as the copy; returns the marker for the system clipboard.
    public func copy(_ content: BoardContent, _ bounds: Bounds, now: Double, createId: IdSource) -> String {
        let sticker = createSticker(content, bounds, now: now, createId: createId)
        copied = sticker
        return "\(CLIPBOARD_MARKER)\(sticker.id)"
    }

    /// The copy `text` names, if it is the one held here.
    public func read(_ text: String) -> Sticker? {
        guard text.hasPrefix(CLIPBOARD_MARKER) else { return nil }
        let id = isJsTrimmed(String(text.dropFirst(CLIPBOARD_MARKER.count)))
        return copied?.id == id ? copied : nil
    }
}

/// `String.prototype.trim` for the marker's id (ASCII whitespace suffices:
/// ids are hex or `new-N`).
private func isJsTrimmed(_ text: String) -> String {
    var scalars = Substring(text).unicodeScalars
    func white(_ s: Unicode.Scalar) -> Bool { s == " " || s == "\n" || s == "\r" || s == "\t" }
    while let first = scalars.first, white(first) { scalars.removeFirst() }
    while let last = scalars.last, white(last) { scalars.removeLast() }
    return String(String.UnicodeScalarView(scalars))
}
