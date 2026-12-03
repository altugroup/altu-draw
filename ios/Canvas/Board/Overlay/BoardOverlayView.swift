// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import UIKit

/// What a drag on a handle does (web: the handlers of `beginHandleDrag`).
struct HandleDrag {
    var move: (CGPoint) -> Void = { _ in }
    var end: () -> Void = {}
    var cancel: () -> Void = {}
}

/// A handle: the selection frame and its corners, a text box's grip and
/// corners, an image's grip and resize square. The twin of
/// web/src/app/_components/board/handleDrag.ts.
///
/// The handle takes the press itself, so it never draws or pans (spec
/// §3.5). Only the touch that pressed it moves it (§4.2); a cancelled touch
/// reverts (§18.6). In Pencil-only mode a finger never edits: it is handed
/// to the board, to pan. So is a secondary mouse button.
final class HandleView: UIView {
    weak var canvas: BoardCanvasView?
    /// The press at this point of the canvas, `tapCount` deep: the drag it
    /// starts, or nil when the press did something itself.
    var begin: (CGPoint, Int, PointerKind) -> HandleDrag? = { _, _, _ in nil }
    /// The press ended where it began (a tap).
    var onTap: (CGPoint) -> Void = { _ in }

    private var active: UITouch?
    private var drag: HandleDrag?
    private var moved = false
    private var passed: Set<UITouch> = []

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let canvas else { return }
        for touch in touches {
            let kind = canvas.session.palmGuard.kind(of: touch)
            let secondary = kind == .mouse && (event?.buttonMask.contains(.secondary) ?? false)
            let fingerOnly = kind == .touch && canvas.session.pencilOnly.getSnapshot().enabled
            if secondary || fingerOnly {
                // Not for a handle: the board gets it, as if the handle were not there.
                passed.insert(touch)
                canvas.touchesBegan([touch], with: event)
                continue
            }
            if active != nil { continue }
            canvas.session.closeMenus()
            active = touch
            moved = false
            drag = begin(touch.preciseLocation(in: canvas), touch.tapCount, kind)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let canvas else { return }
        for touch in touches {
            if passed.contains(touch) {
                canvas.touchesMoved([touch], with: event)
            } else if touch === active {
                moved = true
                drag?.move(touch.preciseLocation(in: canvas))
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        finish(touches, event, cancelled: false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        finish(touches, event, cancelled: true)
    }

    private func finish(_ touches: Set<UITouch>, _ event: UIEvent?, cancelled: Bool) {
        guard let canvas else { return }
        for touch in touches {
            if passed.remove(touch) != nil {
                if cancelled { canvas.touchesCancelled([touch], with: event) } else { canvas.touchesEnded([touch], with: event) }
            } else if touch === active {
                active = nil
                let ended = drag
                drag = nil
                if cancelled { ended?.cancel() } else { ended?.end() }
                if !cancelled && !moved && ended != nil { onTap(touch.preciseLocation(in: canvas)) }
            }
        }
    }

    /// The board changed under the drag in a way that ends it (the handle
    /// went away).
    func abandon() {
        guard active != nil else { return }
        active = nil
        let ended = drag
        drag = nil
        ended?.cancel()
    }
}

/// Screen-space controls over the board (spec §1 layer 7, §9.6, §9.7,
/// §10.5): the selection frame with its corners and sticker pill, the edited
/// text box's grip and corners, and the active image's outline, grip and
/// resize handle. They keep a constant size on screen. The twin of
/// web/src/app/_components/board/overlay/BoardOverlay.tsx (the marquee is
/// the canvas's own layer).
final class BoardOverlayView: UIView {
    private let session: BoardSession
    private weak var canvas: BoardCanvasView?
    private var engine: BoardEngine { session.engine }

    private let frameView = HandleView()
    private var selectionCorners: [Corner: HandleView] = [:]
    private let pill = UIButton(type: .custom)
    private let textGrip = HandleView()
    private var textCorners: [Corner: HandleView] = [:]
    private let imageOutline = UIView()
    private let imageGrip = HandleView()
    private let imageResize = HandleView()
    /// The frame was tapped: the Edit menu opens there.
    var onFrameTap: (CGPoint) -> Void = { _ in }

    static let minImageWidthPx = 36.0
    private static let corners: [Corner] = [.nw, .ne, .se, .sw]

    init(session: BoardSession, canvas: BoardCanvasView) {
        self.session = session
        self.canvas = canvas
        super.init(frame: .zero)
        backgroundColor = .clear
        clipsToBounds = true
        let blue = UIColor(Tokens.Color.selectionBase)

        // Image controls first, then text, then the selection: the web's order.
        imageOutline.isUserInteractionEnabled = false
        imageOutline.layer.borderWidth = 1.5
        imageOutline.layer.borderColor = UIColor(Tokens.Color.selectionImage).cgColor
        imageOutline.accessibilityIdentifier = "image-outline"
        addSubview(imageOutline)
        styleGrip(imageGrip, fill: UIColor(Tokens.Color.accentBase), shadow: Tokens.Shadow.grip, label: "Move image", identifier: "image-grip")
        imageGrip.layer.borderWidth = 1
        imageGrip.layer.borderColor = UIColor(Tokens.Color.selectionImage).cgColor
        imageResize.backgroundColor = UIColor(Tokens.Color.white)
        imageResize.layer.borderWidth = 1.5
        imageResize.layer.borderColor = UIColor(Tokens.Color.selectionImage).cgColor
        imageResize.layer.cornerRadius = Tokens.Radius.xs
        name(imageResize, "Resize image", "image-resize")
        addSubview(imageResize)

        styleGrip(textGrip, fill: blue, shadow: Tokens.Shadow.textGrip, label: "Move box", identifier: "text-grip")
        for corner in Self.corners {
            let handle = cornerHandle(radius: 0)
            name(handle, "Resize box, \(corner.rawValue)", "text-corner-\(corner.rawValue)")
            textCorners[corner] = handle
        }

        frameView.backgroundColor = blue.withAlphaComponent(0.06)
        frameView.layer.borderWidth = 1.5
        frameView.layer.borderColor = blue.cgColor
        name(frameView, "Selection", "selection-frame")
        addSubview(frameView)
        for corner in Self.corners {
            let handle = cornerHandle(radius: Tokens.Radius.xs)
            name(handle, "Resize selection, \(corner.rawValue)", "selection-corner-\(corner.rawValue)")
            selectionCorners[corner] = handle
        }
        var pillLook = UIButton.Configuration.plain()
        pillLook.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 11, bottom: 0, trailing: 11)
        pillLook.imagePadding = 5
        pillLook.image = UIImage(named: CanvasIcon.sticker.rawValue)?.withRenderingMode(.alwaysTemplate)
            .preparingThumbnail(of: CGSize(width: 13, height: 13))?.withRenderingMode(.alwaysTemplate)
        pillLook.baseForegroundColor = UIColor(Tokens.Color.white)
        pill.configuration = pillLook
        pill.layer.cornerRadius = 13
        shadow(pill, Tokens.Shadow.pill)
        pill.accessibilityIdentifier = "sticker-pill"
        pill.accessibilityHint = "Save as a sticker you can place on any board"
        pill.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.session.closeMenus()
            self.session.saveSelectionAsSticker()
        }, for: .touchUpInside)
        addSubview(pill)

        wire()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Only the controls take presses; everything else falls through to the board.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }

