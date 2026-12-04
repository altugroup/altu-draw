// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasRender
import UIKit

/// How far a stroke's paint reaches from its centre line, in screen points.
func inkReach(_ stroke: Stroke, zoom: Double) -> Double {
    // Pen and highlighter alike: half the line width, plus antialiasing.
    max(1, stroke.width * zoom) / 2 + 2
}

/// The live layer: the stroke being drawn, painted incrementally.
///
/// Every batch of samples only repaints the rectangle the new segments
/// touch (`setNeedsDisplay(_:)`), so the cost of a sample does not grow with
/// the viewport or with the board. Inside that rectangle the paint is the
/// engine's own `drawStroke` — the same draw list that paints the stroke
/// once it is committed — clipped by UIKit to the dirty rectangle. For a
/// long freehand stroke only the run of points that can reach the rectangle
/// is traced, which gives the same pixels: it is one path, so a stroke with
/// opacity never darkens where it meets its earlier part.
final class LiveInkView: UIView {
    /// Strokes to show, in paint order.
    private(set) var strokes: [Stroke] = []
    var camera = INITIAL_CAMERA
    /// The board's background is light: default white ink is shown near-black (spec §13).
    var light = false
    /// `draw(_:)` calls and their total and longest time, for the perf readout.
    private(set) var drawStats = TimingStats()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        contentMode = .redraw
        clearsContextBeforeDrawing = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func resetStats() { drawStats = TimingStats() }

    /// The screen rectangle a stroke's paint can touch.
    func paintBounds(_ stroke: Stroke) -> CGRect {
        screenRect(geometryBounds(stroke.geometry), reach: inkReach(stroke, zoom: camera.zoom))
    }

    private func screenRect(_ rect: Rect, reach: Double) -> CGRect {
        let a = toScreen(camera, Point(x: rect.minX, y: rect.minY))
        let b = toScreen(camera, Point(x: rect.maxX, y: rect.maxY))
        return CGRect(x: a.x - reach, y: a.y - reach, width: b.x - a.x + 2 * reach, height: b.y - a.y + 2 * reach)
    }

    /// Show `next`, repainting only `dirty` (nil: everything).
    func show(_ next: [Stroke], dirty: CGRect?) {
        strokes = next
        if let dirty {
            let clipped = dirty.intersection(bounds)
            if !clipped.isNull && !clipped.isEmpty { setNeedsDisplay(clipped.integral) }
        } else {
            setNeedsDisplay()
        }
    }

    /// The rectangle to repaint when a freehand stroke grew from `oldCount`
    /// points: the new segments and the one before them (its end cap
    /// becomes a join).
    func growthBounds(_ stroke: Stroke, from oldCount: Int) -> CGRect {
        guard case .freehand(let points) = stroke.geometry, !points.isEmpty else { return paintBounds(stroke) }
        let first = max(0, min(points.count - 1, oldCount - 2))
        var minX = Double.infinity, minY = Double.infinity, maxX = -Double.infinity, maxY = -Double.infinity
        for point in points[first...] {
            minX = min(minX, point.x)
            minY = min(minY, point.y)
            maxX = max(maxX, point.x)
            maxY = max(maxY, point.y)
        }
        return screenRect(Rect(minX: minX, minY: minY, maxX: maxX, maxY: maxY), reach: inkReach(stroke, zoom: camera.zoom))
    }

    /// The part of a long freehand stroke that can paint inside `rect`
    /// (board units, already grown by the stroke's reach): from the first
    /// segment that touches it to the end. Nil when nothing does.
    private func window(_ stroke: Stroke, _ rect: Rect) -> Stroke? {
        guard case .freehand(let points) = stroke.geometry, points.count > 48 else { return stroke }
        var first = -1
        for i in 1..<points.count {
            let a = points[i - 1]
            let b = points[i]
            if max(a.x, b.x) >= rect.minX && min(a.x, b.x) <= rect.maxX && max(a.y, b.y) >= rect.minY && min(a.y, b.y) <= rect.maxY {
                first = i - 1
                break
            }
        }
        if first < 0 { return nil }
        if first == 0 { return stroke }
        var part = stroke
        part.geometry = .freehand(points: Array(points[first...]))
        return part
    }

    override func draw(_ rect: CGRect) {
        guard !strokes.isEmpty, let context = UIGraphicsGetCurrentContext() else { return }
        let started = CACurrentMediaTime()
        let dpr = Double(max(1, contentScaleFactor))
        let viewport = Viewport(dpr: dpr, height: Double(bounds.height), width: Double(bounds.width))
        let a = toBoard(camera, Point(x: Double(rect.minX), y: Double(rect.minY)))
        let b = toBoard(camera, Point(x: Double(rect.maxX), y: Double(rect.maxY)))
        var parts: [Stroke] = []
        for stroke in strokes {
            let reach = inkReach(stroke, zoom: camera.zoom) / camera.zoom
            let area = Rect(minX: a.x - reach, minY: a.y - reach, maxX: b.x + reach, maxY: b.y + reach)
            if let part = window(stroke, area) { parts.append(part) }
        }
        if parts.isEmpty { return }
        let size = sizeCanvas(viewport)
        let list = RecordingContext(width: Double(size.width), height: Double(size.height))
        applyCamera(list, camera, dpr)
        let scale = InkScale(dpr: dpr, zoom: camera.zoom)
        for part in parts { drawStroke(list, shownStroke(part, light), scale) }
        // The draw list is in device pixels with y down. UIKit's context is
        // in points with y down; `DrawListRenderer` flips a y-up bitmap, so
        // flip once more here and the two cancel.
        context.saveGState()
        context.scaleBy(x: 1 / CGFloat(dpr), y: 1 / CGFloat(dpr))
        context.translateBy(x: 0, y: CGFloat(size.height))
        context.scaleBy(x: 1, y: -1)
        DrawListRenderer().draw(list.ops, in: context, height: size.height)
        context.restoreGState()
        drawStats.add(CACurrentMediaTime() - started)
    }
}

/// Count, total and longest of a repeated measurement, in seconds.
struct TimingStats {
    private(set) var count = 0
    private(set) var total = 0.0
    private(set) var longest = 0.0

    mutating func add(_ seconds: Double) {
        count += 1
        total += seconds
        longest = max(longest, seconds)
    }

    var averageMicros: Int { count == 0 ? 0 : Int((total / Double(count) * 1e6).rounded()) }
    var longestMicros: Int { Int((longest * 1e6).rounded()) }
}
