// SPDX-License-Identifier: AGPL-3.0-or-later

/// Input on the board surface: pan and pinch (via `GestureTracker`), the
/// wheel (spec §2.4), the last pointer position (§15) and resizing (§2.1),
/// and a finger pan's momentum after it lifts (§2.2.1). It sees each pointer
/// event after the canvas has. The platform drives a glide's frames
/// (`glideFrame`), as the web's `requestAnimationFrame` does.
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
    private let momentum = PanMomentum()
    /// The camera the glide last set: anything else moving it ends the glide.
    private var glided: Camera?
    /// The system's Reduce Motion setting: no glide while it is on.
    var reduceMotion: () -> Bool = { false }
    /// A glide started: the platform calls `glideFrame` on every display frame until it returns false.
    var onGlide: (() -> Void)?

    init(_ engine: BoardEngine, _ gestures: GestureTracker, touchscreen: Bool) {
        self.engine = engine
        self.gestures = gestures
        self.touchscreen = touchscreen
    }

    private func track(_ event: PointerEvent) {
        engine.lastPointer = toBoard(engine.camera, event.position)
    }

    private func time(_ event: PointerEvent) -> Double { event.timeStamp ?? engine.clock.now }

    var isGliding: Bool { momentum.gliding }

    func stopGlide() {
        momentum.stop()
        glided = nil
    }

    /// Advance a glide to `now` (ms, the touches' time base). Returns whether it goes on.
    func glideFrame(_ now: Double) -> Bool {
        let camera = engine.camera
        if let glided, glided != camera {
            stopGlide()
            return false
        }
        if let step = momentum.frame(now) {
            engine.setCamera(Camera(x: camera.x + step.x, y: camera.y + step.y, zoom: camera.zoom))
        }
        glided = momentum.gliding ? engine.camera : nil
        return momentum.gliding
    }

    func down(_ event: PointerEvent) {
        track(event)
        // Any press on the board stops a glide at once and starts a new pan's samples.
        stopGlide()
        // On a read-only board a plain mouse or pen drag pans: there is nothing else it could do.
        gestures.down(event.pointerId, event.kind, event.position, event.modifier || engine.readOnly)
    }

    func move(_ event: PointerEvent) {
        track(event)
        gestures.move(event.pointerId, event.position)
        if event.kind == .touch && gestures.isPanning(event.pointerId) { momentum.track(time(event), event.position) }
    }

    func end(_ event: PointerEvent) {
        gestures.up(event.pointerId)
        momentum.clear()
    }

    func up(_ event: PointerEvent) {
        let fingerPan = event.kind == .touch && gestures.isPanning(event.pointerId)
        gestures.up(event.pointerId)
        // Only the last finger off the glass lets the board glide.
        if fingerPan, gestures.fingerCount == 0, let onGlide, !reduceMotion(), momentum.release(time(event)) {
            glided = engine.camera
            onGlide()
        } else {
            momentum.clear()
        }
    }

    func leave(_ event: PointerEvent) {
        // A mouse leaving the board ends its pan; touch and touchscreen-pen
        // leaves mean nothing mid-gesture (§3.4).
        if leaveIsMeaningful(event.kind, touchscreen: touchscreen) { gestures.endPan(event.pointerId) }
    }

    func wheel(_ event: WheelEvent) {
        stopGlide()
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
        stopGlide()
    }
}
