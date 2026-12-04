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
    private let mathPill = UIButton(type: .custom)
    private let autocompletePill = UIButton(type: .custom)
    private let autocompleteMenu = AutocompleteMenuView()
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

        var mathLook = pillLook
        mathLook.image = UIImage(named: CanvasIcon.sigma.rawValue)?.withRenderingMode(.alwaysTemplate)
            .preparingThumbnail(of: CGSize(width: 13, height: 13))?.withRenderingMode(.alwaysTemplate)
        mathPill.configuration = mathLook
        mathPill.layer.cornerRadius = 13
        mathPill.backgroundColor = blue
        shadow(mathPill, Tokens.Shadow.pill)
        mathPill.accessibilityIdentifier = "math-pill"
        mathPill.accessibilityHint = Strings.current.mathConvertHint
        mathPill.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.session.closeMenus()
            self.session.convertToMath(host: self)
        }, for: .touchUpInside)
        addSubview(mathPill)

        // "Autocomplete" beside them when the selection is one formula (spec §9.7).
        var autocompleteLook = pillLook
        autocompleteLook.image = UIImage(named: CanvasIcon.equal.rawValue)?.withRenderingMode(.alwaysTemplate)
            .preparingThumbnail(of: CGSize(width: 13, height: 13))?.withRenderingMode(.alwaysTemplate)
        autocompletePill.configuration = autocompleteLook
        autocompletePill.layer.cornerRadius = 13
        autocompletePill.backgroundColor = blue
        shadow(autocompletePill, Tokens.Shadow.pill)
        autocompletePill.accessibilityIdentifier = "autocomplete-pill"
        autocompletePill.accessibilityHint = Strings.current.autocompleteHint
        autocompletePill.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.session.closeMenus()
            self.session.autocomplete()
        }, for: .touchUpInside)
        addSubview(autocompletePill)
        autocompleteMenu.onChoose = { [weak self] option in
            guard let self else { return }
            applyAutocomplete(self.engine, option)
        }
        autocompleteMenu.onSizeChange = { [weak self] in self?.sync() }
        addSubview(autocompleteMenu)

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
    /// 4 px below the top of the view, still over the box). The top of the
    /// view is where a press reaches the grip: below the status bar, and
    /// below the toolbar where the grip would be under it (issue #9).
    private func gripFrame(_ rect: CGRect) -> CGRect {
        let toolbar = convert(session.toolbarFrame, from: superview)
        let safeTop = window.map { Double(convert(CGPoint(x: 0, y: $0.safeAreaInsets.top), from: $0).y) } ?? 0
        let clear = gripClearLine(
            left: Double(rect.minX), safeTop: max(0, safeTop),
            toolbar: toolbar.isEmpty ? nil : Rect(minX: toolbar.minX, minY: toolbar.minY, maxX: toolbar.maxX, maxY: toolbar.maxY)
        )
        return CGRect(x: rect.minX, y: gripTop(Double(rect.minY), clear: clear), width: GRIP_WIDTH, height: GRIP_HEIGHT)
    }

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
            imageGrip.frame = gripFrame(rect)
            imageResize.frame = CGRect(x: rect.maxX - 9, y: rect.maxY - 9, width: 18, height: 18)
            show([imageOutline, imageGrip, imageResize], true)
        } else {
            show([imageOutline, imageGrip, imageResize], false)
        }

        // The text box being edited.
        if let box = engine.editingBox() {
            let rect = screenRect(box.x, box.y, box.width, box.height)
            textGrip.frame = gripFrame(rect)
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
                look?.attributedTitle = pillTitle(title)
                pill.configuration = look
                pill.isEnabled = saved == nil
                pill.accessibilityLabel = title
                pill.accessibilityValue = saved == nil ? "" : "saved"
            }
            pill.backgroundColor = UIColor(saved == nil ? Tokens.Color.selectionBase : Tokens.Color.statusSaved)
            let size = pill.sizeThatFits(CGSize(width: 400, height: 26))
            // "Convert to math" beside it when the selection is only ink (spec §9.7).
            let mathable = !engine.readOnly && convertibleStrokes(board, state.selection) != nil
            var mathWidth: CGFloat = 0
            if mathable {
                let converting = state.mathConvert?.key == selectionKey(state.selection) ? state.mathConvert : nil
                let title = mathPillTitle(converting)
                if mathPill.configuration?.title != title {
                    var look = mathPill.configuration
                    look?.attributedTitle = pillTitle(title)
                    mathPill.configuration = look
                    mathPill.accessibilityLabel = title
                }
                mathPill.isEnabled = state.mathConvert == nil
                mathWidth = mathPill.sizeThatFits(CGSize(width: 400, height: 26)).width
            }
            let key = selectionKey(state.selection)
            let completable = !engine.readOnly && autocompletableBox(board, state.selection) != nil
            let offer = state.mathAutocomplete?.key == key ? state.mathAutocomplete : nil
            var autocompleteWidth: CGFloat = 0
            if completable {
                let title = offer != nil && offer?.options == nil ? Strings.current.autocompleteCalculating : Strings.current.autocomplete
                if autocompletePill.configuration?.title != title {
                    var look = autocompletePill.configuration
                    look?.attributedTitle = pillTitle(title)
                    autocompletePill.configuration = look
                    autocompletePill.accessibilityLabel = title
                }
                autocompletePill.isEnabled = !(offer != nil && offer?.options == nil)
                autocompletePill.accessibilityValue = offer?.options != nil ? "expanded" : ""
                autocompleteWidth = autocompletePill.sizeThatFits(CGSize(width: 400, height: 26)).width
            }
            // Side by side, 6 px apart, centred over the frame, their bottoms 8 px above it.
            let total = size.width + (mathable ? 6 + mathWidth : 0) + (completable ? 6 + autocompleteWidth : 0)
            let left = rect.midX - total / 2
            pill.frame = CGRect(x: left, y: rect.minY - 8 - 26, width: size.width, height: 26)
            mathPill.frame = CGRect(x: left + size.width + 6, y: rect.minY - 8 - 26, width: mathWidth, height: 26)
            autocompletePill.frame = CGRect(
                x: left + size.width + 6 + (mathable ? mathWidth + 6 : 0), y: rect.minY - 8 - 26, width: autocompleteWidth, height: 26
            )
            show([frameView, pill] + Array(selectionCorners.values), true)
            show([mathPill], mathable)
            show([autocompletePill], completable)
            // The results: centred 8 px under the frame.
            if let options = offer?.options {
                autocompleteMenu.show(options, renderer: canvas?.latex.renderer)
                let menuSize = autocompleteMenu.preferredSize
                autocompleteMenu.frame = CGRect(x: rect.midX - menuSize.width / 2, y: rect.maxY + 8, width: menuSize.width, height: menuSize.height)
                show([autocompleteMenu], true)
            } else {
                show([autocompleteMenu], false)
            }
        } else {
            show([frameView, pill, mathPill, autocompletePill, autocompleteMenu] + Array(selectionCorners.values), false)
        }
        // Results offered for another selection are closed.
        if let offer = state.mathAutocomplete, frame == nil || offer.key != selectionKey(state.selection) {
            DispatchQueue.main.async { [weak self] in
                guard let self, let current = self.engine.state.mathAutocomplete, current.key == offer.key,
                      current.key != selectionKey(self.engine.state.selection) || self.engine.state.tool != .select
                else { return }
                closeAutocomplete(self.engine)
            }
        }
    }

    /// A pill's caption: 0.72 rem, bold.
    private func pillTitle(_ title: String) -> AttributedString {
        var text = AttributedString(title)
        text.font = UIFont(name: Tokens.Font.family, size: 0.72 * 16).map { UIFont(descriptor: $0.fontDescriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: UIFont.Weight.bold]]), size: 0.72 * 16) }
            ?? .systemFont(ofSize: 0.72 * 16, weight: .bold)
        return text
    }

    /// The Convert to math pill's caption: idle, downloading the model, or reading.
    private func mathPillTitle(_ state: MathConvertState?) -> String {
        guard let state else { return Strings.current.mathConvert }
        if state.phase == .loading { return Strings.current.mathLoading(Int((state.progress * 100).rounded())) }
        return Strings.current.mathReading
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
