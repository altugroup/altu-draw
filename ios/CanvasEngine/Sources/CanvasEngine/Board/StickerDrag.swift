// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Dragging a sticker out of the drawer onto the board (spec §11).
/// Mirrors web/src/app/_lib/board/stickerDrag.ts.
///
/// A press on a tile that moves more than `STICKER_DRAG_THRESHOLD_PX` becomes
/// a drag; one that doesn't is a tap (the tile's own button places the
/// sticker in the middle of the view). With a finger or the Pencil in a
/// drawer whose grid scrolls, a quick swipe scrolls the grid instead: the
/// press has to rest for `STICKER_DRAG_HOLD_MS` first. A mouse always drags.
/// Releasing a drag over the board places the sticker centred on that point;
/// anywhere else cancels.

/// Movement, in screen points, that turns a press into a drag (or a scroll).
public let STICKER_DRAG_THRESHOLD_PX = 6.0
/// How long a finger or the Pencil rests before it can drag out of a scrolling grid.
public let STICKER_DRAG_HOLD_MS = 300.0

public enum StickerDragPhase: String, Equatable, Sendable {
    case pressed, held, dragging, scrolling, ended
}

/// What a release does: the tile's button places it, the drop places it, or nothing.
public enum StickerDragOutcome: String, Equatable, Sendable {
    case tap, place, cancel, none
}

public final class StickerDrag {
    public let kind: PointerKind
    /// Whether the drawer's grid can scroll (it holds more than fits).
    public let scrollable: Bool
    public let start: Point
    public let startedAt: Double
    public private(set) var phase: StickerDragPhase = .pressed

    public init(kind: PointerKind, scrollable: Bool, start: Point, startedAt: Double) {
        self.kind = kind
        self.scrollable = scrollable
        self.start = start
        self.startedAt = startedAt
    }

    /// Whether the press has to rest before it can drag.
    public var waitsForHold: Bool { kind != .mouse && scrollable }

    /// Whether the preview follows the pointer (held or dragging).
    public var showsPreview: Bool { phase == .held || phase == .dragging }

    /// Time passes with the pointer still.
    @discardableResult
    public func wait(_ at: Double) -> StickerDragPhase {
        if phase == .pressed, waitsForHold, at - startedAt >= STICKER_DRAG_HOLD_MS { phase = .held }
        return phase
    }

    /// The pointer moved to `point` (screen points) at `at` (ms).
    @discardableResult
    public func move(_ point: Point, _ at: Double) -> StickerDragPhase {
        wait(at)
        guard phase == .pressed || phase == .held else { return phase }
        let distance = hypot(point.x - start.x, point.y - start.y)
        if distance <= STICKER_DRAG_THRESHOLD_PX { return phase }
        phase = phase == .pressed && waitsForHold ? .scrolling : .dragging
        return phase
    }

    /// The pointer was lifted at `point`. `overBoard`: whether that point is
    /// on the board itself, not on the drawer, the toolbar or outside it.
    public func release(_ point: Point, _ at: Double, overBoard: Bool) -> StickerDragOutcome {
        let last = move(point, at)
        phase = .ended
        switch last {
        case .pressed, .held: return .tap
        case .dragging: return overBoard ? .place : .cancel
        case .scrolling, .ended: return .none
        }
    }

    /// The press was taken away (the system, another gesture).
    @discardableResult
    public func cancel() -> StickerDragOutcome {
        let dragging = phase == .dragging
        phase = .ended
        return dragging ? .cancel : .none
    }
}
