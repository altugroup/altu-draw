// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// One stroke being drawn (spec §6.1–§6.5, §7 "after a snap"). No view: the
/// canvas feeds it board-unit samples and reads `stroke` to draw.
/// Mirrors web/src/app/_lib/board/input/strokeCapture.ts.
///
/// - Freehand keeps every sample at least 0.75 screen px from the last kept
///   point.
/// - Two-point shapes keep the down point and the latest point; a zero-size
///   shape has no geometry (a tap with a shape tool stores nothing).
/// - After hold-to-snap, a line or circle keeps following the pen (end point
///   or rim), and a triangle or rectangle is frozen.
/// - After a hold at the stroke start, the stroke is a line from the first
///   point that follows the pen; the freehand points are kept, and a line
///   shorter than 6 screen px at the end is stored as them instead.

/// Freehand samples closer than this on screen to the last kept one are dropped.
public let MIN_SAMPLE_SPACING_PX = 0.75

public struct StrokeStyle: Equatable, Sendable {
    public var brush: Brush
    public var color: String
    public var opacity: Double
    /// The stroke's storage grid (spec/board-format.md §4.2).
    public var precision: Int?
    public var width: Double

    public init(brush: Brush, color: String, opacity: Double, precision: Int? = nil, width: Double) {
        self.brush = brush
        self.color = color
        self.opacity = opacity
        self.precision = precision
        self.width = width
    }
}

public struct StrokeCapture {
    private enum Mode {
        case freehand(points: [Point])
        case shape(current: Point, shape: ShapeKind)
        /// A snapped line or circle that follows the pen. `fallback`: after a
        /// hold at the stroke start, the freehand points, stored if the line
        /// stays short.
        case follow(geometry: StrokeGeometry, fallback: [Point]? = nil)
        case frozen(geometry: StrokeGeometry)
    }

    public let id: String
    private var mode: Mode
    private let start: Point
    private let style: StrokeStyle

    public init(_ id: String, _ start: Point, _ shape: ShapeChoice, _ style: StrokeStyle) {
        self.id = id
        self.start = start
        self.style = style
        if let kind = ShapeKind(rawValue: shape.rawValue), shape != .freehand {
            mode = .shape(current: start, shape: kind)
        } else {
            mode = .freehand(points: [start])
        }
    }

    /// The stroke as it stands, or nil while a shape has no size yet.
    public var stroke: Stroke? {
        guard let geometry = currentGeometry else { return nil }
        return Stroke(
            brush: style.brush, color: style.color, geometry: geometry, id: id, opacity: style.opacity, width: style.width,
            precision: style.precision
        )
    }

    /// Still an unsnapped freehand stroke (hold-to-snap may test it).
    public var isFreehand: Bool {
        if case .freehand = mode { return true }
        return false
    }

    public var freehandPoints: [Point] {
        if case .freehand(let points) = mode { return points }
        return []
    }

    /// How many freehand points are kept (0 once it is no longer freehand):
    /// what an incremental painter needs to draw only the new segments.
    public var freehandCount: Int {
        if case .freehand(let points) = mode { return points.count }
        return 0
    }

    /// Feed samples from one move (coalesced, for freehand). `zoom` converts
    /// the screen-px spacing rule. Returns whether the stroke changed.
    @discardableResult
    public mutating func addSamples(_ samples: [Point], _ zoom: Double) -> Bool {
        guard let latest = samples.last else { return false }
        switch mode {
        case .freehand(var points):
            let minGap = MIN_SAMPLE_SPACING_PX / zoom
            var added = false
            // Take the array out of `mode` so appending does not copy it.
            mode = .frozen(geometry: .freehand(points: []))
            for sample in samples where distance(points[points.count - 1], sample) >= minGap {
                points.append(sample)
                added = true
            }
            mode = .freehand(points: points)
            return added
        case .shape(_, let shape):
            // Shapes use only the latest position, not coalesced samples.
            mode = .shape(current: latest, shape: shape)
            return true
        case .follow:
            follow(latest)
            return true
        case .frozen:
            return false
        }
    }

    /// Replace the freehand stroke with a recognised shape (spec §7).
    public mutating func applySnap(_ snap: SnappedShape, _ pointer: Point) {
        guard isFreehand else { return }
        if snap.shape == .line || snap.shape == .circle {
            mode = .follow(geometry: snap.geometry)
            follow(pointer)
        } else {
            mode = .frozen(geometry: snap.geometry)
        }
    }

    /// Hold at stroke start (spec §7): replace the freehand stroke with a line
    /// from its first point to `pointer` that keeps following the pen, like a
    /// snapped line. The caller checks `isStartHold` first.
    public mutating func startLine(_ pointer: Point) {
        guard case .freehand(let points) = mode else { return }
        mode = .follow(geometry: .line(from: start, to: start), fallback: points)
        follow(pointer)
    }

    /// End of the stroke. `up` is the lift position (nil for a cancel, whose
    /// position is unreliable). Returns the finished stroke, or nil when
    /// there is nothing to store.
    public mutating func finish(_ up: Point?, _ zoom: Double) -> Stroke? {
        // The lift point counts (a quick dash often lifts before its last
        // move arrives), with the usual spacing rule; frozen shapes ignore it.
        if let up { addSamples([up], zoom) }
        // A hold at the start that never moved away (a slow dot): store the
        // freehand stroke as it was, not a line under 6 screen px.
        if case .follow(.line(let from, let to), let fallback?) = mode, distance(from, to) * zoom < SHAPE_SNAP_HOLD_TOLERANCE_PX {
            return Stroke(
                brush: style.brush, color: style.color, geometry: .freehand(points: fallback), id: id, opacity: style.opacity,
                width: style.width, precision: style.precision
            )
        }
        return stroke
    }

    private mutating func follow(_ pointer: Point) {
        guard case .follow(let geometry, let fallback) = mode else { return }
        switch geometry {
        case .line(let from, _):
            mode = .follow(geometry: .line(from: from, to: pointer), fallback: fallback)
        case .circle(let cx, let cy, _):
            mode = .follow(
                geometry: .circle(cx: cx, cy: cy, r: jsMax(1e-6, hypot(pointer.x - cx, pointer.y - cy))), fallback: fallback
            )
        default:
            break
        }
    }

    private var currentGeometry: StrokeGeometry? {
        switch mode {
        case .freehand(let points): return .freehand(points: points)
        case .shape(let current, let shape): return shapeFromDrag(shape, start, current)
        case .follow(let geometry, _), .frozen(let geometry): return geometry
        }
    }
}
