// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Handwriting → the picture the math model reads (spec §9.7, "Convert to
/// math"). Mirrors web/src/app/_lib/board/math/rasterize.ts operation for
/// operation, so both apps hand the model the same pixels
/// (fixtures/math/raster.json checks it).

/// The model's input side, in pixels.
public let MATH_MODEL_SIDE = 384
private let INK_HEIGHT = 96.0
private let MAX_WIDTH = 1536.0
private let MARGIN = 12.0
private let MIN_PEN = 2.0
private let MAX_PEN = 6.0

/// A grey picture: one byte per pixel, 0 black … 255 white, row-major.
public struct GreyImage: Equatable, Sendable {
    public var data: [UInt8]
    public var height: Int
    public var width: Int
}

/// The polylines a stroke is drawn along (outlines for shapes).
public func strokePolylines(_ stroke: Stroke) -> [[Point]] {
    if case .circle(let cx, let cy, let r) = stroke.geometry {
        let steps = 48
        return [(0...steps).map { i in
            let angle = Double(i) / Double(steps) * Double.pi * 2
            return Point(x: cx + r * cos(angle), y: cy + r * sin(angle))
        }]
    }
    return [outlinePolyline(stroke.geometry)]
}

/// The strokes' geometry bounds, unpadded; nil for none.
public func inkBounds(_ strokes: [Stroke]) -> Rect? {
    var rect: Rect?
    for stroke in strokes { rect = unionRect(rect, geometryBounds(stroke.geometry)) }
    return rect
}

/// Uint8ClampedArray's store: clamp, then round half to even.
@inline(__always) private func clampByte(_ value: Double) -> UInt8 {
    if !(value > 0) { return 0 }
    if value >= 255 { return 255 }
    return UInt8(value.rounded(.toNearestOrEven))
}

/// Draw the strokes as a formula picture: black ink, white ground.
public func drawFormula(_ strokes: [Stroke]) -> GreyImage? {
    guard let bounds = inkBounds(strokes) else { return nil }
    let inkW = max(bounds.maxX - bounds.minX, 1)
    let inkH = max(bounds.maxY - bounds.minY, 1)
    let scale = min(INK_HEIGHT / max(inkH, inkW / 8), (MAX_WIDTH - 2 * MARGIN) / inkW)
    let width = Int((inkW * scale).rounded(.up) + 2 * MARGIN)
    let height = Int((inkH * scale).rounded(.up) + 2 * MARGIN)
    var data = [UInt8](repeating: 255, count: width * height)
    let map = { (p: Point) in Point(x: (p.x - bounds.minX) * scale + MARGIN, y: (p.y - bounds.minY) * scale + MARGIN) }

    for stroke in strokes {
        let radius = min(MAX_PEN, max(MIN_PEN, stroke.width * scale)) / 2
        for line in strokePolylines(stroke) {
            var points = line.map(map)
            if points.count == 1 { points.append(points[0]) }
            if points.count < 2 { continue }
            for i in 1..<points.count { drawSegment(&data, width, height, points[i - 1], points[i], radius) }
        }
    }
    return GreyImage(data: data, height: height, width: width)
}

/// A round-capped segment, antialiased over one pixel; ink darkens, never lightens.
private func drawSegment(_ data: inout [UInt8], _ width: Int, _ height: Int, _ a: Point, _ b: Point, _ radius: Double) {
    let x0 = max(0, Int((min(a.x, b.x) - radius - 1).rounded(.down)))
    let x1 = min(width - 1, Int((max(a.x, b.x) + radius + 1).rounded(.up)))
    let y0 = max(0, Int((min(a.y, b.y) - radius - 1).rounded(.down)))
    let y1 = min(height - 1, Int((max(a.y, b.y) + radius + 1).rounded(.up)))
    if x0 > x1 || y0 > y1 { return }
    let dx = b.x - a.x
    let dy = b.y - a.y
    let length2 = dx * dx + dy * dy
    for y in y0...y1 {
        for x in x0...x1 {
            let px = Double(x) + 0.5
            let py = Double(y) + 0.5
            let t = length2 == 0 ? 0 : max(0, min(1, ((px - a.x) * dx + (py - a.y) * dy) / length2))
            let d = hypot(px - (a.x + t * dx), py - (a.y + t * dy))
            let cover = max(0, min(1, radius + 0.5 - d))
            if cover <= 0 { continue }
            let index = y * width + x
            let value = 255 * (1 - cover)
            if value < Double(data[index]) { data[index] = clampByte(value) }
        }
    }
}

/// Resample to `side` × `side`, ignoring the aspect ratio, by averaging the
/// source area under each output pixel.
public func resampleSquare(_ image: GreyImage, side: Int = MATH_MODEL_SIDE) -> [Float] {
    var out = [Float](repeating: 0, count: side * side)
    let sx = Double(image.width) / Double(side)
    let sy = Double(image.height) / Double(side)
    let samples = 3
    for y in 0..<side {
        for x in 0..<side {
            var sum = 0.0
            for j in 0..<samples {
                for i in 0..<samples {
                    sum += bilinear(
                        image,
                        (Double(x) + (Double(i) + 0.5) / Double(samples)) * sx - 0.5,
                        (Double(y) + (Double(j) + 0.5) / Double(samples)) * sy - 0.5
                    )
                }
            }
            out[y * side + x] = Float(sum / Double(samples * samples))
        }
    }
    return out
}

private func bilinear(_ image: GreyImage, _ x: Double, _ y: Double) -> Double {
    let cx = max(0, min(Double(image.width - 1), x))
    let cy = max(0, min(Double(image.height - 1), y))
    let x0 = Int(cx.rounded(.down))
    let y0 = Int(cy.rounded(.down))
    let x1 = min(image.width - 1, x0 + 1)
    let y1 = min(image.height - 1, y0 + 1)
    let fx = cx - Double(x0)
    let fy = cy - Double(y0)
    let at = { (px: Int, py: Int) in Double(image.data[py * image.width + px]) }
    let top = at(x0, y0) * (1 - fx) + at(x1, y0) * fx
    let bottom = at(x0, y1) * (1 - fx) + at(x1, y1) * fx
    return top * (1 - fy) + bottom * fy
}

/// The model's input tensor data, shape [1, 3, 384, 384]: each grey value
/// rescaled to 0…1 and normalised with mean 0.5 and std 0.5, in all three
/// channels. Nil when there is no ink.
public func mathModelInput(_ strokes: [Stroke]) -> [Float]? {
    guard let picture = drawFormula(strokes) else { return nil }
    let grey = resampleSquare(picture)
    let plane = grey.count
    var tensor = [Float](repeating: 0, count: 3 * plane)
    for i in 0..<plane {
        let value = Float((Double(grey[i]) / 255 - 0.5) / 0.5)
        tensor[i] = value
        tensor[plane + i] = value
        tensor[2 * plane + i] = value
    }
    return tensor
}
