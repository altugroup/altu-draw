// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CoreGraphics
import Foundation

/// Executes the engine's draw lists with Core Graphics — the one place a
/// `DrawOp` becomes pixels. It follows the web canvas rules the lists were
/// recorded under:
///
/// - coordinates are y-down; an op's `transform` maps them to device pixels;
/// - line widths are in the op's coordinates, shadow blur is in **device
///   pixels** whatever the transform (and whatever the screen scale: the
///   target must be a context whose base space is device pixels, e.g. a
///   `BitmapSurface`, not a view's scaled layer context);
/// - colours are sRGB; `alpha` multiplies the colour's own alpha and applies
///   to the shadow too;
/// - an arc runs clockwise on screen from `from` to `to`.
public struct DrawListRenderer {
    /// The decoded picture for a `drawImage` op's `file` (a content hash).
    public var image: (String) -> CGImage?
    /// How pictures are resampled (the canvas's `imageSmoothingQuality`).
    public var imageInterpolation: CGInterpolationQuality

    public init(image: @escaping (String) -> CGImage? = { _ in nil }, imageInterpolation: CGInterpolationQuality = .low) {
        self.image = image
        self.imageInterpolation = imageInterpolation
    }

    /// Run `ops` on `context`, a bitmap context `height` pixels tall with its
    /// origin at the bottom left (Core Graphics' default).
    public func draw(_ ops: [DrawOp], in context: CGContext, height: Int) {
        context.saveGState()
        // Device pixels, y down, origin top left: the canvas's space.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.setShouldAntialias(true)
        context.setMiterLimit(10)
        for op in ops {
            context.saveGState()
            run(op, context)
            context.restoreGState()
        }
        context.restoreGState()
    }

    public func draw(_ ops: [DrawOp], on surface: BitmapSurface) {
        draw(ops, in: surface.context, height: surface.height)
    }

    private func run(_ op: DrawOp, _ context: CGContext) {
        switch op {
        case .clearRect(let rect, let transform):
            context.concatenate(transform.cg)
            context.clear(rect.cg)

        case .fillRect(let rect, let color, let alpha, let transform):
            context.concatenate(transform.cg)
            context.setAlpha(CGFloat(alpha))
            context.setFillColor(cgColor(color))
            context.fill(rect.cg)

        case .fill(let path, let rule, let color, let alpha, let shadowBlur, let shadowColor, let transform):
            shadow(context, shadowBlur, shadowColor)
            context.concatenate(transform.cg)
            context.setAlpha(CGFloat(alpha))
            context.setFillColor(cgColor(color))
            trace(path, context)
            if !context.isPathEmpty { context.fillPath(using: rule == .evenodd ? .evenOdd : .winding) }

        case .stroke(let path, let color, let alpha, let lineWidth, let lineCap, let lineJoin, let shadowBlur, let shadowColor, let transform):
            shadow(context, shadowBlur, shadowColor)
            context.concatenate(transform.cg)
            context.setAlpha(CGFloat(alpha))
            context.setStrokeColor(cgColor(color))
            context.setLineWidth(CGFloat(lineWidth))
            context.setLineCap(lineCap == .round ? .round : lineCap == .square ? .square : .butt)
            context.setLineJoin(lineJoin == .round ? .round : lineJoin == .bevel ? .bevel : .miter)
            trace(path, context)
            if !context.isPathEmpty { context.strokePath() }

        case .drawImage(let file, let rect, let alpha, let transform):
            guard let picture = image(file) else { return }
            context.concatenate(transform.cg)
            context.setAlpha(CGFloat(alpha))
            context.interpolationQuality = imageInterpolation
            // Core Graphics draws images y-up; flip within the rectangle.
            context.translateBy(x: CGFloat(rect.x), y: CGFloat(rect.y + rect.h))
            context.scaleBy(x: 1, y: -1)
            context.draw(picture, in: CGRect(x: 0, y: 0, width: rect.w, height: rect.h))
        }
    }

    /// Set before the op's transform: Core Graphics takes the blur in the
    /// context's base space (device pixels here), as the canvas does.
    private func shadow(_ context: CGContext, _ blur: Double, _ color: String?) {
        guard blur > 0, let color, let parsed = CSSColor(color), parsed.a > 0 else { return }
        context.setShadow(offset: .zero, blur: CGFloat(blur), color: parsed.cgColor)
    }

    private func cgColor(_ text: String) -> CGColor { (CSSColor(text) ?? CSSColor(r: 0, g: 0, b: 0)).cgColor }

    private func trace(_ path: [PathStep], _ context: CGContext) {
        context.beginPath()
        var open = false
        for step in path {
            switch step {
            case .move(let x, let y):
                context.move(to: CGPoint(x: x, y: y))
                open = true
            case .line(let x, let y):
                // The canvas rule: a lineTo with no subpath starts one.
                if open { context.addLine(to: CGPoint(x: x, y: y)) } else { context.move(to: CGPoint(x: x, y: y)) }
                open = true
            case .arc(let cx, let cy, let r, let from, let to):
                // y is down here, so Core Graphics' "counter-clockwise" is
                // the canvas's clockwise.
                context.addArc(center: CGPoint(x: cx, y: cy), radius: CGFloat(r), startAngle: CGFloat(from), endAngle: CGFloat(to), clockwise: false)
                open = true
            case .close:
                if open { context.closePath() }
            }
        }
    }
}

extension Transform2D {
    var cg: CGAffineTransform { CGAffineTransform(a: CGFloat(a), b: CGFloat(b), c: CGFloat(c), d: CGFloat(d), tx: CGFloat(e), ty: CGFloat(f)) }
}

extension DrawRect {
    var cg: CGRect { CGRect(x: x, y: y, width: w, height: h) }
}
