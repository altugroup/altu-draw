// SPDX-License-Identifier: AGPL-3.0-or-later

/// The drawing surface the renderer paints on: the part of the web's
/// `CanvasRenderingContext2D` the engine uses, call for call.
///
/// The engine's paint functions (`Scene.swift`, `Strokes.swift`,
/// `Grid.swift`) are written against this protocol exactly as the TypeScript
/// is written against the canvas. `RecordingContext` turns the calls into a
/// **draw list** (`[DrawOp]`), which is what the logic vectors pin
/// (fixtures/logic/README.md "Draw lists") and what the Core Graphics
/// backend executes (the `CanvasRender` module). The engine itself never
/// touches a pixel.
public protocol Canvas2D: AnyObject {
    var fillStyle: String { get set }
    var strokeStyle: String { get set }
    var globalAlpha: Double { get set }
    var lineWidth: Double { get set }
    var lineCap: LineCap { get set }
    var lineJoin: LineJoin { get set }
    /// In device pixels: not scaled by the transform (the canvas rule).
    var shadowBlur: Double { get set }
    var shadowColor: String { get set }

    /// The backing store's size in device pixels (`ctx.canvas.width/height`).
    var canvasWidth: Double { get }
    var canvasHeight: Double { get }

    func save()
    func restore()
    func setTransform(_ a: Double, _ b: Double, _ c: Double, _ d: Double, _ e: Double, _ f: Double)
    func beginPath()
    func moveTo(_ x: Double, _ y: Double)
    func lineTo(_ x: Double, _ y: Double)
    /// A circular arc, radians, clockwise in y-down coordinates.
    func arc(_ cx: Double, _ cy: Double, _ r: Double, _ from: Double, _ to: Double)
    func closePath()
    func clearRect(_ x: Double, _ y: Double, _ w: Double, _ h: Double)
    func fillRect(_ x: Double, _ y: Double, _ w: Double, _ h: Double)
    func fill(_ rule: FillRule)
    func stroke()
    /// `file` is the picture's content hash (`BoardImage.file.hash`); the
    /// backend looks the decoded picture up by it.
    func drawImage(_ file: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double)
}

public enum LineCap: String, Equatable, Sendable {
    case butt, round, square
}

public enum LineJoin: String, Equatable, Sendable {
    case miter, round, bevel
}

public enum FillRule: String, Equatable, Sendable {
    case nonzero, evenodd
}

/// `[a, b, c, d, e, f]`: device x = a·x + c·y + e, device y = b·x + d·y + f.
public struct Transform2D: Equatable, Sendable {
    public var a: Double
    public var b: Double
    public var c: Double
    public var d: Double
    public var e: Double
    public var f: Double

    public init(_ a: Double, _ b: Double, _ c: Double, _ d: Double, _ e: Double, _ f: Double) {
        self.a = a
        self.b = b
        self.c = c
        self.d = d
        self.e = e
        self.f = f
    }

    public static let identity = Transform2D(1, 0, 0, 1, 0, 0)
    public var values: [Double] { [a, b, c, d, e, f] }
}

public enum PathStep: Equatable, Sendable {
    case move(x: Double, y: Double)
    case line(x: Double, y: Double)
    case arc(cx: Double, cy: Double, r: Double, from: Double, to: Double)
    case close
}

public struct DrawRect: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var w: Double
    public var h: Double

    public init(_ x: Double, _ y: Double, _ w: Double, _ h: Double) {
        self.x = x
        self.y = y
        self.w = w
        self.h = h
    }
}

/// One operation that puts pixels on the canvas, with the state that applied
/// to it. State changes that draw nothing do not appear.
public enum DrawOp: Equatable, Sendable {
    case clearRect(rect: DrawRect, transform: Transform2D)
    case fillRect(rect: DrawRect, color: String, alpha: Double, transform: Transform2D)
    case fill(path: [PathStep], rule: FillRule, color: String, alpha: Double, shadowBlur: Double, shadowColor: String?, transform: Transform2D)
    case stroke(
        path: [PathStep], color: String, alpha: Double, lineWidth: Double, lineCap: LineCap, lineJoin: LineJoin, shadowBlur: Double,
        shadowColor: String?, transform: Transform2D
    )
    case drawImage(file: String, rect: DrawRect, alpha: Double, transform: Transform2D)
}