    private func name(_ view: UIView, _ label: String, _ identifier: String) {
        view.isAccessibilityElement = true
        view.accessibilityLabel = label
        view.accessibilityIdentifier = identifier
        view.accessibilityTraits = .allowsDirectInteraction
        (view as? HandleView)?.canvas = canvas
    }

    private func shadow(_ view: UIView, _ token: ShadowToken) {
        view.layer.shadowColor = UIColor(token.color).withAlphaComponent(1).cgColor
        view.layer.shadowOpacity = Float(token.color.alpha)
        view.layer.shadowRadius = token.blur / 2
        view.layer.shadowOffset = CGSize(width: token.x, height: token.y)
    }

    /// A grip: 36 × 22, fully rounded, with the grip icon (15 px) in white.
    private func styleGrip(_ grip: HandleView, fill: UIColor, shadow token: ShadowToken, label: String, identifier: String) {
        grip.backgroundColor = fill
        grip.layer.cornerRadius = 11
        shadow(grip, token)
        let icon = UIImageView(image: UIImage(named: CanvasIcon.gripHorizontal.rawValue)?.withRenderingMode(.alwaysTemplate))
        icon.tintColor = UIColor(Tokens.Color.white)
        icon.frame = CGRect(x: (36 - 15) / 2, y: (22 - 15) / 2, width: 15, height: 15)
        grip.addSubview(icon)
        name(grip, label, identifier)
        addSubview(grip)
    }

    /// A corner handle: 12 px visible, with a 10 px invisible margin to hit.
    private func cornerHandle(radius: Double) -> HandleView {
        let handle = HandleView()
        handle.bounds = CGRect(x: 0, y: 0, width: 32, height: 32)
        let square = UIView(frame: CGRect(x: 10, y: 10, width: 12, height: 12))
        square.isUserInteractionEnabled = false
        square.backgroundColor = UIColor(Tokens.Color.white)
        square.layer.borderWidth = 1.5
        square.layer.borderColor = UIColor(Tokens.Color.selectionBase).cgColor
        square.layer.cornerRadius = radius
        handle.addSubview(square)
        addSubview(handle)
        return handle
    }

