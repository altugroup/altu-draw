// SPDX-License-Identifier: AGPL-3.0-or-later

/// Linear, item-scoped undo history (spec §12, spec/collaboration.md §5).
/// Mirrors web/src/app/_lib/board/history.ts.
///
/// Step 0 is the board as it was opened, so the first change can be undone.
/// The history stores whole boards: step `i`'s change set is the items that
/// differ between board `i − 1` and board `i`, each with its value before and
/// after. Boards are values whose arrays share storage between steps until
/// one is changed, so keeping 200 of them is cheap.
///
/// Undo and redo apply only the step's items to the live board, skipping
/// items another device has written since (foreign). A change from another
/// device is folded in with `fold`: every item it touched leaves every
/// step's change set, and steps left empty are dropped.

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

/// Add to `ids` the ids whose item differs between two lists: changed, added
/// or removed.
private func changedIds<Item: Equatable>(_ from: [Item], _ to: [Item], _ id: (Item) -> String, into ids: inout Set<String>) {
    if from == to { return }
    // The usual case: items replaced in place (a remote edit, an undo step).
    if from.count == to.count {
        var inPlace = true
        for (a, b) in zip(from, to) where a != b {
            if id(a) == id(b) { ids.insert(id(a)) } else { inPlace = false; break }
        }
        if inPlace { return }
    }
    var before: [String: Item] = [:]
    for item in from { before[id(item)] = item }
    for item in to {
        let key = id(item)
        if before[key] != item { ids.insert(key) }
        before[key] = nil
    }
    ids.formUnion(before.keys)
}

/// `live` with the items `ids` set to what they are in `target`: removed when
/// `target` lacks them, replaced in place when on the board, otherwise
/// inserted at their place in `target`'s paint order (before the next item of
/// `target` that is on the board).
private func restoreList<Item>(_ live: [Item], _ target: [Item], _ ids: Set<String>, _ id: (Item) -> String) -> [Item] {
    var wanted: [String: Item] = [:]
    for item in target where ids.contains(id(item)) { wanted[id(item)] = item }
    var kept: [Item] = []
    for item in live {
        let key = id(item)
        if !ids.contains(key) {
            kept.append(item)
        } else if let put = wanted.removeValue(forKey: key) {
            kept.append(put)
        }
    }
    if wanted.isEmpty { return kept }
    let present = Set(kept.map(id))
    var insertBefore: [String: [Item]] = [:]
    var pending: [Item] = []
    for item in target {
        let key = id(item)
        if wanted[key] != nil {
            pending.append(item)
        } else if present.contains(key), !pending.isEmpty {
            insertBefore[key] = pending
            pending = []
        }
    }
    var result: [Item] = []
    for item in kept {
        if let before = insertBefore[id(item)] { result += before }
        result.append(item)
    }
    return result + pending
}

/// One list of `live` with the items that differ between `from` and `to` set
/// as in `to`, foreign ones skipped.
private func restoreItems<Item: Equatable>(
    _ live: [Item], _ from: [Item], _ to: [Item], _ isForeign: (String) -> Bool, _ id: (Item) -> String
) -> [Item] {
    var ids = Set<String>()
    changedIds(from, to, id, into: &ids)
    ids = ids.filter { !isForeign($0) }
    return ids.isEmpty ? live : restoreList(live, to, ids, id)
}

public struct History: Sendable {
    public private(set) var steps: [Board]
    public private(set) var index = 0
    /// Bumped by every push, amend, undo and redo, by rewriteAll, and by a
    /// fold that removed the current step (not by a rebase), so a caller can
    /// tell whether the current step is still the one it recorded.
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

    /// Undo the current step on `live` (collaboration §5.4): only the step's
    /// items change back, and items `isForeign` names keep what the other
    /// device wrote. Returns the new live board, or nil with nothing to undo.
    public mutating func undo(_ live: Board? = nil, isForeign: (String) -> Bool = { _ in false }) -> Board? {
        if !canUndo { return nil }
        let board = restore(live ?? current, from: steps[index], to: steps[index - 1], isForeign)
        index -= 1
        version += 1
        return board
    }

    /// Redo the next step on `live`, as `undo` does.
    public mutating func redo(_ live: Board? = nil, isForeign: (String) -> Bool = { _ in false }) -> Board? {
        if !canRedo { return nil }
        let board = restore(live ?? current, from: steps[index], to: steps[index + 1], isForeign)
        index += 1
        version += 1
        return board
    }

    private func restore(_ live: Board, from: Board, to: Board, _ isForeign: (String) -> Bool) -> Board {
        var next = live
        next.strokes = restoreItems(live.strokes, from.strokes, to.strokes, isForeign) { $0.id }
        next.texts = restoreItems(live.texts, from.texts, to.texts, isForeign) { $0.id }
        next.images = restoreItems(live.images, from.images, to.images, isForeign) { $0.id }
        // Usually the result is the stored step itself: keep that board.
        return sameBoard(next, to) && next.background == to.background ? to : next
    }

    /// Fold a change from another device into history (collaboration §5.3).
    /// `apply` puts the records that won on a board, as on the live board;
    /// `live` is the live board after it. Every item the change touched
    /// leaves every step's change set (each step takes the live board's
    /// item), and a step left with no change is removed, `index` moving down
    /// for each one at or before it. Remote creations thus never enter a
    /// change set.
    public mutating func fold(_ apply: (Board) -> Board, live: Board) {
        let applied = steps.map(apply)
        var touched = Set<String>()
        for (board, step) in zip(applied, steps) {
            changedIds(step.strokes, board.strokes, { $0.id }, into: &touched)
            changedIds(step.texts, board.texts, { $0.id }, into: &touched)
            changedIds(step.images, board.images, { $0.id }, into: &touched)
        }
        // The live board's item in every step (TypeScript: the same object,
        // since identity is what tells a change set apart), the background too.
        func swap<Item>(_ list: [Item], _ liveList: [Item], _ id: (Item) -> String) -> [Item] {
            if touched.isEmpty { return list }
            var liveItems: [String: Item] = [:]
            for item in liveList where touched.contains(id(item)) { liveItems[id(item)] = item }
            return list.map { touched.contains(id($0)) ? (liveItems[id($0)] ?? $0) : $0 }
        }
        let unified = zip(applied, steps).map { board, step -> Board in
            var next = board
            next.strokes = swap(next.strokes, live.strokes) { $0.id }
            next.texts = swap(next.texts, live.texts) { $0.id }
            next.images = swap(next.images, live.images) { $0.id }
            if live.background != nil, next.background != step.background { next.background = live.background }
            return next
        }
        var next: [Board] = []
        var at = 0
        var currentRemoved = false
        for (original, board) in unified.enumerated() {
            let keep = next.last.map { !sameBoard($0, board) } ?? true
            if keep { next.append(board) }
            if original == index {
                at = next.count - 1
                currentRemoved = !keep
            }
        }
        steps = next
        index = at
        if currentRemoved { version += 1 }
    }

    /// Apply `apply` to every step without touching change sets, for what is
    /// the same in every step (the background, spec §12). `isCurrent` is true
    /// for the step the board is on.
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
