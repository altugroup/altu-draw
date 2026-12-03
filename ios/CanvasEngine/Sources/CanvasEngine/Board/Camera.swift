// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Camera maths (spec §2). Pure functions on an immutable camera value.
/// Mirrors web/src/app/_lib/board/camera.ts.
///
/// screen = board × zoom + offset, measured from the board's top-left corner.
public struct Camera: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var zoom: Double

    public init(x: Double, y: Double, zoom: Double) {
        self.x = x
        self.y = y
        self.zoom = zoom
    }
}

public let MIN_ZOOM = 0.001
public let MAX_ZOOM = 1024.0

public let INITIAL_CAMERA = Camera(x: 0, y: 0, zoom: 1)

/// Clamp to the zoom limits; a non-finite zoom becomes 1.
public func clampZoom(_ zoom: Double) -> Double {
    if !zoom.isFinite { return 1 }
    return min(MAX_ZOOM, max(MIN_ZOOM, zoom))
}

public func toBoard(_ camera: Camera, _ screen: Point) -> Point {
    Point(x: (screen.x - camera.x) / camera.zoom, y: (screen.y - camera.y) / camera.zoom)
}

public func toScreen(_ camera: Camera, _ board: Point) -> Point {
    Point(x: board.x * camera.zoom + camera.x, y: board.y * camera.zoom + camera.y)
}

/// Zoom to `zoom` keeping the board point under the screen `anchor` fixed.
/// The zoom is clamped first, so at a limit the board does not slide.
public func zoomAround(_ camera: Camera, _ anchor: Point, _ zoom: Double) -> Camera {
    let next = clampZoom(zoom)
    let fixed = toBoard(camera, anchor)
    return Camera(x: anchor.x - fixed.x * next, y: anchor.y - fixed.y * next, zoom: next)
}

/// Place the board point `board` under the screen point `screen` at `zoom`.
public func pinToScreen(_ board: Point, _ screen: Point, _ zoom: Double) -> Camera {
    Camera(x: screen.x - board.x * zoom, y: screen.y - board.y * zoom, zoom: zoom)
}

public func panBy(_ camera: Camera, _ dx: Double, _ dy: Double) -> Camera {
    Camera(x: camera.x + dx, y: camera.y + dy, zoom: camera.zoom)
}

/// Keep the view centred when the view resizes by (dw, dh).
public func afterResize(_ camera: Camera, _ dw: Double, _ dh: Double) -> Camera {
    panBy(camera, dw / 2, dh / 2)
}

/// The camera that fits `rect` (board units) centred in a view of
/// `width` × `height` px, leaving `margin` (a fraction of the view) free on
/// every side and never zooming in past `maxZoom`. A rect thinner than one
/// unit is treated as one unit wide/tall.
public func fitRect(_ rect: Rect, _ width: Double, _ height: Double, _ margin: Double, _ maxZoom: Double) -> Camera {
    let contentW = jsMax(1, rect.maxX - rect.minX)
    let contentH = jsMax(1, rect.maxY - rect.minY)
    let zoom = jsMin(jsMin((width * (1 - 2 * margin)) / contentW, (height * (1 - 2 * margin)) / contentH), maxZoom)
    return Camera(
        x: width / 2 - ((rect.minX + rect.maxX) / 2) * zoom,
        y: height / 2 - ((rect.minY + rect.maxY) / 2) * zoom,
        zoom: zoom
    )
}

// ── Wheel (spec §2.4) ──────────────────────────────────────────────────

/// ⌘/Ctrl + wheel zoom factor; scrolling down (positive deltaY) zooms out.
public func wheelZoomFactor(_ deltaY: Double) -> Double { exp(-0.002 * deltaY) }

private let LINE_PX = 16.0

/// Wheel deltas in screen px, whatever the event's deltaMode
/// (0 pixels, 1 lines, 2 pages).
public func wheelDeltaPx(deltaMode: Int, deltaX: Double, deltaY: Double, pageWidth: Double, pageHeight: Double) -> (dx: Double, dy: Double) {
    if deltaMode == 1 { return (deltaX * LINE_PX, deltaY * LINE_PX) }
    if deltaMode == 2 { return (deltaX * pageWidth * 0.9, deltaY * pageHeight * 0.9) }
    return (deltaX, deltaY)
}

// ── Zoom slider and label (spec §2.5) ──────────────────────────────────

public let ZOOM_SLIDER = (max: log(MAX_ZOOM), min: log(MIN_ZOOM), step: 0.01)

public func zoomToSlider(_ zoom: Double) -> Double { log(zoom) }
public func sliderToZoom(_ value: Double) -> Double { clampZoom(exp(value)) }

public func formatZoom(_ zoom: Double) -> String {
    let percent = zoom * 100
    if percent >= 10 { return "\(jsNumberText(jsRound(percent)))%" }
    if percent >= 1 { return "\(jsToFixed(percent, 1))%" }
    return "\(jsToFixed(percent, 2))%"
}

/// An integer-valued double as JavaScript prints it (no ".0").
func jsNumberText(_ value: Double) -> String {
    if value.isNaN { return "NaN" }
    if value.isInfinite { return value < 0 ? "-Infinity" : "Infinity" }
    if value == value.rounded(.towardZero), abs(value) < 1e21 { return String(format: "%.0f", value) }
    return "\(value)"
}
