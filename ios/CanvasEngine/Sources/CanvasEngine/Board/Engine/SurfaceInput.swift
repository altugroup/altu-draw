// SPDX-License-Identifier: AGPL-3.0-or-later

/// Input on the board surface: pan and pinch (via `GestureTracker`), the
/// wheel (spec §2.4), the last pointer position (§15) and resizing (§2.1).
/// It sees each pointer event after the canvas has.
/// Mirrors web/src/app/_lib/board/engine/surfaceInput.ts.

/// A wheel or trackpad scroll (the DOM `WheelEvent` facts).
public struct WheelEvent: Equatable, Sendable {
    /// Where the pointer is, in the surface.
    public var position: Point
    public var deltaX: Double
    public var deltaY: Double
    /// 0 pixels, 1 lines, 2 pages.
    public var deltaMode = 0
    public var altKey = false
    public var ctrlKey = false
    public var metaKey = false
    public var shiftKey = false

    public init(position: Point, deltaX: Double, deltaY: Double) {
        self.position = position
        self.deltaX = deltaX
        self.deltaY = deltaY
    }
}

final class SurfaceInput {
    private let engine: BoardEngine
    private let gestures: GestureTracker
    private let touchscreen: Bool

    init(_ engine: BoardEngine, _ gestures: GestureTracker, touchscreen: Bool) {
        self.engine = engine
        self.gestures = gestures
        self.touchscreen = touchscreen
    }

    private func track(_ event: PointerEvent) {
        engine.lastPointer = toBoard(engine.camera, event.position)
    }

    func down(_ event: PointerEvent) {
        track(event)
        // On a read-only board a plain mouse or pen drag pans: there is nothing else it could do.
        gestures.down(event.pointerId, event.kind, event.position, event.modifier || engine.readOnly)
    }

    func move(_ event: PointerEvent) {
        track(event)
        gestures.move(event.pointerId, event.position)
    }

    func end(_ event: PointerEvent) {
        gestures.up(event.pointerId)
    }

    func leave(_ event: PointerEvent) {
        // A mouse leaving the board ends its pan; touch and touchscreen-pen
        // leaves mean nothing mid-gesture (§3.4).
        if leaveIsMeaningful(event.kind, touchscreen: touchscreen) { gestures.endPan(event.pointerId) }
    }

    func wheel(_ event: WheelEvent) {
        let at = event.position
        let view = engine.viewport ?? (height: 800, width: 1200)
        let delta = wheelDeltaPx(
            deltaMode: event.deltaMode, deltaX: event.deltaX, deltaY: event.deltaY, pageWidth: view.width, pageHeight: view.height
        )
        if event.ctrlKey || event.metaKey {
            // Includes trackpad pinch, which arrives as Ctrl + wheel.
            engine.zoomAt(at, engine.camera.zoom * wheelZoomFactor(delta.dy))
        } else if event.altKey {
            engine.setSize(sizeAfterWheel(engine.state.size, event.deltaY, event.shiftKey))
            engine.preview.startSizing(at)
        } else {
            let camera = engine.camera
            engine.setCamera(Camera(x: camera.x - delta.dx, y: camera.y - delta.dy, zoom: camera.zoom))
        }
    }

    func keyUp(_ event: KeyEvent) {
        if event.key == "Alt" { engine.preview.stopSizing() }
    }

    func blur() {
        engine.preview.stopSizing()
    }
}
