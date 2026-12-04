// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Pan and pinch (spec §2.2, §2.3) with the finger rules of §4.3 and §4.4.
/// Mirrors web/src/app/_lib/board/input/gestures.ts.
///
/// A state machine without any view: the surface feeds it pointer downs,
/// moves and ups in surface-local points, and it reads and writes the camera
/// through its host. It runs *after* the canvas has seen the same press, so
/// a stroke the canvas just opened is already visible through the host.
///
/// Rules:
/// - A finger pans when the canvas did not claim it (it isn't drawing,
///   selecting, filling…). A mouse or pen pans only when a modifier was held
///   at press time.
/// - Pans are absolute: camera offset = offset at start + total movement.
///   A finger's pan eases in over its first few points (`easeInPan`, §2.2.1).
/// - A second finger drops any pan, aborts a finger action on the canvas and
///   starts a pinch from the two true finger positions. Each pinch frame is
///   computed from the start values, never accumulated.
/// - Lifting a finger of a pinch leaves a pan with the remaining finger, or
///   (with three down) restarts the pinch with the two that remain.
/// - A finger that lands while a pen/mouse action is open is a palm: it is
///   ignored until it lifts. Fingers already down when a pen opens a stroke
///   are retired the same way: they stop panning and never resume.

public struct GestureHost {
    /// Abort a canvas action owned by a finger (a second finger landed).
    public var abortFingerAction: () -> Void
    public var getCamera: () -> Camera
    /// Whether the canvas has an open action owned by a pen or mouse.
    public var hasNonFingerAction: () -> Bool
    /// Whether the canvas has taken this pointer for a tool action.
    public var isClaimed: (Int) -> Bool
    public var setCamera: (Camera) -> Void

    public init(
        abortFingerAction: @escaping () -> Void, getCamera: @escaping () -> Camera, hasNonFingerAction: @escaping () -> Bool,
        isClaimed: @escaping (Int) -> Bool, setCamera: @escaping (Camera) -> Void
    ) {
        self.abortFingerAction = abortFingerAction
        self.getCamera = getCamera
        self.hasNonFingerAction = hasNonFingerAction
        self.isClaimed = isClaimed
        self.setCamera = setCamera
    }
}

public final class GestureTracker {
    private struct Pan {
        var id: Int
        /// A finger's pan, which eases in (§2.2.1).
        var soft: Bool
        var startCamera: Camera
        var startPointer: Point
    }

    private struct Pinch {
        var boardPoint: Point
        var ids: (Int, Int)
        var startDistance: Double
        var startZoom: Double

        func includes(_ id: Int) -> Bool { ids.0 == id || ids.1 == id }
    }

    /// Fingers that count: down, not a palm, not retired. In landing order
    /// (a JavaScript `Map` keeps insertion order; the pinch takes the first two).
    private var fingers: [(id: Int, position: Point)] = []
    /// Palms and retired fingers, ignored until they lift.
    private var ignored: Set<Int> = []
    private var pan: Pan?
    private var pinch: Pinch?
    private let host: GestureHost

    public init(_ host: GestureHost) {
        self.host = host
    }

    /// Fingers currently tracked (palms excluded).
    public var fingerCount: Int { fingers.count }

    public func isTrackedFinger(_ id: Int) -> Bool { fingers.contains { $0.id == id } }

    public var isPinching: Bool { pinch != nil }

    /// Whether this pointer is moving the camera.
    public func isPanning(_ id: Int) -> Bool { pan?.id == id }

    /// Whether any pointer is panning.
    public var hasPan: Bool { pan != nil }

    private func position(of id: Int) -> Point? { fingers.first { $0.id == id }?.position }

    /// A pointer went down on the board. Returns true when it started a pan
    /// owned by the surface.
    @discardableResult
    public func down(_ id: Int, _ kind: PointerKind, _ position: Point, _ modifier: Bool) -> Bool {
        if kind != .touch {
            if !modifier { return false }
            pan = Pan(id: id, soft: false, startCamera: host.getCamera(), startPointer: position)
            return true
        }

        if host.hasNonFingerAction() {
            ignored.insert(id) // A palm under the pen.
            return false
        }
        if let index = fingers.firstIndex(where: { $0.id == id }) {
            fingers[index].position = position
        } else {
            fingers.append((id, position))
        }

        if fingers.count == 1 {
            if !host.isClaimed(id) {
                pan = Pan(id: id, soft: true, startCamera: host.getCamera(), startPointer: position)
                return true
            }
            return false
        }

        if fingers.count == 2 {
            pan = nil
            host.abortFingerAction()
            startPinch()
        }
        // A third finger joins nothing; the pinch keeps its two.
        return false
    }

    public func move(_ id: Int, _ position: Point) {
        if ignored.contains(id) { return }
        if let index = fingers.firstIndex(where: { $0.id == id }) { fingers[index].position = position }

        if let pinch {
            if pinch.includes(id) { applyPinch() }
            return
        }
        if let pan, pan.id == id {
            let dx = position.x - pan.startPointer.x
            let dy = position.y - pan.startPointer.y
            let moved = pan.soft ? easeInPan(dx, dy) : Point(x: dx, y: dy)
            host.setCamera(Camera(x: pan.startCamera.x + moved.x, y: pan.startCamera.y + moved.y, zoom: pan.startCamera.zoom))
        }
    }

    /// The pointer lifted or was cancelled.
    public func up(_ id: Int) {
        if ignored.remove(id) != nil { return }
        if pan?.id == id { pan = nil }
        guard let index = fingers.firstIndex(where: { $0.id == id }) else { return }
        fingers.remove(at: index)

        if let pinch {
            if !pinch.includes(id) { return }
            if fingers.count >= 2 {
                startPinch()
            } else {
                self.pinch = nil
                if let rest = fingers.first, !host.isClaimed(rest.id) {
                    // Continue as a one-finger pan from where everything is now.
                    pan = Pan(id: rest.id, soft: true, startCamera: host.getCamera(), startPointer: rest.position)
                }
            }
        }
    }

    /// A mouse left the board: its pan ends (spec §2.2).
    public func endPan(_ id: Int) {
        if pan?.id == id { pan = nil }
    }

    /// A pen (or mouse) opened a stroke: every finger already down stops
    /// moving the camera and never resumes; a new touch is needed (spec §4.3).
    public func retireFingers() {
        for finger in fingers { ignored.insert(finger.id) }
        fingers.removeAll()
        pan = nil
        pinch = nil
    }

    /// Forget everything (e.g. the window lost focus).
    public func reset() {
        fingers.removeAll()
        ignored.removeAll()
        pan = nil
        pinch = nil
    }

    private func startPinch() {
        let a = fingers[0]
        let b = fingers[1]
        let mid = Point(x: (a.position.x + b.position.x) / 2, y: (a.position.y + b.position.y) / 2)
        let camera = host.getCamera()
        pinch = Pinch(
            boardPoint: toBoard(camera, mid), ids: (a.id, b.id),
            startDistance: jsMax(1, hypot(b.position.x - a.position.x, b.position.y - a.position.y)), startZoom: camera.zoom
        )
    }

    private func applyPinch() {
        guard let pinch, let a = position(of: pinch.ids.0), let b = position(of: pinch.ids.1) else { return }
        let distance = jsMax(1, hypot(b.x - a.x, b.y - a.y))
        let zoom = clampZoom((pinch.startZoom * distance) / pinch.startDistance)
        host.setCamera(pinToScreen(pinch.boardPoint, Point(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), zoom))
    }
}
