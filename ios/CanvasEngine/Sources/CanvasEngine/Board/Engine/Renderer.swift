// SPDX-License-Identifier: AGPL-3.0-or-later

/// What the engine tells whatever paints the board. The web's `Renderer`
/// (web/src/app/_lib/board/engine/renderer.ts) owns canvases and a frame
/// loop; on the iPad the UIKit view does, and implements this.

public enum RenderLayer: Hashable, Sendable {
    /// Background, grid, pictures behind the ink, fills, ink.
    case board
    /// Pictures in front of the ink.
    case front
    /// This device's stroke in progress.
    case live
}

public protocol RendererPort: AnyObject {
    /// The content of these layers changed: paint them again soon.
    func invalidate(_ layers: Set<RenderLayer>)
    /// The camera changed: everything moves.
    func invalidateAll()
    /// The stroke in progress changed: paint it now, not next frame.
    func paintLiveNow()
    func resize(_ viewport: Viewport)
}

/// Paints nothing (tests, and an engine not on screen).
public final class NoRenderer: RendererPort {
    public init() {}
    public func invalidate(_ layers: Set<RenderLayer>) {}
    public func invalidateAll() {}
    public func paintLiveNow() {}
    public func resize(_ viewport: Viewport) {}
}
