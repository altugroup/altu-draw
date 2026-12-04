// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CoreGraphics
import Foundation

/// The board's canvas layers, bottom to top (spec §1). Each is painted by the
/// engine into a draw list and executed on its own bitmap, exactly as the web
/// app keeps one `<canvas>` per layer. The text layer (text boxes and LaTeX)
/// sits above `frontImages`; it arrives in phase 6 and is not a draw list.
public enum BoardLayer: Int, CaseIterable, Sendable {
    /// Background, grid, pictures behind the ink, fills, ink.
    case board
    /// Strokes being drawn (this device's and, later, other people's).
    case live
    /// Pictures in front of the ink.
    case frontImages
}

/// What the layers show.
public struct BoardScene {
    public var board: Board
    public var camera: Camera
    public var grid: Bool
    /// In-progress strokes for the live layer.
    public var liveStrokes: [Stroke]
    public var viewport: Viewport

    public init(board: Board, camera: Camera, grid: Bool, liveStrokes: [Stroke] = [], viewport: Viewport) {
        self.board = board
        self.camera = camera
        self.grid = grid
        self.liveStrokes = liveStrokes
        self.viewport = viewport
    }
}

public struct BoardRenderer {
    public let images: ImageStore

    public init(images: ImageStore = ImageStore()) {
        self.images = images
    }

    /// The engine's draw list for one layer.
    public func drawList(_ layer: BoardLayer, _ scene: BoardScene) -> [DrawOp] {
        let size = sizeCanvas(scene.viewport)
        let ctx = RecordingContext(width: Double(size.width), height: Double(size.height))
        switch layer {
        case .board:
            paintBoardLayer(ctx, BoardLayerInput(
                board: scene.board, camera: scene.camera, grid: scene.grid, images: images.isReady, viewport: scene.viewport
            ))
        case .live:
            paintStrokeOverlay(ctx, scene.liveStrokes, scene.camera, scene.viewport, isLightColor(backgroundOf(scene.board).color))
        case .frontImages:
            paintFrontImages(ctx, scene.board, images.isReady, scene.camera, scene.viewport)
        }
        return ctx.ops
    }

    /// One layer as a bitmap of the viewport's size in device pixels.
    public func render(_ layer: BoardLayer, _ scene: BoardScene) -> BitmapSurface? {
        let size = sizeCanvas(scene.viewport)
        guard let surface = BitmapSurface(width: size.width, height: size.height) else { return nil }
        DrawListRenderer(image: images.image).draw(drawList(layer, scene), on: surface)
        return surface
    }

    /// Every canvas layer stacked into one opaque picture (what a screenshot
    /// of the board shows, less the text layer).
    public func renderFlat(_ scene: BoardScene) -> BitmapSurface? {
        guard let flat = render(.board, scene) else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: flat.width, height: flat.height)
        for layer in BoardLayer.allCases where layer != .board {
            if layer == .live && scene.liveStrokes.isEmpty { continue }
            if layer == .frontImages && !scene.board.images.contains(where: { $0.layer == .front }) { continue }
            if let image = render(layer, scene)?.makeImage() { flat.context.draw(image, in: bounds) }
        }
        return flat
    }
}
