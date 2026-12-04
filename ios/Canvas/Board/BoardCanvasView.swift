// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasLatex
import CanvasRender
import UIKit

/// The board surface: one UIKit view that stacks the board's layers
/// (spec §1), turns touches into the engine's pointer events and paints
/// what the engine asks for (`RendererPort`).
///
/// ```
/// previewLayer     brush preview circle (§6.6)
/// overlayLayer     the marquee
/// textLayer        text boxes and LaTeX            CALayer, cached bitmap
/// frontLayer       pictures in front of the ink    CALayer, cached bitmap
/// predictionLayer  where the Pencil is about to be (never stored)
/// liveView         the stroke being drawn          dirty-rectangle repaint
/// ghosts.view      others' strokes in progress     dirty-rectangle repaint (collaboration §6.3)
/// boardLayer       background, grid, pictures behind, fills, ink — cached bitmap
/// ```
///
/// **Input.** Raw `UITouch`es, not gesture recognisers, so palm rejection
/// (§4), Pencil-only (§5) and the two-finger pinch (§2.3) are the engine's
/// own rules — the ones the session vectors check. Every touch becomes a
/// `PointerEvent` (`.pencil` → pen, `.direct` → touch, `.indirectPointer` →
/// mouse) with its coalesced samples and goes to `BoardMount`. Recognisers
/// are only used for what has no touches: trackpad and mouse-wheel scroll,
/// trackpad pinch, hover.
///
/// **Painting.** The committed board is a bitmap painted off the main
/// thread, cached in `boardLayer`. A camera change moves and scales that
/// bitmap at once and asks for a sharp one; a sample of the stroke being
/// drawn never touches it — `LiveInkView` repaints only the rectangle the
/// new segments cover. When a stroke is committed it stays in the live view
/// until the board bitmap that contains it is on screen, so nothing flickers.
///
/// **Text.** Text boxes are a third cached bitmap, painted in the same pass:
/// plain text set with Core Text (`CanvasRender/TextBoxes.swift`), boxes with
/// LaTeX from pictures of the offscreen web view (`LatexCache`). The box
/// being edited is a `UITextView` above the canvas, and the handles are
/// views there too (`BoardSurfaceView`).
final class BoardCanvasView: UIView, RendererPort, UIGestureRecognizerDelegate, UIPencilInteractionDelegate {
    let session: BoardSession
    private var engine: BoardEngine { session.engine }
    private var mount: BoardMount { session.mount }

    // ── Layers ─────────────────────────────────────────────────────────

    private let boardLayer = CALayer()
    private let liveView = LiveInkView()
    /// Others' strokes in progress, beneath this device's own (collaboration §6.3).
    let ghosts: GhostInk
    private let predictionLayer = CAShapeLayer()
    private let frontLayer = CALayer()
    private let textLayer = CALayer()
    private let overlayLayer = CAShapeLayer()
    private let previewLayer = CALayer()

    private var bitmapLayers: [CALayer] { [boardLayer, frontLayer, textLayer] }

    // ── Rendering state ────────────────────────────────────────────────

    private let renderer: BoardRenderer
    private let renderQueue = DispatchQueue(label: "se.altu.draw.render", qos: .userInteractive)
    /// The camera and size the bitmaps on screen were painted for.
    private var painted: (camera: Camera, size: CGSize)?
    private var isRendering = false
    private var needsRender = false
    private var lastSize = CGSize.zero
    /// Rendered LaTeX; made when the first box needs it.
    private(set) lazy var latex: LatexCache = {
        let cache = LatexCache(fontURL: Bundle.main.url(forResource: "HankenGrotesk", withExtension: "ttf") ?? URL(fileURLWithPath: "/"))
        cache.renderer.attach(to: self)
        cache.onChange = { [weak self] in
            self?.syncShownHeights()
            self?.setNeedsRender()
        }
        return cache
    }()
    private var usesLatex = false
    /// What was last told to the engine about each box's shown height.
    private var reported: [String: (box: TextBox, latex: Bool)] = [:]
    private var lastTextState: (editing: String?, latex: Bool) = (nil, true)
    /// The surface's views (the text editor, the handles) follow the board.
    var onSync: () -> Void = {}
    /// A finger rested on an empty part of the board without starting a
    /// stroke or a selection (see `handleHold`): the surface offers Paste.
    var onEmptyHold: (CGPoint) -> Void = { _ in }
    /// A press began on the board, or the held finger moved on.
    var onPress: () -> Void = {}
    /// Where a finger, mouse or Pencil is over the board (nil: it left), for
    /// others' cursors (collaboration §4.3): the point, whether it is a
    /// Pencil, and whether that Pencil hovers.
    var onPointer: (CGPoint?, Bool, Bool) -> Void = { _, _, _ in }
    private var hoveringPencil = false
    private var holdStart = CGPoint.zero
    /// Touches that began on a text box in the Text tool: the box took them.
    private var swallowed: Set<ObjectIdentifier> = []
    /// Finished paints of the board, for the accessibility value and tests.
    private(set) var paintCount = 0
    /// The live stroke as last shown.
    private var shownLive: Stroke?
    /// Committed strokes still shown by the live view, until the board
    /// bitmap that contains them is on screen.
    private var handoff: [Stroke] = []

    // ── Input state ────────────────────────────────────────────────────

    private var pointerIds: [ObjectIdentifier: Int] = [:]
    private var nextFingerId = 10
    private var touchesDown: [Int: PointerKind] = [:]
    private var touchObserver: TouchObserver?
    private var unsubscribe: [() -> Void] = []

    // ── Measurements (docs/DEVELOPMENT.md § iPad performance) ──────────

    private(set) var inputStats = TimingStats()
    private var displayLink: CADisplayLink?
    /// Drives a pan's glide after the finger lifts (spec §2.2.1).
    private var glideLink: CADisplayLink?
    private var lastFrameAt: CFTimeInterval = 0
    private(set) var frames = 0
    private(set) var slowFrames = 0
    private(set) var longestFrame = 0.0

