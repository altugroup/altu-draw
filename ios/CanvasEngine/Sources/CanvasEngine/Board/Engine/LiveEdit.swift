// SPDX-License-Identifier: AGPL-3.0-or-later

/// A drag that changes some items as it goes (moving or resizing a
/// selection, a text box or an image). Every frame is computed by the caller
/// from the board as it was when the drag began (`start`); only the dragged
/// items are taken from that result, so changes made to other items
/// meanwhile are kept. Releasing records one undo step, only if something
/// changed; a cancel (or an undo/redo mid-drag) puts the dragged items back
/// (spec §9.6, §9.7, §10.5, §18.6).
/// Mirrors web/src/app/_lib/board/engine/liveEdit.ts.
public final class LiveEdit {
    public let start: Board
    private var done = false
    private let ids: Set<String>
    private var release: () -> Void = {}
    private let engine: BoardEngine

    public init(_ engine: BoardEngine, _ ids: [String]) {
        // A typing session in progress is recorded first, as its own step.
        engine.endGroup()
        self.engine = engine
        start = engine.board
        self.ids = Set(ids)
        release = engine.onInterrupt { [weak self] in self?.cancel() }
    }

    public func update(_ next: Board) {
        if !done { engine.setLiveBoard(takeItems(engine.board, next, ids)) }
    }

    public func finish() {
        if done { return }
        done = true
        release()
        engine.commit(engine.board)
    }

    public func cancel() {
        if done { return }
        done = true
        release()
        engine.setLiveBoard(takeItems(engine.board, start, ids))
    }
}

/// `board` with the items named in `ids` replaced by their versions in `from`.
public func takeItems(_ board: Board, _ from: Board, _ ids: Set<String>) -> Board {
    func pick<T>(_ list: [T], _ source: [T], _ id: (T) -> String) -> [T] {
        if !list.contains(where: { ids.contains(id($0)) }) { return list }
        var byId: [String: T] = [:]
        for item in source where ids.contains(id(item)) { byId[id(item)] = item }
        return list.map { byId[id($0)] ?? $0 }
    }
    var next = board
    next.images = pick(board.images, from.images) { $0.id }
    next.strokes = pick(board.strokes, from.strokes) { $0.id }
    next.texts = pick(board.texts, from.texts) { $0.id }
    return next
}
