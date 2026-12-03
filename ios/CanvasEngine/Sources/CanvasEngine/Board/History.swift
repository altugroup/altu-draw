// SPDX-License-Identifier: AGPL-3.0-or-later

/// Linear undo history of board states (spec §12).
/// Mirrors web/src/app/_lib/board/history.ts.
///
/// Step 0 is the board as it was opened, so the first change can be undone.
/// Boards are values whose arrays share storage between steps until one is
/// changed, so keeping 200 of them is cheap.

public let MAX_UNDO_STEPS = 200

/// Same items in the same order: nothing changed. (TypeScript compares the
/// items by identity; values compare by value here, which gives the same
/// answer because an edit always produces a different value.)
public func sameBoard(_ a: Board, _ b: Board) -> Bool {
    a.strokes == b.strokes && a.texts == b.texts && a.images == b.images
}

public enum AmendResult: String, Equatable, Sendable {
    case amended, removed, unchanged
}

public struct History: Sendable {
    public private(set) var steps: [Board]
    public private(set) var index = 0
    /// Bumped by every push, amend, undo, redo and rewriteAll (not by a
    /// rebase), so a caller can tell whether the current step is still the
    /// one it recorded.
    public private(set) var version = 0

    public init(_ initial: Board) {
        steps = [initial]
    }

    public var current: Board { steps[index] }
    public var canUndo: Bool { index > 0 }
    public var canRedo: Bool { index < steps.count - 1 }

    /// Record a new state. Drops redo steps. Returns false for no change.
    @discardableResult
    public mutating func push(_ board: Board) -> Bool {
        if sameBoard(board, current) { return false }
        steps.removeSubrange((index + 1)...)
        steps.append(board)
        if steps.count > MAX_UNDO_STEPS + 1 { steps.removeFirst(steps.count - (MAX_UNDO_STEPS + 1)) }
        index = steps.count - 1
        version += 1
        return true
    }

    /// Replace the current step with `board`, so a change that keeps going
    /// (a typing session) stays one step. Drops redo steps. If the result is
    /// the same as the step before, the step disappears (no empty steps).
    @discardableResult
    public mutating func amend(_ board: Board) -> AmendResult {
        if sameBoard(board, current) { return .unchanged }
        if index == 0 { return push(board) ? .amended : .unchanged }
        steps.removeSubrange((index + 1)...)
        version += 1
        if sameBoard(board, steps[index - 1]) {
            steps.removeLast()
            index -= 1
            return .removed
        }
        steps[index] = board
        return .amended
    }

    public mutating func undo() -> Board? {
        if !canUndo { return nil }
        index -= 1
        version += 1
        return current
    }

    public mutating func redo() -> Board? {
        if !canRedo { return nil }
        index += 1
        version += 1
        return current
    }

    /// Fold a remote change into every step (spec §12): `isCurrent` is true
    /// for the step the board is on, false for the rest, so undo only walks
    /// back this device's own work.
    public mutating func rebase(_ apply: (Board, Bool) -> Board) {
        let at = index
        steps = steps.enumerated().map { apply($0.element, $0.offset == at) }
    }

    /// Apply `change` to every step, then merge neighbouring steps that
    /// became identical, so the change never leaves an empty undo step
    /// behind (used to drop abandoned empty text boxes, spec §9.6).
    public mutating func rewriteAll(_ change: (Board) -> Board) {
        var next: [Board] = []
        var at = 0
        for (original, board) in steps.map(change).enumerated() {
            if next.last.map({ !sameBoard($0, board) }) ?? true { next.append(board) }
            if original == index { at = next.count - 1 }
        }
        steps = next
        index = at
        version += 1
    }
}