    // ── Where everything is ────────────────────────────────────────────

    private func screenRect(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> CGRect {
        guard let canvas else { return .zero }
        let camera = engine.camera
        let a = toScreen(camera, Point(x: x, y: y))
        let b = toScreen(camera, Point(x: x + width, y: y + height))
        return canvas.convert(CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y), to: self)
    }

    /// Where a corner handle's centre goes: 7 px outside the corner.
    private func cornerCentre(_ corner: Corner, _ rect: CGRect) -> CGPoint {
        let west = corner == .nw || corner == .sw
        let north = corner == .nw || corner == .ne
        return CGPoint(x: west ? rect.minX - 7 : rect.maxX + 7, y: north ? rect.minY - 7 : rect.maxY + 7)
    }

    /// A grip sits 28 px above the top-left corner, or 4 px inside the box
    /// when its top edge is near the top of the view (or above it: then
    /// 4 px below the top of the view, still over the box).
    private func gripTop(_ top: CGFloat) -> CGFloat { top < 26 ? max(top, 0) + 4 : top - 28 }

    /// The selection's frame, in board units, as the frame view shows it.
    private var frame_: Rect?

    func sync() {
        let state = engine.state
        let board = engine.board

        // The active image.
        if let image = state.activeImageId.flatMap({ id in board.images.first { $0.id == id } }) {
            let rect = screenRect(image.x, image.y, image.width, image.height)
            // An outline 1.5 px wide, 2 px off the picture.
            imageOutline.frame = rect.insetBy(dx: -3.5, dy: -3.5)
            imageGrip.frame = CGRect(x: rect.minX, y: gripTop(rect.minY), width: 36, height: 22)
            imageResize.frame = CGRect(x: rect.maxX - 9, y: rect.maxY - 9, width: 18, height: 18)
            show([imageOutline, imageGrip, imageResize], true)
        } else {
            show([imageOutline, imageGrip, imageResize], false)
        }

        // The text box being edited.
        if let box = engine.editingBox() {
            let rect = screenRect(box.x, box.y, box.width, box.height)
            textGrip.frame = CGRect(x: rect.minX, y: gripTop(rect.minY), width: 36, height: 22)
            for (corner, handle) in textCorners { handle.center = cornerCentre(corner, rect) }
            show([textGrip] + Array(textCorners.values), true)
        } else {
            show([textGrip] + Array(textCorners.values), false)
        }

        // The selection: the frame covers text boxes at the size they are shown.
        let frame = state.tool == .select ? selectionBounds(engine.hitBoard, state.selection) : nil
        frame_ = frame
        if let frame {
            let rect = screenRect(frame.minX, frame.minY, frame.maxX - frame.minX, frame.maxY - frame.minY)
            frameView.frame = rect
            for (corner, handle) in selectionCorners { handle.center = cornerCentre(corner, rect) }
            let saved = state.savedSticker.flatMap { $0.key == selectionKey(state.selection) ? $0.number : nil }
            let title = saved.map { "Saved as sticker \($0)" } ?? "Save as sticker"
            if pill.configuration?.title != title || pill.isEnabled != (saved == nil) {
                var look = pill.configuration
                var text = AttributedString(title)
                text.font = UIFont(name: Tokens.Font.family, size: 0.72 * 16).map { UIFont(descriptor: $0.fontDescriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: UIFont.Weight.bold]]), size: 0.72 * 16) }
                    ?? .systemFont(ofSize: 0.72 * 16, weight: .bold)
                look?.attributedTitle = text
                pill.configuration = look
                pill.isEnabled = saved == nil
                pill.accessibilityLabel = title
                pill.accessibilityValue = saved == nil ? "" : "saved"
            }
            pill.backgroundColor = UIColor(saved == nil ? Tokens.Color.selectionBase : Tokens.Color.statusSaved)
            let size = pill.sizeThatFits(CGSize(width: 400, height: 26))
            // Centred over the frame, its bottom 8 px above it.
            pill.frame = CGRect(x: rect.midX - size.width / 2, y: rect.minY - 8 - 26, width: size.width, height: 26)
            show([frameView, pill] + Array(selectionCorners.values), true)
        } else {
            show([frameView, pill] + Array(selectionCorners.values), false)
        }
    }

    private func show(_ views: [UIView], _ visible: Bool) {
        for view in views where view.isHidden == visible {
            view.isHidden = !visible
            if !visible { (view as? HandleView)?.abandon() }
        }
    }

    // ── What the handles do ────────────────────────────────────────────

    private func wire() {
        // The selection frame: drag to move. It covers what its first tap
        // selected, so a double-tap on a text box or image lands here (spec
        // §8.1): open it — never for a pen, nor a finger in Pencil-only mode
        // (which never gets here).
        frameView.begin = { [weak self] start, taps, kind in
            guard let self else { return nil }
            let engine = self.engine
            if taps >= 2, kind != .pen, activateAt(engine, toBoard(engine.camera, Point(x: Double(start.x), y: Double(start.y))), nil) { return nil }
            let ids = engine.state.selection
            var edit: LiveEdit?
            return HandleDrag(
                move: { point in
                    let live = edit ?? LiveEdit(engine, ids)
                    edit = live
                    let zoom = engine.camera.zoom
                    live.update(moveItems(live.start, ids, Double(point.x - start.x) / zoom, Double(point.y - start.y) / zoom))
                },
                end: { edit?.finish() }, cancel: { edit?.cancel() }
            )
        }
        frameView.onTap = { [weak self] point in self?.onFrameTap(point) }

        for (corner, handle) in selectionCorners {
            handle.begin = { [weak self] _, _, _ in
                guard let self, let frame = self.frame_ else { return nil }
                let engine = self.engine
                let ids = engine.state.selection
                let west = corner == .nw || corner == .sw
                let north = corner == .nw || corner == .ne
                let dragged = Point(x: west ? frame.minX : frame.maxX, y: north ? frame.minY : frame.maxY)
                let fixed = Point(x: west ? frame.maxX : frame.minX, y: north ? frame.maxY : frame.minY)
                var edit: LiveEdit?
                return HandleDrag(
                    move: { point in
                        let live = edit ?? LiveEdit(engine, ids)
                        edit = live
                        let camera = engine.camera
                        let pointer = toBoard(camera, Point(x: Double(point.x), y: Double(point.y)))
                        let factor = cornerScale(fixed, dragged, pointer, frame, MIN_SELECTION_SIDE_PX / camera.zoom)
                        live.update(scaleItems(live.start, ids, fixed, factor))
                    },
                    end: { edit?.finish() }, cancel: { edit?.cancel() }
                )
            }
        }

        // The edited text box: the grip moves it, a corner resizes it.
        func textDrag(_ next: @escaping (TextBox, Double, Double) -> TextBox) -> (CGPoint, Int, PointerKind) -> HandleDrag? {
            { [weak self] start, _, _ in
                guard let self, let id = self.engine.state.editingTextId else { return nil }
                let engine = self.engine
                var edit: LiveEdit?
                var first: TextBox?
                return HandleDrag(
                    move: { point in
                        let live = edit ?? LiveEdit(engine, [id])
                        edit = live
                        first = first ?? live.start.texts.first { $0.id == id }
                        guard let first else { return }
                        let zoom = engine.camera.zoom
                        live.update(replaceText(live.start, next(first, Double(point.x - start.x) / zoom, Double(point.y - start.y) / zoom)))
                    },
                    end: { edit?.finish() }, cancel: { edit?.cancel() }
                )
            }
        }
        textGrip.begin = textDrag { box, dx, dy in
            var moved = box
            moved.x += dx
            moved.y += dy
            return moved
        }
        for (corner, handle) in textCorners {
            handle.begin = textDrag { [weak self] box, dx, dy in
                let zoom = self?.engine.camera.zoom ?? 1
                return resizeBox(box, corner, dx, dy, MIN_BOX_PX.width / zoom, MIN_BOX_PX.height / zoom)
            }
        }

        // The active image: the grip moves it; the square resizes it,
        // following the horizontal drag only, keeping the aspect ratio and
        // the top-left corner.
        func imageDrag(_ next: @escaping (BoardImage, Double, Double) -> BoardImage) -> (CGPoint, Int, PointerKind) -> HandleDrag? {
            { [weak self] start, _, _ in
                guard let self, let id = self.engine.state.activeImageId else { return nil }
                let engine = self.engine
                var edit: LiveEdit?
                var first: BoardImage?
                return HandleDrag(
                    move: { point in
                        let live = edit ?? LiveEdit(engine, [id])
                        edit = live
                        first = first ?? live.start.images.first { $0.id == id }
                        guard let first else { return }
                        let zoom = engine.camera.zoom
                        let moved = next(first, Double(point.x - start.x) / zoom, Double(point.y - start.y) / zoom)
                        var board = live.start
                        board.images = board.images.map { $0.id == moved.id ? moved : $0 }
                        live.update(board)
                    },
                    end: { edit?.finish() }, cancel: { edit?.cancel() }
                )
            }
        }
        imageGrip.begin = imageDrag { image, dx, dy in
            var moved = image
            moved.x += dx
            moved.y += dy
            return moved
        }
        imageResize.begin = imageDrag { [weak self] image, dx, _ in
            let zoom = self?.engine.camera.zoom ?? 1
            var sized = image
            sized.width = max(Self.minImageWidthPx / zoom, image.width + dx)
            sized.height = sized.width * image.height / image.width
            return sized
        }
    }
}
