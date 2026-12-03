// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Coordinate quantization (spec/board-format.md §4).
/// Mirrors web/src/app/_lib/codec/quantize.ts.
///
/// A stroke stores its coordinates as integers on a grid of 2^-precision
/// board units. Everything here is exact IEEE-754 double arithmetic with
/// powers of two: no `rounded()`, no logarithms, no `pow`.

public let MIN_PRECISION = -16
public let MAX_PRECISION = 24
/// One step = 1/8 board unit: what a stroke drawn at 100% zoom gets.
public let DEFAULT_PRECISION = 3
/// Largest magnitude of a quantized coordinate: 2^50.
public let MAX_QUANTUM: Int64 = 1_125_899_906_842_624
private let MAX_QUANTUM_D = 1_125_899_906_842_624.0

/// 2^exponent, exact, for an integer exponent in −64…64.
@inline(__always)
public func pow2(_ exponent: Int) -> Double {
    scalbn(1.0, exponent)
}

/// A usable precision from anything: integers are clamped, the rest is 3.
public func clampPrecision(_ precision: Int) -> Int {
    min(MAX_PRECISION, max(MIN_PRECISION, precision))
}

/// The JavaScript model allows any number as a precision: a non-integer is 3.
public func clampPrecision(_ precision: Double) -> Int {
    guard precision.isFinite, precision == precision.rounded(.towardZero) else { return DEFAULT_PRECISION }
    return Int(min(Double(MAX_PRECISION), max(Double(MIN_PRECISION), precision)))
}

/// The grid index of `value`: floor(value × 2^precision + 0.5), saturated at
/// ±2^50; NaN becomes 0. Ties go up (0.5 → 1, −0.5 → 0, −1.5 → −1).
@inline(__always)
public func quantize(_ value: Double, _ precision: Int) -> Int64 {
    let scaled = value * pow2(precision)
    if scaled != scaled { return 0 }
    if scaled >= MAX_QUANTUM_D { return MAX_QUANTUM }
    if scaled <= -MAX_QUANTUM_D { return -MAX_QUANTUM }
    return Int64((scaled + 0.5).rounded(.down))
}

/// The board-unit value of a grid index (exact).
@inline(__always)
public func dequantize(_ quantum: Int64, _ precision: Int) -> Double {
    Double(quantum) / pow2(precision)
}

/// The smallest integer e in range with 2^e ≥ value (value > 0, finite).
private func ceilLog2(_ value: Double) -> Int {
    var e = MIN_PRECISION
    while e < MAX_PRECISION && pow2(e) < value { e += 1 }
    return e
}

/// The precision for a stroke drawn at `zoom`: one step is at most 1/8 screen
/// pixel, i.e. the smallest e with 2^e ≥ 8 × zoom. 100% → 3, 1024× → 13,
/// 0.001× → −6.
public func precisionForZoom(_ zoom: Double) -> Int {
    if !(zoom > 0) || zoom == .infinity { return DEFAULT_PRECISION }
    return ceilLog2(8 * zoom)
}

/// `precision` lowered until `maxAbs × 2^precision ≤ 2^50`, so a far-away
/// stroke loses grid resolution instead of saturating.
public func fitPrecision(_ precision: Int, _ maxAbs: Double) -> Int {
    var p = precision
    while p > MIN_PRECISION && maxAbs * pow2(p) > MAX_QUANTUM_D { p -= 1 }
    return p
}

/// Every coordinate the geometry stores (sizes included).
public func geometryNumbers(_ geometry: StrokeGeometry) -> [Double] {
    switch geometry {
    case .freehand(let points), .polygon(let points):
        var out: [Double] = []
        out.reserveCapacity(points.count * 2)
        for point in points {
            out.append(point.x)
            out.append(point.y)
        }
        return out
    case .line(let from, let to):
        return [from.x, from.y, to.x, to.y]
    case .square(let x, let y, let side):
        return [x, y, side]
    case .circle(let cx, let cy, let r):
        return [cx, cy, r]
    case .triangle(let x, let y, let w, let h):
        return [x, y, w, h]
    case .rightTriangle(let x0, let y0, let x1, let y1):
        return [x0, y0, x1, y1]
    }
}

/// `Math.max(a, b)`: NaN if either is NaN (Swift's `max` is not).
@inline(__always)
func jsMax(_ a: Double, _ b: Double) -> Double {
    if a.isNaN || b.isNaN { return .nan }
    return a > b ? a : b
}

@inline(__always)
func jsMin(_ a: Double, _ b: Double) -> Double {
    if a.isNaN || b.isNaN { return .nan }
    return a < b ? a : b
}

/// A precision for a stroke that has none (boards from before the binary
/// format). The grid step is at most:
/// - freehand: 1/8 of the smallest non-zero gap between neighbouring points
///   (points are captured ≥ 0.75 screen px apart, so this recovers the zoom);
///   a single point: 1/8 of the width;
/// - every other geometry: 1/2048 of its larger extent.
public func inferPrecision(geometry: StrokeGeometry, width: Double) -> Int {
    var target = 0.0 // the step must be ≤ target
    switch geometry {
    case .freehand(let points):
        var gap = Double.infinity
        if points.count > 1 {
            for i in 1..<points.count {
                let d = jsMax(abs(points[i].x - points[i - 1].x), abs(points[i].y - points[i - 1].y))
                if d > 0 && d < gap { gap = d }
            }
        }
        target = (gap == .infinity ? width : gap) / 8
    default:
        var extent = 0.0
        switch geometry {
        case .line(let from, let to):
            extent = jsMax(abs(to.x - from.x), abs(to.y - from.y))
        case .square(_, _, let side):
            extent = side
        case .circle(_, _, let r):
            extent = 2 * r
        case .triangle(_, _, let w, let h):
            extent = jsMax(w, h)
        case .rightTriangle(let x0, let y0, let x1, let y1):
            extent = jsMax(abs(x1 - x0), abs(y1 - y0))
        case .polygon(let points):
            var minX = Double.infinity, maxX = -Double.infinity, minY = Double.infinity, maxY = -Double.infinity
            for point in points {
                if point.x < minX { minX = point.x }
                if point.x > maxX { maxX = point.x }
                if point.y < minY { minY = point.y }
                if point.y > maxY { maxY = point.y }
            }
            extent = jsMax(maxX - minX, maxY - minY)
        case .freehand:
            break
        }
        target = (extent > 0 ? extent : width) / 2048
    }
    if !(target > 0) || target == .infinity { return DEFAULT_PRECISION }
    // Smallest e with 2^-e ≤ target, i.e. target × 2^e ≥ 1.
    var e = MIN_PRECISION
    while e < MAX_PRECISION && target * pow2(e) < 1 { e += 1 }
    return e
}

public func inferPrecision(_ stroke: Stroke) -> Int {
    inferPrecision(geometry: stroke.geometry, width: stroke.width)
}
