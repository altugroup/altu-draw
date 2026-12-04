// SPDX-License-Identifier: AGPL-3.0-or-later

/// Painting whole layers (spec §1 layer list, §13). Pure functions of the
/// data they are given: the caller owns the surfaces and decides when to
/// repaint. Mirrors web/src/app/_lib/board/render/scene.ts.

public struct Viewport: Equatable, Sendable {
    /// Device pixels per screen point.
    public var dpr: Double
    /// In screen points.
    public var height: Double
    public var width: Double

    public init(dpr: Double, height: Double, width: Double) {
        self.dpr = dpr
        self.height = height
        self.width = width
    }
}

/// The backing-store size for a view: screen size × pixel ratio, in whole
/// device pixels (web: `sizeCanvas`, which sets the canvas to this size).
public func sizeCanvas(_ viewport: Viewport) -> (width: Int, height: Int) {
    (Int(jsMax(1, jsRound(viewport.width * viewport.dpr))), Int(jsMax(1, jsRound(viewport.height * viewport.dpr))))
}

/// Clear the canvas and leave the context in screen-point space.
public func clearLayer<C: Canvas2D>(_ ctx: C, _ viewport: Viewport) {
    ctx.setTransform(1, 0, 0, 1, 0, 0)
    ctx.clearRect(0, 0, ctx.canvasWidth, ctx.canvasHeight)
    ctx.setTransform(viewport.dpr, 0, 0, viewport.dpr, 0, 0)
}

/// Map board units to device pixels.
public func applyCamera<C: Canvas2D>(_ ctx: C, _ camera: Camera, _ dpr: Double) {
    ctx.setTransform(camera.zoom * dpr, 0, 0, camera.zoom * dpr, camera.x * dpr, camera.y * dpr)
}

/// The board-unit rectangle on screen.
public func visibleRect(_ camera: Camera, _ viewport: Viewport) -> Rect {
    let topLeft = toBoard(camera, Point(x: 0, y: 0))
    let bottomRight = toBoard(camera, Point(x: viewport.width, y: viewport.height))
    return Rect(minX: topLeft.x, minY: topLeft.y, maxX: bottomRight.x, maxY: bottomRight.y)
}

// ── Images ─────────────────────────────────────────────────────────────

/// Whether the picture file with this content hash has been decoded and can
/// be drawn (web: `ImageCache.get`). A picture that is not ready is skipped;
/// the owner repaints when it arrives.
public typealias ImageReady = (String) -> Bool

private func drawImages<C: Canvas2D>(_ ctx: C, _ images: [BoardImage], _ ready: ImageReady, _ view: Rect) {
    for item in images {
        let rect = Rect(minX: item.x, minY: item.y, maxX: item.x + item.width, maxY: item.y + item.height)
        if !rectsOverlap(rect, view) { continue }
        let hash = item.file.hash
        if ready(hash) { ctx.drawImage(hash, item.x, item.y, item.width, item.height) }
    }
}

// ── Layers ─────────────────────────────────────────────────────────────

public struct BoardLayerInput {
    public var board: Board
    public var camera: Camera
    public var grid: Bool
    public var images: ImageReady
    public var viewport: Viewport

    public init(board: Board, camera: Camera, grid: Bool, images: @escaping ImageReady, viewport: Viewport) {
        self.board = board
        self.camera = camera
        self.grid = grid
        self.images = images
        self.viewport = viewport
    }
}

/// The board canvas: background, grid, behind-ink images (back first), fills
/// (largest first), highlighter strokes, then pen strokes; each kind of ink in
/// creation order. Off-screen strokes are skipped.
public func paintBoardLayer<C: Canvas2D>(_ ctx: C, _ input: BoardLayerInput) {
    let board = input.board
    let camera = input.camera
    let viewport = input.viewport
    let background = backgroundOf(board)
    let light = isLightColor(background.color)
    clearLayer(ctx, viewport)
    ctx.fillStyle = background.color
    ctx.fillRect(0, 0, viewport.width, viewport.height)
    if input.grid { drawGrid(ctx, camera, viewport.width, viewport.height, background) }

    let view = visibleRect(camera, viewport)
    applyCamera(ctx, camera, viewport.dpr)
    drawImages(ctx, imagesInLayer(board.images, .behind), input.images, view)

    let visible = board.strokes.filter { rectsOverlap(strokeInkBounds($0), view) }
    let filled = visible.filter(hasFill)
    if !filled.isEmpty {
        filled
            .map { (area: fillArea($0.geometry), stroke: $0) }
            .stableSorted { $0.area > $1.area }
            .forEach { drawFill(ctx, shownStroke($0.stroke, light)) }
    }
    let scale = InkScale(dpr: viewport.dpr, zoom: camera.zoom)
    for stroke in inkPaintOrder(visible) { drawStroke(ctx, shownStroke(stroke, light), scale) }
}

/// An overlay of in-progress strokes (the one being drawn), above all ink:
/// a highlighter stroke shows on top while it is drawn and settles beneath
/// the pen ink when it is committed to the board layer.
public func paintStrokeOverlay<C: Canvas2D>(
    _ ctx: C, _ strokes: [Stroke], _ camera: Camera, _ viewport: Viewport, _ light: Bool = false
) {
    clearLayer(ctx, viewport)
    if strokes.isEmpty { return }
    applyCamera(ctx, camera, viewport.dpr)
    let scale = InkScale(dpr: viewport.dpr, zoom: camera.zoom)
    for stroke in strokes { drawStroke(ctx, shownStroke(stroke, light), scale) }
}

/// Images in front of the ink.
public func paintFrontImages<C: Canvas2D>(_ ctx: C, _ board: Board, _ ready: ImageReady, _ camera: Camera, _ viewport: Viewport) {
    clearLayer(ctx, viewport)
    let front = imagesInLayer(board.images, .front)
    if front.isEmpty { return }
    applyCamera(ctx, camera, viewport.dpr)
    drawImages(ctx, front, ready, visibleRect(camera, viewport))
}
