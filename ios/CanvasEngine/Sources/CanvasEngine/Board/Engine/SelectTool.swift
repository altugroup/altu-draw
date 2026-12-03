// SPDX-License-Identifier: AGPL-3.0-or-later

/// The Select tool's canvas press (spec §9.7). A press that hits an item
/// selects it and starts moving it at once; a miss clears the selection and
/// starts a marquee. Either way the pointer is taken, so a finger that
/// selects never pans (the gesture layer sees it as claimed).
/// Mirrors web/src/app/_lib/board/engine/selectTool.ts.
public func selectPressHandler(_ engine: BoardEngine) -> ToolPressHandler {
    { [unowned engine] event, at in
        if let hit = selectHitAt(engine.hitBoard, at, engine.camera.zoom) {
            engine.select([hit])
            return .action(MoveItemsAction(engine, event, [hit]))
        }
        engine.ui.set { $0.selection = [] }
        return .action(MarqueeAction(engine, event, at))
    }
}

/// Moving selected items by the pointer movement, in board units.
public final class MoveItemsAction: PointerAction {
    public let kind: PointerKind
    public let pointerId: Int
    private let edit: LiveEdit
    private let origin: Point
    private let engine: BoardEngine
    private let ids: [String]

    public init(_ engine: BoardEngine, _ event: PointerEvent, _ ids: [String]) {
        self.engine = engine
        self.ids = ids
        kind = event.kind
        pointerId = event.pointerId
        origin = event.position
        edit = LiveEdit(engine, ids)
    }

    public func move(_ event: PointerEvent) {
        let p = event.position
        let zoom = engine.camera.zoom
        edit.update(moveItems(edit.start, ids, (p.x - origin.x) / zoom, (p.y - origin.y) / zoom))
    }

    public func end(_ reason: EndReason) {
        if reason == .cancel { edit.cancel() } else { edit.finish() }
    }

    public func abort() {
        edit.cancel()
    }

    public func discard() {
        edit.cancel()
    }
}

/// A marquee: on release it selects what it caught; a cancel selects nothing.
public final class MarqueeAction: PointerAction {
    public let kind: PointerKind
    public let pointerId: Int
    private var current: Point
    private let start: Point
    private let engine: BoardEngine

    public init(_ engine: BoardEngine, _ event: PointerEvent, _ start: Point) {
        self.engine = engine
        self.start = start
        kind = event.kind
        pointerId = event.pointerId
        current = start
    }

    public func move(_ event: PointerEvent) {
        current = toBoard(engine.camera, event.position)
        let rect = rectFromPoints(start, current)
        engine.ui.set { $0.marquee = rect }
    }

    public func end(_ reason: EndReason) {
        if reason == .cancel {
            clear()
            return
        }
        if case .up(let at) = reason { current = toBoard(engine.camera, at) }
        let selection = marqueeSelection(engine.hitBoard, rectFromPoints(start, current))
        engine.ui.set {
            $0.marquee = nil
            $0.selection = selection
        }
    }

    public func abort() {
        clear()
    }

    public func discard() {
        clear()
    }

    private func clear() {
        engine.ui.set {
            $0.marquee = nil
            $0.selection = []
        }
    }
}