/// A `Canvas2D` that keeps the canvas state (transform, colours, line style,
/// shadow, save/restore) and records one `DrawOp` per drawing call.
/// Mirrors `RecordingContext` in web/src/test/logic/fns/render.ts.
public final class RecordingContext: Canvas2D {
    private struct State {
        var fillStyle = "#000000"
        var globalAlpha = 1.0
        var lineCap = LineCap.butt
        var lineJoin = LineJoin.miter
        var lineWidth = 1.0
        var shadowBlur = 0.0
        var shadowColor = "rgba(0, 0, 0, 0)"
        var strokeStyle = "#000000"
        var transform = Transform2D.identity
    }

    public private(set) var ops: [DrawOp] = []
    public let canvasWidth: Double
    public let canvasHeight: Double
    private var state = State()
    private var stack: [State] = []
    private var path: [PathStep] = []

    public init(width: Double = 1, height: Double = 1) {
        canvasWidth = width
        canvasHeight = height
    }

    public var fillStyle: String {
        get { state.fillStyle }
        set { state.fillStyle = newValue }
    }

    public var strokeStyle: String {
        get { state.strokeStyle }
        set { state.strokeStyle = newValue }
    }

    public var globalAlpha: Double {
        get { state.globalAlpha }
        set { state.globalAlpha = newValue }
    }

    public var lineWidth: Double {
        get { state.lineWidth }
        set { state.lineWidth = newValue }
    }

    public var lineCap: LineCap {
        get { state.lineCap }
        set { state.lineCap = newValue }
    }

    public var lineJoin: LineJoin {
        get { state.lineJoin }
        set { state.lineJoin = newValue }
    }

    public var shadowBlur: Double {
        get { state.shadowBlur }
        set { state.shadowBlur = newValue }
    }

    public var shadowColor: String {
        get { state.shadowColor }
        set { state.shadowColor = newValue }
    }

    public func save() { stack.append(state) }

    public func restore() {
        if let previous = stack.popLast() { state = previous }
    }

    public func setTransform(_ a: Double, _ b: Double, _ c: Double, _ d: Double, _ e: Double, _ f: Double) {
        state.transform = Transform2D(a, b, c, d, e, f)
    }

    public func beginPath() { path = [] }
    public func moveTo(_ x: Double, _ y: Double) { path.append(.move(x: x, y: y)) }
    public func lineTo(_ x: Double, _ y: Double) { path.append(.line(x: x, y: y)) }

    public func arc(_ cx: Double, _ cy: Double, _ r: Double, _ from: Double, _ to: Double) {
        path.append(.arc(cx: cx, cy: cy, r: r, from: from, to: to))
    }

    public func closePath() { path.append(.close) }

    private var shadow: String? { state.shadowBlur > 0 ? state.shadowColor : nil }

    public func clearRect(_ x: Double, _ y: Double, _ w: Double, _ h: Double) {
        ops.append(.clearRect(rect: DrawRect(x, y, w, h), transform: state.transform))
    }

    public func fillRect(_ x: Double, _ y: Double, _ w: Double, _ h: Double) {
        ops.append(.fillRect(rect: DrawRect(x, y, w, h), color: state.fillStyle, alpha: state.globalAlpha, transform: state.transform))
    }

    public func fill(_ rule: FillRule = .nonzero) {
        ops.append(.fill(
            path: path, rule: rule, color: state.fillStyle, alpha: state.globalAlpha, shadowBlur: state.shadowBlur, shadowColor: shadow,
            transform: state.transform
        ))
    }

    public func stroke() {
        ops.append(.stroke(
            path: path, color: state.strokeStyle, alpha: state.globalAlpha, lineWidth: state.lineWidth, lineCap: state.lineCap,
            lineJoin: state.lineJoin, shadowBlur: state.shadowBlur, shadowColor: shadow, transform: state.transform
        ))
    }

    public func drawImage(_ file: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double) {
        ops.append(.drawImage(file: file, rect: DrawRect(x, y, w, h), alpha: state.globalAlpha, transform: state.transform))
    }
}