    init(session: BoardSession) {
        self.session = session
        renderer = BoardRenderer(images: session.images)
        ghosts = GhostInk(session: session)
        super.init(frame: .zero)
        backgroundColor = .black
        isOpaque = true
        clipsToBounds = true
        isMultipleTouchEnabled = true

        let quiet: [String: CAAction] = [
            "contents": NSNull(), "transform": NSNull(), "bounds": NSNull(), "position": NSNull(), "path": NSNull(),
            "hidden": NSNull(), "backgroundColor": NSNull(), "borderColor": NSNull(), "cornerRadius": NSNull(), "opacity": NSNull(),
            "lineWidth": NSNull(), "strokeColor": NSNull(),
        ]
        for layer in bitmapLayers {
            layer.anchorPoint = .zero
            layer.contentsGravity = .resize
            layer.magnificationFilter = .linear
            layer.minificationFilter = .linear
        }
        layer.addSublayer(boardLayer)
        addSubview(ghosts.view)
        addSubview(liveView)
        predictionLayer.fillColor = nil
        predictionLayer.lineCap = .round
        predictionLayer.lineJoin = .round
        layer.addSublayer(predictionLayer)
        layer.addSublayer(frontLayer)
        layer.addSublayer(textLayer)
        // The marquee: 1 px dashed, 8% fill (§9.7).
        overlayLayer.fillColor = UIColor(Tokens.Color.selectionBase).withAlphaComponent(0.08).cgColor
        overlayLayer.strokeColor = UIColor(Tokens.Color.selectionBase).cgColor
        overlayLayer.lineWidth = 1
        overlayLayer.lineDashPattern = [3, 3]
        layer.addSublayer(overlayLayer)
        previewLayer.borderWidth = 1
        previewLayer.isHidden = true
        layer.addSublayer(previewLayer)
        for layer in [boardLayer, predictionLayer, frontLayer, textLayer, overlayLayer, previewLayer] { layer.actions = quiet }

        // Scroll (trackpad, mouse wheel): no touches, only scroll events.
        let scroll = UIPanGestureRecognizer(target: self, action: #selector(handleScroll(_:)))
        scroll.allowedScrollTypesMask = .all
        scroll.allowedTouchTypes = []
        scroll.delegate = self
        addGestureRecognizer(scroll)
        // Trackpad pinch. Fingers on the glass pinch through the engine (§2.3).
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handleTrackpadPinch(_:)))
        pinch.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        pinch.delegate = self
        addGestureRecognizer(pinch)
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        hover.delegate = self
        addGestureRecognizer(hover)
        // A resting finger (the touch Paste entry). It only watches: the
        // touches go to the engine as always, and nothing is cancelled.
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(handleHold(_:)))
        hold.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        hold.minimumPressDuration = BoardCanvasView.holdDuration
        hold.allowableMovement = BoardCanvasView.holdSlop
        hold.cancelsTouchesInView = false
        hold.delaysTouchesBegan = false
        hold.delaysTouchesEnded = false
        hold.delegate = self
        addGestureRecognizer(hold)

        let pencil = UIPencilInteraction()
        pencil.delegate = self
        addInteraction(pencil)

        engine.renderer = self
        // Pan momentum: the engine decides, this view gives it display frames.
        mount.reduceMotion = { Motion.reduced(UIAccessibility.isReduceMotionEnabled) }
        mount.onGlide = { [weak self] in self?.startGlideClock() }
        engine.preview.onChange = { [weak self] circle in self?.showPreview(circle) }
        unsubscribe.append(engine.ui.subscribe { [weak self] in
            guard let self else { return }
            let state = self.engine.state
            if state.editingTextId != self.lastTextState.editing || state.latex != self.lastTextState.latex {
                self.lastTextState = (state.editingTextId, state.latex)
                self.syncShownHeights()
                self.setNeedsRender()
            }
            self.updateOverlay()
        })
        unsubscribe.append(engine.subscribeBoard { [weak self] in
            self?.syncShownHeights()
            self?.updateOverlay()
        })
        unsubscribe.append(engine.subscribeShown { [weak self] in self?.updateOverlay() })
        session.onImagesChanged = { [weak self] in self?.setNeedsRender() }
        syncShownHeights()

        registerForTraitChanges([UITraitDisplayScale.self]) { (view: BoardCanvasView, _: UITraitCollection) in view.setNeedsRender() }

        isAccessibilityElement = true
        accessibilityIdentifier = "board-canvas"
        accessibilityLabel = "Board"
        accessibilityTraits = .allowsDirectInteraction
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        unsubscribe.forEach { $0() }
        displayLink?.invalidate()
        glideLink?.invalidate()
    }

    private var dpr: Double { Double(max(1, traitCollection.displayScale)) }
    private var camera: Camera { engine.camera }

    /// Show everything on the board (the golden renders' `fit` view).
    func fitContent() {
        guard let content = contentBounds(engine.board.content), bounds.width > 0, bounds.height > 0 else {
            engine.resetCamera()
            return
        }
        engine.setCamera(fitRect(content, Double(bounds.width), Double(bounds.height), THUMBNAIL_MARGIN, THUMBNAIL_MAX_ZOOM))
    }

    // ── RendererPort ───────────────────────────────────────────────────

    func invalidate(_ layers: Set<RenderLayer>) {
        if layers.contains(.live) { updateLive() }
        if layers.contains(.board) || layers.contains(.front) { setNeedsRender() }
    }

    /// The camera moved: follow with the bitmaps on screen, then sharpen.
    func invalidateAll() {
        followCamera()
        liveView.camera = camera
        liveView.show(liveView.strokes, dirty: nil)
        ghosts.repaint(camera: camera, light: liveView.light)
        predictionLayer.path = nil
        updateOverlay()
        setNeedsRender()
    }

    func paintLiveNow() { updateLive() }

    func resize(_ viewport: Viewport) {
        followCamera()
        setNeedsRender()
    }

    // ── The live stroke ────────────────────────────────────────────────

    private func updateLive() {
        // On light paper, default white ink is shown near-black (spec §13).
        let light = isLightColor(engine.background.color)
        if liveView.light != light {
            liveView.light = light
            liveView.show(liveView.strokes, dirty: nil)
            ghosts.repaint(camera: camera, light: light)
        }
        let next = engine.localLive
        let previous = shownLive
        if next == previous { return }
        shownLive = next
        var dirty = CGRect.null
        if let previous, previous.id != next?.id {
            dirty = dirty.union(liveView.paintBounds(previous))
            // Committed: keep showing it until the board bitmap has it.
            if let committed = engine.board.strokes.last(where: { $0.id == previous.id }) {
                handoff.append(committed)
                dirty = dirty.union(liveView.paintBounds(committed))
            }
        }
        if let next {
            if let previous, previous.id == next.id, case .freehand(let before) = previous.geometry,
               case .freehand(let after) = next.geometry, after.count >= before.count, !before.isEmpty {
                dirty = dirty.union(liveView.growthBounds(next, from: before.count))
            } else {
                if let previous, previous.id == next.id { dirty = dirty.union(liveView.paintBounds(previous)) }
                dirty = dirty.union(liveView.paintBounds(next))
            }
        } else {
            predictionLayer.path = nil
        }
        liveView.show(handoff + (next.map { [$0] } ?? []), dirty: dirty.isNull ? .zero : dirty)
    }

    /// Where the Pencil is about to be: a thin continuation of the live
    /// stroke through the predicted touches. Drawn, never stored.
    private func showPrediction(_ predicted: [UITouch]) {
        guard let live = engine.localLive, case .freehand(let points) = live.geometry, let last = points.last, !predicted.isEmpty else {
            predictionLayer.path = nil
            return
        }
        let path = CGMutablePath()
        let start = toScreen(camera, last)
        path.move(to: CGPoint(x: start.x, y: start.y))
        for touch in predicted { path.addLine(to: touch.preciseLocation(in: self)) }
        predictionLayer.path = path
        predictionLayer.lineWidth = CGFloat(max(1, live.width * camera.zoom))
        let shownColor = shownInk(live.color, isLightColor(engine.background.color))
        predictionLayer.strokeColor = (CSSColor(shownColor) ?? CSSColor(r: 1, g: 1, b: 1)).cgColor
        predictionLayer.opacity = Float(live.opacity)
    }

    // ── Layout ─────────────────────────────────────────────────────────

    override func layoutSubviews() {
        super.layoutSubviews()
        liveView.frame = bounds
        ghosts.view.frame = bounds
        predictionLayer.frame = bounds
        overlayLayer.frame = bounds
        guard bounds.size != lastSize else { return }
        lastSize = bounds.size
        // The engine keeps the middle of the view where it was (§2.1).
        mount.resize(width: Double(bounds.width), height: Double(bounds.height), dpr: dpr)
        liveView.camera = camera
        ghosts.repaint(camera: camera, light: liveView.light)
        followCamera()
        setNeedsRender()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if let observer = touchObserver {
            observer.view?.removeGestureRecognizer(observer)
            touchObserver = nil
        }
        if let window {
            let observer = TouchObserver(session.palmGuard)
            window.addGestureRecognizer(observer)
            touchObserver = observer
            becomeFirstResponder()
        }
        renderIfNeeded()
    }

    // ── Painting the cached layers ─────────────────────────────────────

    /// Paint again soon. Calls made while a paint is running collapse into
    /// one more paint with the latest state.
    func setNeedsRender() {
        needsRender = true
        renderIfNeeded()
    }

    private func renderIfNeeded() {
        guard needsRender, !isRendering, bounds.width > 0, bounds.height > 0, window != nil else { return }
        needsRender = false
        isRendering = true
        let viewport = Viewport(dpr: dpr, height: Double(bounds.height), width: Double(bounds.width))
        let scene = BoardScene(board: engine.board, camera: camera, grid: engine.state.grid, viewport: viewport)
        let size = bounds.size
        let renderer = renderer
        let text = textPass(scene)
        renderQueue.async { [weak self] in
            let boardImage = renderer.render(.board, scene)?.makeImage()
            let hasFront = scene.board.images.contains { $0.layer == .front }
            let frontImage = hasFront ? renderer.render(.frontImages, scene)?.makeImage() : nil
            let textImage = text.render()
            DispatchQueue.main.async {
                guard let self else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.boardLayer.contents = boardImage
                self.frontLayer.contents = frontImage
                self.textLayer.contents = textImage
                self.painted = (scene.camera, size)
                self.paintCount += 1
                self.isRendering = false
                self.followCamera()
                self.finishHandoff(scene.board)
                self.ghosts.boardPainted(scene.board)
                CATransaction.commit()
                self.renderIfNeeded()
            }
        }
    }

    /// The board bitmap now on screen was painted from `board`: strokes it
    /// contains (or that are gone again) leave the live view.
    private func finishHandoff(_ board: Board) {
        guard !handoff.isEmpty else { return }
        let paintedIds = Set(board.strokes.map(\.id))
        let currentIds = Set(engine.board.strokes.map(\.id))
        var dirty = CGRect.null
        handoff.removeAll { stroke in
            let done = paintedIds.contains(stroke.id) || !currentIds.contains(stroke.id)
            if done { dirty = dirty.union(liveView.paintBounds(stroke)) }
            return done
        }
        if !dirty.isNull { liveView.show(handoff + (shownLive.map { [$0] } ?? []), dirty: dirty) }
    }

    /// Place the painted bitmaps where the current camera puts them: a board
    /// point painted at screen p is now at p·s + t, with s = zoom / painted
    /// zoom and t = camera − painted camera · s.
    private func followCamera() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let camera = camera
        for layer in bitmapLayers {
            layer.contentsScale = CGFloat(dpr)
            if let painted {
                let scale = camera.zoom / painted.camera.zoom
                layer.bounds = CGRect(origin: .zero, size: painted.size)
                layer.position = .zero
                layer.setAffineTransform(CGAffineTransform(
                    a: scale, b: 0, c: 0, d: scale, tx: camera.x - painted.camera.x * scale, ty: camera.y - painted.camera.y * scale
                ))
            } else {
                layer.bounds = bounds
                layer.position = .zero
                layer.setAffineTransform(.identity)
            }
        }
        CATransaction.commit()
    }

    // ── Overlays ───────────────────────────────────────────────────────

    private func showPreview(_ circle: PreviewCircle?) {
        guard let circle else {
            previewLayer.isHidden = true
            return
        }
        previewLayer.isHidden = false
        previewLayer.frame = CGRect(x: circle.x, y: circle.y, width: circle.diameter, height: circle.diameter)
        previewLayer.cornerRadius = CGFloat(circle.diameter / 2)
        previewLayer.backgroundColor = (CSSColor(circle.background) ?? .transparent).cgColor
        previewLayer.borderColor = (CSSColor(circle.borderColor) ?? .transparent).cgColor
    }

    /// The marquee (§9.7); the selection frame, its handles and the other
    /// controls are views of the surface, which follows through `onSync`.
    private func updateOverlay() {
        let state = engine.state
        let path = CGMutablePath()
        if let marquee = state.marquee {
            let a = toScreen(camera, Point(x: marquee.minX, y: marquee.minY))
            let b = toScreen(camera, Point(x: marquee.maxX, y: marquee.maxY))
            path.addRect(CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y))
        }
        overlayLayer.path = path.isEmpty ? nil : path
        onSync()
    }

    // ── Text boxes (spec §9.6) ─────────────────────────────────────────

    /// What the text bitmap of one paint shows: made on the main thread,
    /// painted on the render queue.
    struct TextPass {
        var plain: [TextBox] = []
        var pictures: [(image: CGImage, rect: CGRect)] = []
        var camera = Camera(x: 0, y: 0, zoom: 1)
        var dpr = 1.0
        var width = 0
        var height = 0

        func render() -> CGImage? {
            if plain.isEmpty && pictures.isEmpty { return nil }
            guard let surface = BitmapSurface(width: width, height: height) else { return nil }
            TextBoxPainter().draw(plain, camera: camera, dpr: dpr, in: surface.context, height: height) { layoutTextBox($0) }
            for picture in pictures {
                // The bitmap's origin is at the bottom left.
                let rect = picture.rect
                surface.context.draw(picture.image, in: CGRect(x: rect.minX, y: CGFloat(height) - rect.maxY, width: rect.width, height: rect.height))
            }
            return surface.makeImage()
        }
    }

    private func textPass(_ scene: BoardScene) -> TextPass {
        let state = engine.state
        let pixels = sizeCanvas(scene.viewport)
        var pass = TextPass(camera: scene.camera, dpr: scene.viewport.dpr, width: pixels.width, height: pixels.height)
        let k = scene.camera.zoom * scene.viewport.dpr
        let view = CGRect(x: 0, y: 0, width: pixels.width, height: pixels.height)
        // On light paper, default white text is shown near-black (spec §13).
        let light = isLightColor(backgroundOf(scene.board).color)
        for stored in scene.board.texts where stored.id != state.editingTextId && !stored.text.isEmpty {
            var box = stored
            box.color = shownInk(stored.color, light)
            let shown = engine.hitBoard.texts.first { $0.id == box.id } ?? box
            let x = (box.x * scene.camera.zoom + scene.camera.x) * scene.viewport.dpr
            let y = (box.y * scene.camera.zoom + scene.camera.y) * scene.viewport.dpr
            if state.latex && hasLatex(box.text) {
                usesLatex = true
                guard let picture = latex.picture(for: box, scale: k) else { continue }
                // On whole pixels, so a picture made at this scale is not resampled.
                let rect = CGRect(
                    x: (x + Double(picture.rect.minX) * k).rounded(), y: (y + Double(picture.rect.minY) * k).rounded(),
                    width: Double(picture.rect.width) * k, height: Double(picture.rect.height) * k
                )
                if rect.intersects(view) { pass.pictures.append((picture.image, rect)) }
            } else {
                // A margin for what reaches outside the box (a descender, an emoji).
                let rect = CGRect(x: x, y: y, width: shown.width * k, height: shown.height * k).insetBy(dx: -box.fontSize * k, dy: -box.fontSize * k)
                if rect.intersects(view) { pass.plain.append(box) }
            }
        }
        return pass
    }

    /// Tell the engine how tall each box is shown (the web reports every
    /// box's `offsetHeight`): content taller than the stored height — a
    /// rendered formula, a box made narrower — is hit and framed as shown.
    private func syncShownHeights() {
        let state = engine.state
        var seen = Set<String>()
        for box in engine.board.texts where box.id != state.editingTextId {
            seen.insert(box.id)
            let asLatex = state.latex && hasLatex(box.text)
            if asLatex {
                usesLatex = true
                let k = camera.zoom * dpr
                // As the text pass draws it (the colour is part of the picture's key).
                var shownBox = box
                shownBox.color = shownInk(box.color, isLightColor(engine.background.color))
                guard let height = latex.height(for: shownBox, scale: k) else { continue }
                reported[box.id] = (box, true)
                engine.noteShownHeight(box.id, height)
            } else if reported[box.id].map({ $0.box != box || $0.latex }) ?? true {
                reported[box.id] = (box, false)
                engine.noteShownHeight(box.id, max(box.height, layoutTextBox(box).height.rounded()))
            }
        }
        for id in reported.keys where !seen.contains(id) {
            reported[id] = nil
            engine.forgetShownHeight(id)
            if usesLatex { latex.forget(id) }
        }
    }

    /// The text box under a point of the view, topmost first, at the size
    /// it is shown; the box being edited is the editor's.
    func textBox(at point: CGPoint) -> TextBox? {
        let p = toBoard(camera, Point(x: Double(point.x), y: Double(point.y)))
        let editing = engine.state.editingTextId
        return engine.hitBoard.texts.last {
            $0.id != editing && p.x >= $0.x && p.x <= $0.x + $0.width && p.y >= $0.y && p.y <= $0.y + $0.height
        }
    }

    // ── Touches (spec §3–§6) ───────────────────────────────────────────

    private func pointerId(_ touch: UITouch, _ kind: PointerKind) -> Int {
        let key = ObjectIdentifier(touch)
        if let id = pointerIds[key] { return id }
        // One mouse and one Pencil, as in a browser; fingers count up.
        let id: Int
        switch kind {
        case .mouse: id = 1
        case .pen: id = 2
        case .touch:
            id = nextFingerId
            nextFingerId += 1
        }
        pointerIds[key] = id
        return id
    }

    private func pointerEvent(_ touch: UITouch, _ event: UIEvent?, coalesced: Bool = false) -> PointerEvent {
        let kind = session.palmGuard.kind(of: touch)
        let at = touch.preciseLocation(in: self)
        var out = PointerEvent(pointerId: pointerId(touch, kind), kind: kind, position: Point(x: Double(at.x), y: Double(at.y)))
        if let flags = event?.modifierFlags {
            out.altKey = flags.contains(.alternate)
            out.ctrlKey = flags.contains(.control)
            out.metaKey = flags.contains(.command)
            out.shiftKey = flags.contains(.shift)
        }
        let secondary = event?.buttonMask.contains(.secondary) ?? false
        out.button = secondary ? 2 : 0
        out.buttons = touch.phase == .ended || touch.phase == .cancelled ? 0 : (secondary ? 2 : 1)
        out.detail = touch.tapCount
        out.timeStamp = touch.timestamp * 1000
        if coalesced, let samples = event?.coalescedTouches(for: touch), samples.count > 1 {
            out.coalesced = samples.map {
                let p = $0.preciseLocation(in: self)
                return Point(x: Double(p.x), y: Double(p.y))
            }
        }
        return out
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        // A press on the board is a press outside every menu (§14.8).
        session.closeMenus()
        // A touch stops a glide at once, even one the board itself does not get (a text box).
        stopGlideClock()
        onPress()
        // A press on the board stops following (collaboration §7.1).
        MainActor.assumeIsolated { session.teaching.boardPressed(touches.count) }
        if !isFirstResponder { becomeFirstResponder() }
        for touch in touches {
            // The Comment tool places a draft pin where the press lands (§7.6.5).
            if MainActor.assumeIsolated({ session.comments.toolOn }) && !(session.pencilOnly.getSnapshot().enabled && touch.type != .pencil) {
                swallowed.insert(ObjectIdentifier(touch))
                pointerIds[ObjectIdentifier(touch)] = nil
                let at = touch.location(in: self)
                let board = toBoard(engine.camera, Point(x: Double(at.x), y: Double(at.y)))
                MainActor.assumeIsolated { session.comments.draftAt(board) }
                continue
            }
            // The Laser tool takes the touch; the board never sees it (§7.3).
            // While fingers navigate the board, a new one joins them instead.
            if touchesDown.isEmpty,
               MainActor.assumeIsolated({ session.teaching.takesTouch(touch, pencilOnly: session.pencilOnly.getSnapshot().enabled) }) {
                swallowed.insert(ObjectIdentifier(touch))
                pointerIds[ObjectIdentifier(touch)] = nil
                MainActor.assumeIsolated { session.teaching.laserBegan(touch, in: self) }
                continue
            }
            if MainActor.assumeIsolated({ session.teaching.laserOn }) && touch.type != .pencil
                && !session.pencilOnly.getSnapshot().enabled && touchesDown.isEmpty {
                if let first = MainActor.assumeIsolated({ session.teaching.handOffLaserFinger() }) {
                    // A second finger while a finger draws the laser: the trail
                    // ends and both fingers go to the board, which pans and
                    // zooms with two as it does with a drawing tool.
                    swallowed.remove(ObjectIdentifier(first))
                    let down = pointerEvent(first, event)
                    touchesDown[down.pointerId] = down.kind
                    mount.pointerDown(down)
                } else {
                    // A finger while the Pencil points: nothing (a resting hand).
                    swallowed.insert(ObjectIdentifier(touch))
                    pointerIds[ObjectIdentifier(touch)] = nil
                    continue
                }
            }
            let down = pointerEvent(touch, event)
            // In the Text tool a press on a box edits it, and never reaches
            // the board (§9.6). In Pencil-only mode a finger only navigates.
            if !engine.readOnly, engine.state.tool == .text, down.button == 0, !(down.kind == .touch && session.pencilOnly.getSnapshot().enabled),
               let box = textBox(at: touch.preciseLocation(in: self)) {
                swallowed.insert(ObjectIdentifier(touch))
                pointerIds[ObjectIdentifier(touch)] = nil
                engine.ui.set { $0.activeImageId = nil }
                engine.setEditingText(box.id)
                continue
            }
            touchesDown[down.pointerId] = down.kind
            mount.pointerDown(down)
        }
        if let touch = touches.first { onPointer(touch.location(in: self), touch.type == .pencil, false) }
        startFrameClock()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        let started = CACurrentMediaTime()
        for touch in touches where swallowed.contains(ObjectIdentifier(touch)) {
            MainActor.assumeIsolated { session.teaching.laserMoved(touch, in: self, event: event) }
            onPointer(touch.location(in: self), touch.type == .pencil, false)
        }
        for touch in touches where !swallowed.contains(ObjectIdentifier(touch)) {
            let move = pointerEvent(touch, event, coalesced: true)
            mount.pointerMove(move)
            onPointer(touch.location(in: self), touch.type == .pencil, false)
            if let open = mount.input.openPointer, open.pointerId == move.pointerId {
                showPrediction(event?.predictedTouches(for: touch) ?? [])
            }
        }
        inputStats.add(CACurrentMediaTime() - started)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        MainActor.assumeIsolated { session.teaching.boardLifted(touches.count) }
        for touch in touches {
            // The Pencil's tip shows while it touches or hovers; off the glass it is gone.
            onPointer(touch.location(in: self), false, false)
            if swallowed.remove(ObjectIdentifier(touch)) != nil {
                _ = MainActor.assumeIsolated { session.teaching.laserEnded(touch) }
                continue
            }
            let up = pointerEvent(touch, event)
            mount.pointerUp(up)
            // A finger's or a mouse's double-tap (§8.1). The Pencil's is
            // found by the engine from the two dots (§8.2).
            if touch.tapCount == 2 && up.kind != .pen { mount.doubleClick(up.position) }
            forget(touch, up.pointerId)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        MainActor.assumeIsolated { session.teaching.boardLifted(touches.count) }
        for touch in touches {
            if swallowed.remove(ObjectIdentifier(touch)) != nil {
                _ = MainActor.assumeIsolated { session.teaching.laserEnded(touch) }
                continue
            }
            let cancel = pointerEvent(touch, event)
            mount.pointerCancel(cancel)
            forget(touch, cancel.pointerId)
        }
    }

    private func forget(_ touch: UITouch, _ id: Int) {
        pointerIds[ObjectIdentifier(touch)] = nil
        touchesDown[id] = nil
        predictionLayer.path = nil
        if touchesDown.isEmpty { stopFrameClock() }
    }

    // ── Trackpad, mouse wheel, hover (spec §2.4, §6.6) ─────────────────

    private func wheel(_ recognizer: UIGestureRecognizer, dx: Double, dy: Double) {
        let at = recognizer.location(in: self)
        var event = WheelEvent(position: Point(x: Double(at.x), y: Double(at.y)), deltaX: dx, deltaY: dy)
        let flags = recognizer.modifierFlags
        event.altKey = flags.contains(.alternate)
        event.ctrlKey = flags.contains(.control)
        event.metaKey = flags.contains(.command)
        event.shiftKey = flags.contains(.shift)
        mount.wheel(event)
    }

    @objc private func handleScroll(_ recognizer: UIPanGestureRecognizer) {
        guard recognizer.state == .began || recognizer.state == .changed else { return }
        let move = recognizer.translation(in: self)
        recognizer.setTranslation(.zero, in: self)
        // Scrolling moves the content with the fingers; a wheel event's
        // delta is the other way round.
        wheel(recognizer, dx: -Double(move.x), dy: -Double(move.y))
    }

    @objc private func handleTrackpadPinch(_ recognizer: UIPinchGestureRecognizer) {
        guard recognizer.state == .began || recognizer.state == .changed else { return }
        let at = recognizer.location(in: self)
        let factor = Double(recognizer.scale)
        recognizer.scale = 1
        engine.zoomAt(Point(x: Double(at.x), y: Double(at.y)), camera.zoom * factor)
    }

    @objc private func handleHover(_ recognizer: UIHoverGestureRecognizer) {
        let at = recognizer.location(in: self)
        // A hovering Pencil reports its height above the glass; a pointer does not.
        let kind: PointerKind = recognizer.zOffset > 0 ? .pen : .mouse
        var event = PointerEvent(pointerId: kind == .pen ? 2 : 1, kind: kind, position: Point(x: Double(at.x), y: Double(at.y)))
        event.detail = 0
        switch recognizer.state {
        case .began, .changed:
            if touchesDown[event.pointerId] == nil { mount.pointerMove(event) }
            // A hovering Pencil's tip (iPads with Pencil hover), or a pointer.
            if touchesDown.isEmpty { onPointer(at, kind == .pen, kind == .pen) }
            hoveringPencil = kind == .pen
        case .ended, .cancelled:
            // Hover also ends when the tip or the button goes down: that is
            // a press, not the pointer leaving the board.
            if touchesDown.isEmpty {
                mount.pointerLeave(event)
                // A Pencil lifted away (or about to touch) keeps its last point
                // without a tip; a mouse pointer left the board.
                onPointer(hoveringPencil ? at : nil, false, false)
            }
            hoveringPencil = false
        default: break
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }

    // ── A resting finger on empty board: the touch Paste entry ────────

    /// How long a finger rests before Paste is offered, and how far it may
    /// stray meanwhile (points).
    static let holdDuration = 0.5
    static let holdSlop: CGFloat = 10

    /// Whether the one finger now down began a press that drew, selected or
    /// moved nothing — by the engine's own account of the press (§4.1):
    ///
    /// - the canvas did not take the pointer (`CanvasInput.isClaimed` is
    ///   false): a finger in Pencil-only mode, or a tool with nothing to act
    ///   on there, so the finger may only pan; or
    /// - the Select tool took it for a marquee on empty board (no item was
    ///   hit, so the selection is empty) and the marquee has not been dragged
    ///   further than the slop.
    ///
    /// Never a Pencil or a mouse, never with a second finger down, and never
    /// while the Pencil is on the glass or was within the palm guard's
    /// second (§4.5): a resting hand is not a request.
    private var restingFingerIsIdle: Bool {
        guard touchesDown.count == 1, let only = touchesDown.first, only.value == .touch else { return false }
        let id = only.key
        if shouldBlockFinger(PalmGuard.now, session.palmGuard.pencilAlwaysActive ? PalmGuard.now : session.palmGuard.lastPenAt) { return false }
        let state = engine.state
        if state.editingTextId != nil || state.activeImageId != nil { return false }
        if !mount.input.isClaimed(id) { return true }
        // A finger is never quite still: a marquee within the slop is none.
        let reach = Double(BoardCanvasView.holdSlop) / camera.zoom
        let still = state.marquee.map { $0.maxX - $0.minX <= reach && $0.maxY - $0.minY <= reach } ?? true
        return state.tool == .select && state.selection.isEmpty && still && mount.input.openPointer?.pointerId == id
    }

    @objc private func handleHold(_ recognizer: UILongPressGestureRecognizer) {
        let at = recognizer.location(in: self)
        switch recognizer.state {
        case .began:
            holdStart = at
            if restingFingerIsIdle { onEmptyHold(at) }
        case .changed:
            // It was a pan or a marquee after all: take the offer back.
            if hypot(at.x - holdStart.x, at.y - holdStart.y) > BoardCanvasView.holdSlop { onPress() }
        default: break
        }
    }

    // ── Apple Pencil double-tap and squeeze (spec §8.2) ────────────────

    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        session.pencilBarrelAction(UIPencilInteraction.preferredTapAction, hover: nil)
    }

    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        session.pencilBarrelAction(UIPencilInteraction.preferredTapAction, hover: tap.hoverPose?.location)
    }

    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        guard squeeze.phase == .ended else { return }
        session.pencilBarrelAction(UIPencilInteraction.preferredSqueezeAction, hover: squeeze.hoverPose?.location)
    }

    // ── Keyboard (spec §15) ────────────────────────────────────────────

    override var canBecomeFirstResponder: Bool { true }

    /// Undo and redo are key commands, so they are listed when ⌘ is held
    /// down; copy, cut and paste are the system's own (`BoardSurfaceView`
    /// has the actions, so the Edit menu and ⌘C/⌘X/⌘V are one path). Every
    /// other key of spec §15 is read from the key press itself
    /// (`pressesBegan`), which sees the key exactly as the web's keydown
    /// does: "?" and "N" with Shift, Escape, Backspace.
    private static let commandKeys: [UIKeyCommand] = {
        func command(_ input: String, _ flags: UIKeyModifierFlags, _ title: String?) -> UIKeyCommand {
            let command = UIKeyCommand(input: input, modifierFlags: flags, action: #selector(handleKeyCommand(_:)))
            command.wantsPriorityOverSystemBehavior = true
            if let title { command.discoverabilityTitle = title }
            return command
        }
        return [
            command("z", .command, "Undo"), command("z", [.command, .shift], "Redo"), command("y", .command, nil),
            command(UIKeyCommand.inputEscape, [], nil),
        ]
    }()

    /// A read-only board (spec §17.8) has no undo or redo: only Escape.
    override var keyCommands: [UIKeyCommand]? {
        engine.readOnly ? BoardCanvasView.commandKeys.filter { $0.input == UIKeyCommand.inputEscape } : BoardCanvasView.commandKeys
    }

    @objc private func handleKeyCommand(_ command: UIKeyCommand) {
        guard let input = command.input else { return }
        if input == UIKeyCommand.inputEscape {
            press(KeyEvent(key: "Escape"))
            return
        }
        press(KeyEvent(key: input, metaKey: true, shiftKey: command.modifierFlags.contains(.shift)))
    }

    /// The web's `KeyboardEvent` for a hardware key, or nil for a key the
    /// board has no use for.
    private func keyEvent(_ key: UIKey) -> KeyEvent? {
        let flags = key.modifierFlags
        // ⌘ combinations belong to the key commands above.
        if flags.contains(.command) { return nil }
        var name: String
        switch key.keyCode {
        case .keyboardEscape: name = "Escape"
        case .keyboardDeleteOrBackspace: name = "Backspace"
        case .keyboardDeleteForward: name = "Delete"
        default:
            // With Alt or Ctrl the typed character is something else (Alt + L is "¬").
            name = flags.contains(.alternate) || flags.contains(.control) ? key.charactersIgnoringModifiers : key.characters
            if name.count != 1 { return nil }
        }
        return KeyEvent(
            key: name, altKey: flags.contains(.alternate), ctrlKey: flags.contains(.control), metaKey: false,
            shiftKey: flags.contains(.shift)
        )
    }

    /// One key press, as the web's keydown listeners see it. Returns whether
    /// the board used the key. `typing`: the key was pressed in the text box
    /// being edited.
    @discardableResult
    func press(_ event: KeyEvent, typing: Bool = false) -> Bool {
        if event.key == "Escape", session.openMenu != nil {
            // With a menu open, Escape only closes the menu (§14.8).
            session.closeMenus()
            return true
        }
        if (event.metaKey || event.ctrlKey) && !event.altKey && !typing, let surface = superview as? BoardSurfaceView {
            switch event.key.lowercased() {
            case "c":
                surface.copy(nil)
                return true
            case "x":
                surface.cut(nil)
                return true
            case "v":
                surface.paste(nil)
                return true
            default: break
            }
        }
        return mount.keyDown(event, typing: typing)
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        // A key counts as input for keeping the screen awake (spec §17.9).
        ScreenAwake.shared.input()
        var rest: Set<UIPress> = []
        for item in presses {
            if let key = item.key, let event = keyEvent(key), press(event) { continue }
            rest.insert(item)
        }
        if !rest.isEmpty { super.pressesBegan(rest, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        // Releasing Alt ends Alt + wheel brush sizing (§2.4).
        for press in presses {
            if let key = press.key, key.keyCode == .keyboardLeftAlt || key.keyCode == .keyboardRightAlt { mount.keyUp(KeyEvent(key: "Alt")) }
        }
        super.pressesEnded(presses, with: event)
    }

    // ── Pan momentum (spec §2.2.1) ─────────────────────────────────────

    private func startGlideClock() {
        guard glideLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(glideFrame(_:)))
        // Up to the display's full rate (ProMotion), as a scroll view glides.
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        glideLink = link
    }

    private func stopGlideClock() {
        mount.stopGlide()
        glideLink?.invalidate()
        glideLink = nil
    }

    @objc private func glideFrame(_ link: CADisplayLink) {
        // The frame's display time, on the touches' time base (both are CACurrentMediaTime).
        if !mount.glideFrame(at: link.targetTimestamp * 1000) {
            glideLink?.invalidate()
            glideLink = nil
        }
    }

    // ── Frame pacing while a touch is down ─────────────────────────────

    private func startFrameClock() {
        guard displayLink == nil else { return }
        lastFrameAt = 0
        let link = CADisplayLink(target: self, selector: #selector(frame(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopFrameClock() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func frame(_ link: CADisplayLink) {
        defer { lastFrameAt = link.timestamp }
        guard lastFrameAt > 0 else { return }
        let interval = link.timestamp - lastFrameAt
        frames += 1
        longestFrame = max(longestFrame, interval)
        // Late by more than half a refresh: a frame was missed.
        if interval > link.duration * 1.5 { slowFrames += 1 }
    }

    func resetStats() {
        inputStats = TimingStats()
        liveView.resetStats()
        frames = 0
        slowFrames = 0
        longestFrame = 0
    }

    // ── Accessibility (also what the UI tests read) ────────────────────

    /// The board's state as "key value; key value; …". Built when asked
    /// for, so it costs nothing while drawing.
    override var accessibilityValue: String? {
        get {
            let state = engine.state
            let board = engine.board
            let pencil = session.pencilOnly.getSnapshot()
            let history = engine.historyPosition
            var fields: [(String, String)] = [
                ("zoom", formatZoom(camera.zoom)),
                ("x", String(format: "%.1f", camera.x)),
                ("y", String(format: "%.1f", camera.y)),
                ("strokes", "\(board.strokes.count)"),
                ("texts", "\(board.texts.count)"),
                ("images", "\(board.images.count)"),
                ("paints", "\(paintCount)"),
                ("tool", state.tool.rawValue),
                ("brush", state.brush.rawValue),
                ("shape", state.shape.rawValue),
                ("color", state.color),
                ("size", jsNumberString(state.size)),
                ("opacity", jsNumberString(state.opacity)),
                ("canUndo", state.canUndo ? "1" : "0"),
                ("canRedo", state.canRedo ? "1" : "0"),
                ("history", "\(history.index)/\(history.length)"),
                ("grid", state.grid ? "1" : "0"),
                // The board's background (spec §13): colour, pattern, spacing, line opacity, grid, major, margin.
                ("background", { () -> String in
                    let bg = backgroundOf(board)
                    let flags = [bg.grid, bg.major, bg.margin].map { $0 ? "1" : "0" }.joined(separator: ",")
                    return "\(bg.color),\(bg.pattern.rawValue),\(bg.spacing.rawValue),\(jsNumberString(bg.lineOpacity)),\(flags)"
                }()),
                ("latex", state.latex ? "1" : "0"),
                ("hints", state.hints ? "1" : "0"),
                ("selection", "\(state.selection.count)"),
                ("editing", state.editingTextId ?? "none"),
                ("activeImage", state.activeImageId ?? "none"),
                ("stickers", "\(session.stickers.list().count)"),
                ("carryPreview", session.lastCarryPreview.map { String(format: "%.0f,%.0f", $0.x, $0.y) } ?? "none"),
                ("carryFaded", session.lastCarryFaded ? "1" : "0"),
                ("quick", ColourPrefsModel.shared.prefs.quick.joined(separator: ",")),
                ("custom", ColourPrefsModel.shared.prefs.custom.joined(separator: ",")),
                ("colourGap", session.lastColourDrag.gap.map { "\($0)" } ?? "none"),
                ("colourReplace", session.lastColourDrag.replace.map { "\($0)" } ?? "none"),
                ("colourTrash", session.lastColourDrag.trash),
                ("colourPreview", session.lastColourDrag.preview.map { String(format: "%.0f,%.0f", $0.x, $0.y) } ?? "none"),
                ("importing", "\(session.importer.running)"),
                ("latexRenders", usesLatex ? "\(latex.renders)" : "0"),
                ("pencilOnly", pencil.enabled ? "1" : "0"),
                ("penSeen", pencil.penSeen ? "1" : "0"),
                ("userChose", pencil.userChose ? "1" : "0"),
                ("notice", state.notice == nil ? "0" : "1"),
                ("live", engine.localLive == nil ? "0" : "1"),
                ("readOnly", engine.readOnly ? "true" : "false"),
                ("menu", session.openMenu?.rawValue ?? "none"),
                ("saves", "\(session.saveCount)"),
                ("touch", String(format: "%.0f,%.0f", session.palmGuard.lastTouchPoint.x, session.palmGuard.lastTouchPoint.y)),
                ("fills", "\(board.strokes.filter { !($0.fill ?? "").isEmpty }.count)"),
            ]
            if let last = board.strokes.last {
                let box = geometryBounds(last.geometry)
                var points = 0
                if case .freehand(let list) = last.geometry { points = list.count }
                fields += [
                    ("lastKind", last.geometry.kind.rawValue),
                    ("lastBrush", last.brush.rawValue),
                    ("lastColor", last.color),
                    ("lastWidth", jsNumberString(last.width)),
                    ("lastOpacity", jsNumberString(last.opacity)),
                    ("lastPoints", "\(points)"),
                    ("lastBounds", String(format: "%.2f,%.2f,%.2f,%.2f", box.minX, box.minY, box.maxX, box.maxY)),
                ]
            }
            fields += [
                ("perfBatches", "\(inputStats.count)"),
                ("perfInputAvgUs", "\(inputStats.averageMicros)"),
                ("perfInputMaxUs", "\(inputStats.longestMicros)"),
                ("perfDraws", "\(liveView.drawStats.count)"),
                ("perfDrawAvgUs", "\(liveView.drawStats.averageMicros)"),
                ("perfDrawMaxUs", "\(liveView.drawStats.longestMicros)"),
                ("perfFrames", "\(frames)"),
                ("perfSlowFrames", "\(slowFrames)"),
                ("perfFrameMaxMs", String(format: "%.1f", longestFrame * 1000)),
            ]
            return fields.map { "\($0.0) \($0.1)" }.joined(separator: "; ")
        }
        set {}
    }
}

extension UIColor {
    convenience init(_ token: RGBA) {
        self.init(red: token.red, green: token.green, blue: token.blue, alpha: token.alpha)
    }
}
