// SPDX-License-Identifier: AGPL-3.0-or-later

/// The Draw tool's two actions: a stroke (Pen/Highlighter, any shape; spec §6, §7)
/// and a stroke-eraser sweep (spec §6.7). Ownership is enforced by the
/// caller; these only see their own pointer's events.
/// Mirrors web/src/app/_lib/board/engine/drawActions.ts.

struct ActionContext {
    let engine: BoardEngine
    /// Whether this action is still the canvas's open action.
    let isOpen: (PointerAction) -> Bool
}

// ── Stroke ─────────────────────────────────────────────────────────────

public final class StrokeAction: PointerAction {
    public let kind: PointerKind
    public let pointerId: Int
    private let ctx: ActionContext
    private var capture: StrokeCapture
    private var hold: HoldTimer!
    private var lastBoard: Point
    private var finished = false

    init(_ ctx: ActionContext, _ event: PointerEvent) {
        self.ctx = ctx
        let engine = ctx.engine
        kind = event.kind
        pointerId = event.pointerId
        // Hide the hover preview and leave sizing mode.
        engine.preview.hide(true)

        let state = engine.state
        let start = toBoard(engine.camera, event.position)
        lastBoard = start
        capture = StrokeCapture(engine.createId(), start, state.shape, StrokeStyle(
            brush: state.brush == .highlighter ? .highlighter : .pen,
            color: state.color,
            opacity: state.opacity,
            // One grid step is at most 1/8 screen px at the zoom it is drawn at.
            precision: precisionForZoom(engine.camera.zoom),
            // Board units: the same setting draws the same width at any zoom.
            width: state.size
        ))
        hold = HoldTimer(clock: engine.clock) { [weak self] in self?.onHold() }
        if capture.isFreehand { hold.update(event.position) }
        engine.setLocalLive(capture.stroke)
    }

    public func move(_ event: PointerEvent) {
        let engine = ctx.engine
        let samples = capture.isFreehand ? event.coalescedSamples : [event.position]
        let camera = engine.camera
        let points = samples.map { toBoard(camera, $0) }
        lastBoard = points[points.count - 1]
        if capture.addSamples(points, camera.zoom) { engine.setLocalLive(capture.stroke) }
        if capture.isFreehand { hold.update(event.position) }
    }

    public func end(_ reason: EndReason) {
        if finished { return }
        finished = true
        let engine = ctx.engine
        hold.cancel()
        let zoom = engine.camera.zoom
        var up: Point?
        if case .up(let at) = reason { up = toBoard(engine.camera, at) }
        let stroke = capture.finish(up, zoom)
        var committed = false
        if let stroke {
            var next = engine.board
            next.strokes.append(stroke)
            committed = engine.commit(next)
            engine.recent.add(stroke, zoom, engine.clock.now)
        }
        // After the commit, so the finished stroke is on the board before its
        // preview disappears. A tap that stores nothing ends the stream as
        // dropped (collaboration §4.3).
        engine.sync.endLive(committed)
        engine.setLocalLive(nil)
        // Two quick taps of the Pencil tip are writing (":", "=", "i"), never a
        // double-tap: they activate nothing (spec §8.2).
    }

    public func abort() {
        drop()
    }

    public func discard() {
        drop()
    }

    private func drop() {
        if finished { return }
        finished = true
        hold.cancel()
        ctx.engine.setLocalLive(nil)
        ctx.engine.sync.endLive(false)
    }

    /// The pen rested for 500 ms (spec §7): a hold at the stroke start makes a
    /// straight line; otherwise try to snap the stroke to a shape.
    private func onHold() {
        let engine = ctx.engine
        if finished || !ctx.isOpen(self) || !capture.isFreehand { return }
        let zoom = engine.camera.zoom
        if isStartHold(capture.freehandPoints, zoom) {
            capture.startLine(lastBoard)
            engine.setLocalLive(capture.stroke)
            return
        }
        guard let snap = recognizeShape(capture.freehandPoints, snapMinSize(zoom)) else { return }
        capture.applySnap(snap, lastBoard)
        engine.setLocalLive(capture.stroke)
    }
}

// ── Stroke eraser ──────────────────────────────────────────────────────

public final class EraserAction: PointerAction {
    public let kind: PointerKind
    public let pointerId: Int
    private let ctx: ActionContext
    private var last: Point
    private var removedAny = false
    private var finished = false

    init(_ ctx: ActionContext, _ event: PointerEvent) {
        self.ctx = ctx
        kind = event.kind
        pointerId = event.pointerId
        ctx.engine.preview.hide(true)
        // An open typing session is its own step, not part of this sweep's.
        ctx.engine.endGroup()
        last = toBoard(ctx.engine.camera, event.position)
        sweep(last, last)
    }

    public func move(_ event: PointerEvent) {
        for sample in event.coalescedSamples {
            let next = toBoard(ctx.engine.camera, sample)
            sweep(last, next)
            last = next
        }
    }

    /// The whole sweep is one undo step, only if something was removed.
    public func end(_ reason: EndReason) {
        if finished { return }
        finished = true
        if removedAny { ctx.engine.commit(ctx.engine.board) }
    }

    /// Pinch abort: keep what was already removed (spec §4.4).
    public func abort() {
        end(.cancel)
    }

    /// A palm's sweep: put back what it removed.
    public func discard() {
        if finished { return }
        finished = true
        if removedAny { ctx.engine.setLiveBoard(ctx.engine.committedBoard) }
    }

    private func sweep(_ a: Point, _ b: Point) {
        let engine = ctx.engine
        let zoom = engine.camera.zoom
        let radius = eraserRadiusPx(engine.state.size, zoom) / zoom
        let board = engine.board
        let strokes = strokesTouchedBy(board.strokes, a, b, radius)
        // Text boxes are hit at the height they are shown (rendered LaTeX can
        // be taller than the stored box).
        let texts = textsTouchedBy(engine.hitBoard.texts, a, b, radius)
        if strokes.isEmpty && texts.isEmpty { return }
        let goneStrokes = Set(strokes)
        let goneTexts = Set(texts)
        removedAny = true
        var next = board
        if !strokes.isEmpty { next.strokes = board.strokes.filter { !goneStrokes.contains($0.id) } }
        if !texts.isEmpty { next.texts = board.texts.filter { !goneTexts.contains($0.id) } }
        engine.setLiveBoard(next)
        // An erased box that was being edited stops being edited.
        if let editing = engine.state.editingTextId, goneTexts.contains(editing) { engine.setEditingText(nil) }
    }
}
