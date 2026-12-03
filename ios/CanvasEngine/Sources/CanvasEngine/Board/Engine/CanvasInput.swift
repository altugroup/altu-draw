// SPDX-License-Identifier: AGPL-3.0-or-later

/// Pointer input on the board canvas (spec §3.5, §4.1, §4.2, §5, §8.1).
/// Mirrors web/src/app/_lib/board/engine/canvasInput.ts.
///
/// The canvas sees every event before the surface's pan/pinch layer: a
/// stroke is marked open before the gesture layer sees the same press.
///
/// At most one action is open. The pointer that opened it owns it; moves,
/// ups and cancels from any other pointer never reach it (iPadOS cancels
/// touches it decides are the resting hand, and the palm lifts on its own —
/// ending the pen's stroke on those would cut letters short).
public final class CanvasInput {
    private var open: PointerAction?
    /// Pointers the canvas took for a tool action: they never pan.
    private var claimed: Set<Int> = []
    /// Kind of the last canvas press, so a pen's double-click is ignored.
    private var lastPressKind: PointerKind?
    /// When a double-click was handled from the press (double-click dedupe).
    private var lastActivationAt = -Double.infinity

    private let engine: BoardEngine
    private let gestures: GestureTracker
    private let pencilOnly: PencilOnlyStore
    private let touchscreen: Bool

    init(_ engine: BoardEngine, _ gestures: GestureTracker, _ pencilOnly: PencilOnlyStore, touchscreen: Bool) {
        self.engine = engine
        self.gestures = gestures
        self.pencilOnly = pencilOnly
        self.touchscreen = touchscreen
    }

    // ── Facts for the gesture layer ────────────────────────────────────

    public func isClaimed(_ pointerId: Int) -> Bool { claimed.contains(pointerId) }

    public func hasNonFingerAction() -> Bool { open != nil && open?.kind != .touch }

    /// The pointer that owns the open action, if any.
    public var openPointer: (kind: PointerKind, pointerId: Int)? { open.map { ($0.kind, $0.pointerId) } }

    /// A second finger landed: abort an action a finger owns (spec §4.4).
    public func abortFingerAction() {
        guard let open, open.kind == .touch else { return }
        self.open = nil
        claimed.remove(open.pointerId)
        open.abort()
    }

    /// Wrap up the open action before undo/redo/clear jumps the board.
    public func interrupt() {
        guard let open else { return }
        self.open = nil
        claimed.remove(open.pointerId)
        open.end(.cancel)
    }

    // ── Press ──────────────────────────────────────────────────────────

    func down(_ event: PointerEvent) {
        let kind = event.kind
        // Only the primary mouse button acts on the board (right-click doesn't draw).
        if kind == .mouse && event.button != 0 { return }
        lastPressKind = kind
        // A read-only board takes no tool action; the press is left to pan.
        if engine.readOnly { return }

        // 1. Pen first: Pencil detection, whatever the tool and modifiers.
        if kind == .pen && pencilOnly.notePen() { engine.showNotice(PENCIL_NOTICE) }

        let pencilOnlyOn = pencilOnly.getSnapshot().enabled
        let decision = decidePress(PressFacts(
            imageActive: engine.state.activeImageId != nil,
            kind: kind,
            modifier: event.modifier,
            open: openPointer,
            otherFingerDown: kind == .touch && gestures.fingerCount > 0,
            pencilOnly: pencilOnlyOn,
            pointerId: event.pointerId,
            pressConsumed: engine.pressConsumed
        ))

        switch decision {
        case .pass, .ignore: return
        default: break
        }

        if decision.discardOpen, let palm = open {
            open = nil
            claimed.remove(palm.pointerId)
            palm.discard()
        }

        if case .consume = decision {
            engine.pressConsumed = false
            claimed.insert(event.pointerId)
            return
        }
        if case .deactivateImage = decision {
            engine.deactivateImage()
            claimed.insert(event.pointerId)
            return
        }

        // §8.1: a mouse or finger double-click (never a pen; never a finger
        // in Pencil-only mode) on a text box or image opens it.
        if kind != .pen && event.detail >= 2 && !(pencilOnlyOn && kind == .touch) {
            let at = toBoard(engine.camera, event.position)
            if activateAt(engine, at, nil) {
                lastActivationAt = engine.clock.now
                claimed.insert(event.pointerId)
                return
            }
        }

        let tool = engine.state.tool
        var action: PointerAction?
        let context = ActionContext(engine: engine, isOpen: { [weak self] action in self?.open === action })
        if tool == .draw {
            action = engine.state.brush == .eraser ? EraserAction(context, event) : StrokeAction(context, event)
        } else if let handler = engine.toolHandler(tool) {
            switch handler(event, toBoard(engine.camera, event.position)) {
            case .consumed:
                claimed.insert(event.pointerId)
                return
            case .action(let started):
                action = started
            case .none:
                break
            }
        }
        guard let action else { return } // Nothing to act on: a finger may pan.

        open = action
        claimed.insert(event.pointerId)
        // A pen or mouse action stops every finger already down (spec §4.3).
        if kind != .touch { gestures.retireFingers() }
    }

    // ── Move, end, leave ───────────────────────────────────────────────

    func move(_ event: PointerEvent) {
        if let open {
            if event.pointerId == open.pointerId { open.move(event) }
            return
        }
        // Hover preview: a hovering mouse or Pencil in the Draw tool.
        if event.kind != .touch && event.buttons == 0 && engine.state.tool == .draw && !engine.readOnly {
            engine.preview.hover(event.position)
        }
    }

    func finish(_ event: PointerEvent, _ reason: EndReason) {
        claimed.remove(event.pointerId)
        guard let open, open.pointerId == event.pointerId else { return }
        self.open = nil
        open.end(reason)
    }

    func leave(_ event: PointerEvent) {
        if !leaveIsMeaningful(event.kind, touchscreen: touchscreen) {
            // Only a hovering Pencil (nothing open) leaving hides the preview.
            if event.kind == .pen && event.buttons == 0 && open == nil { engine.preview.hide() }
            return
        }
        // A mouse left the canvas: end and commit its stroke, hide the preview.
        if let open, open.pointerId == event.pointerId {
            self.open = nil
            claimed.remove(event.pointerId)
            open.end(.leave)
        }
        engine.preview.hide()
    }

    /// The double-click fallback (§8.1), unless it follows a pen press.
    func doubleClick(_ at: Point) {
        if engine.readOnly { return }
        if lastPressKind == .pen { return }
        if engine.clock.now - lastActivationAt < 600 { return }
        if lastPressKind == .touch && pencilOnly.getSnapshot().enabled { return }
        activateAt(engine, toBoard(engine.camera, at), nil)
    }
}
