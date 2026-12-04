// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasRender
import UIKit
import UniformTypeIdentifiers

/// The board with what sits over it (spec §1 layers 6–7): the canvas, the
/// text box being edited, and the handles. It is also where the system
/// meets the board: the pasteboard (copy, cut, paste and the Edit menu,
/// §9.8), drags from other apps (§10.1), the pickers, and the on-screen
/// keyboard.
///
/// The canvas is one accessibility element (its value is the board's
/// state); the editor and the handles are its siblings here, so they are
/// elements of their own.
final class BoardSurfaceView: UIView, UIDropInteractionDelegate, UIEditMenuInteractionDelegate {
    let session: BoardSession
    let canvas: BoardCanvasView
    private let editorHost = PassThroughView()
    private let overlay: BoardOverlayView
    /// Other people's cursors, views and the boxes they type in (collaboration §6).
    private let presence: PresenceOverlayView
    private(set) lazy var editor = TextEditor(session: session, host: editorHost, canvas: canvas)
    private lazy var pickers = ImportPickers { [weak self] files in self?.session.importer.importFiles(files, .paste) }
    private lazy var editMenu = UIEditMenuInteraction(delegate: self)
    private let keyboardProbe = UIView()
    private var keyboardTop: CGFloat?
    /// Where the finger rested when Paste was offered, in board units: the
    /// menu's Paste places content there.
    private var pasteAt: Point?
    private var lastEditing: (id: String, height: Double)?
    private var engine: BoardEngine { session.engine }

    /// The pasteboard type of copied board content: the content in the
    /// binary board format (`packContent`) after its width and height.
    static let selectionType = "se.altu.draw.selection"

    init(session: BoardSession) {
        self.session = session
        canvas = BoardCanvasView(session: session)
        overlay = BoardOverlayView(session: session, canvas: canvas)
        presence = PresenceOverlayView(session: session)
        super.init(frame: .zero)
        backgroundColor = .black
        addSubview(canvas)
        addSubview(presence)
        addSubview(editorHost)
        addSubview(overlay)
        addInteraction(UIDropInteraction(delegate: self))
        addInteraction(editMenu)
        editor.onPasteFiles = { [weak self] in self?.pasteFiles() ?? false }
        canvas.onSync = { [weak self] in self?.sync() }
        session.onToolbarFrame = { [weak self] in self?.sync() }
        overlay.onFrameTap = { [weak self] point in self?.showEditMenu(at: point) }
        canvas.onEmptyHold = { [weak self] point in self?.offerPaste(at: point) }
        canvas.onPress = { [weak self] in self?.withdrawPaste() }
        canvas.onPointer = { [weak session] at, pencil, hovering in session?.pointer(at, pencil: pencil, hovering: hovering) }
        session.presentPhotos = { [weak self] in self?.present { $0.presentPhotos(from: $1) } }
        session.presentFiles = { [weak self] in self?.present { $0.presentFiles(from: $1) } }
        // Where the on-screen keyboard is: the system's own guide. (The
        // keyboard notifications are not used: when the shortcut bar comes
        // first and the keys after it, their last word can be "off screen"
        // with the keyboard up.) A view tied to the guide makes this view
        // lay out again whenever the keyboard moves.
        keyboardLayoutGuide.usesBottomSafeArea = false
        keyboardProbe.isHidden = true
        keyboardProbe.isUserInteractionEnabled = false
        keyboardProbe.translatesAutoresizingMaskIntoConstraints = false
        addSubview(keyboardProbe)
        NSLayoutConstraint.activate([
            keyboardProbe.topAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor),
            keyboardProbe.bottomAnchor.constraint(equalTo: bottomAnchor),
            keyboardProbe.leadingAnchor.constraint(equalTo: leadingAnchor),
            keyboardProbe.widthAnchor.constraint(equalToConstant: 1),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        canvas.frame = bounds
        presence.frame = bounds
        editorHost.frame = bounds
        overlay.frame = bounds
        let top = keyboardLayoutGuide.layoutFrame.minY
        let shown: CGFloat? = top < bounds.maxY - 1 ? top : nil
        if shown != keyboardTop {
            keyboardTop = shown
            revealEditor()
        }
        sync()
    }

    /// Whether keys are being typed into a text box.
    var isTyping: Bool { editor.isTyping }

    private func sync() {
        editor.sync()
        overlay.sync()
        session.pushView()
        // A box that starts being edited, or grows, stays above the keyboard.
        let now = engine.editingBox().map { (id: $0.id, height: $0.height) }
        if let now, lastEditing.map({ $0.id != now.id || $0.height != now.height }) ?? true {
            lastEditing = now
            revealEditor()
        } else if now == nil {
            lastEditing = nil
        }
    }

    // ── The on-screen keyboard ─────────────────────────────────────────

    /// Pan the board so the keyboard does not cover the box being edited.
    private func revealEditor() {
        guard let keyboardTop, let view = editor.view else { return }
        let bottom = view.frame.maxY + 16
        if bottom <= keyboardTop { return }
        // Not further than keeps the box's top in view.
        let shift = min(bottom - keyboardTop, max(0, view.frame.minY - 60))
        if shift <= 0 { return }
        var camera = engine.camera
        camera.y -= Double(shift)
        engine.setCamera(camera)
    }

    // ── Copy, cut, paste (spec §9.8) and the Edit menu ─────────────────

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        let state = engine.state
        let selected = state.tool == .select && !state.selection.isEmpty
        // A read-only board (spec §17.8): nothing is cut, deleted or pasted.
        if engine.readOnly, action == #selector(cut(_:)) || action == #selector(delete(_:)) || action == #selector(paste(_:)) { return false }
        switch action {
        case #selector(copy(_:)), #selector(cut(_:)): return selected
        case #selector(delete(_:)): return selected || state.activeImageId != nil
        case #selector(paste(_:)):
            let board = UIPasteboard.general
            return Self.pasteboardHasContent || board.hasStrings || board.itemProviders.contains(where: ImportSources.isFile)
        default: return super.canPerformAction(action, withSender: sender)
        }
    }

    override func copy(_ sender: Any?) { copySelection(cut: false) }
    override func cut(_ sender: Any?) { copySelection(cut: true) }
    override func delete(_ sender: Any?) {
        if engine.readOnly { return }
        deleteActive(engine)
    }

    /// The selection goes to the pasteboard three ways: as board content
    /// (this app, on this or another device), as the marker text the web
    /// also writes, and as a picture for other apps.
    private func copySelection(cut: Bool) {
        let ids = engine.state.selection
        let board = engine.board
        guard let bounds = selectionBounds(board, ids) else { return }
        let content = selectedContent(board, ids)
        guard session.mount.copy(cut: cut), let marker = session.mount.takeClipboardText() else { return }
        var item: [String: Any] = [UTType.utf8PlainText.identifier: marker]
        let moved = translateContent(content, -bounds.minX, -bounds.minY)
        if let packed = try? packContent(itemsOfContent(moved)) {
            var data = Data()
            for value in [bounds.maxX - bounds.minX, bounds.maxY - bounds.minY] { withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) } }
            data.append(contentsOf: packed)
            item[Self.selectionType] = data
        }
        if let picture = SelectionPicture.png(content, bounds, images: session.images) { item[UTType.png.identifier] = picture }
        UIPasteboard.general.setItems([item])
    }

    /// Paste: board content first, then pictures and PDFs, then the marker
    /// text. Any other text pastes nothing onto the board.
    override func paste(_ sender: Any?) {
        // Nothing is pasted onto a read-only board (spec §17.8).
        if engine.readOnly {
            pasteAt = nil
            return
        }
        // From the menu of a resting finger: there, not at the last pointer.
        if let pasteAt {
            engine.lastPointer = pasteAt
            self.pasteAt = nil
        }
        let board = UIPasteboard.general
        if let text = board.string, session.mount.paste(text) { return }
        if let data = board.data(forPasteboardType: Self.selectionType), let sticker = Self.sticker(of: data) {
            placeSticker(engine, sticker, engine.placementPoint())
            return
        }
        _ = pasteFiles()
    }

    /// Board content from the pasteboard's own type.
    static func sticker(of data: Data) -> Sticker? {
        guard data.count > 16 else { return nil }
        func number(_ offset: Int) -> Double {
            Double(bitPattern: UInt64(littleEndian: data.subdata(in: offset..<offset + 8).withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) }))
        }
        guard let items = try? unpackContent([UInt8](data.dropFirst(16))) else { return nil }
        let content = contentOfItems(items)
        return Sticker(
            createdAt: 0, height: number(8), id: createItemId(), images: content.images, number: 0, strokes: content.strokes,
            texts: content.texts, width: number(0)
        )
    }

    /// Import the pasteboard's files, continuing the column below the
    /// content (§10.4). While a text box is edited only pictures and PDFs
    /// are taken. Returns whether there were any.
    @discardableResult
    func pasteFiles() -> Bool {
        if engine.readOnly { return false }
        let typing = isTyping
        let providers = UIPasteboard.general.itemProviders.filter(typing ? ImportSources.isPictureOrPdf : ImportSources.isFile)
        // Our own copy carries a picture for other apps; it is not a file to import.
        if providers.isEmpty || UIPasteboard.general.contains(pasteboardTypes: [Self.selectionType]) { return false }
        ImportSources.load(providers, fallbackName: "Pasted image") { [weak self] files in
            self?.session.importer.importFiles(files, .paste)
        }
        return true
    }

    private func showEditMenu(at point: CGPoint) {
        guard canPerformAction(#selector(copy(_:)), withSender: nil) else { return }
        _ = canvas.becomeFirstResponder()
        editMenu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: canvas.convert(point, to: self)))
    }

    // ── The touch Paste entry (spec/platforms.md, iPad only) ───────────

    private static let pasteMenu = "paste" as NSString

    /// Whether the pasteboard holds what a paste puts on the board: copied
    /// board content, a picture or a PDF (§9.8). Asked without reading the
    /// pasteboard's contents, so asking never brings up the system's paste
    /// alert. Plain text is not counted: pasted onto the board it places
    /// nothing.
    static var pasteboardHasContent: Bool {
        let board = UIPasteboard.general
        return board.contains(pasteboardTypes: [selectionType, UTType.pdf.identifier]) || board.hasImages
    }

    /// A finger rested on an empty part of the board (the canvas decides
    /// when: `BoardCanvasView.handleHold`): show the edit menu with Paste, if
    /// there is something to paste.
    private func offerPaste(at point: CGPoint) {
        guard !engine.readOnly, !isTyping, Self.pasteboardHasContent else { return }
        _ = canvas.becomeFirstResponder()
        pasteAt = toBoard(engine.camera, Point(x: Double(point.x), y: Double(point.y)))
        editMenu.presentEditMenu(with: UIEditMenuConfiguration(identifier: Self.pasteMenu, sourcePoint: canvas.convert(point, to: self)))
    }

    /// The next press on the board, or the finger moving on, takes it back.
    private func withdrawPaste() {
        guard pasteAt != nil else { return }
        pasteAt = nil
        editMenu.dismissMenu()
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration, suggestedActions: [UIMenuElement]) -> UIMenu? {
        if (configuration.identifier as? NSString) == Self.pasteMenu {
            // The system's own Paste command (it calls `paste(_:)`): a paste
            // the user chose there shows no paste alert.
            return UIMenu(children: [Self.systemPaste(in: suggestedActions) ?? UICommand(title: "Paste", action: #selector(paste(_:)))])
        }
        return UIMenu(children: [
            UIAction(title: "Copy") { [weak self] _ in self?.copy(nil) },
            UIAction(title: "Cut") { [weak self] _ in self?.cut(nil) },
            UIAction(title: "Delete", attributes: .destructive) { [weak self] _ in self?.delete(nil) },
        ])
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, willDismissMenuFor configuration: UIEditMenuConfiguration, animator: UIEditMenuInteractionAnimating) {
        guard (configuration.identifier as? NSString) == Self.pasteMenu else { return }
        // After the menu's own action, if one was chosen, has run.
        animator.addCompletion { [weak self] in self?.pasteAt = nil }
    }

    private static func systemPaste(in elements: [UIMenuElement]) -> UIMenuElement? {
        for element in elements {
            if let command = element as? UICommand, command.action == #selector(UIResponderStandardEditActions.paste(_:)) { return command }
            if let menu = element as? UIMenu, let found = systemPaste(in: menu.children) { return found }
        }
        return nil
    }

    // ── Drags from other apps (spec §10.1) ─────────────────────────────

    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
        // Nothing is dropped onto a read-only board (spec §17.8).
        !engine.readOnly && session.items.contains { ImportSources.isFile($0.itemProvider) }
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
        UIDropProposal(operation: engine.readOnly ? .forbidden : .copy)
    }

    func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
        if engine.readOnly { return }
        let at = session.location(in: canvas)
        let providers = session.items.map(\.itemProvider).filter(ImportSources.isFile)
        ImportSources.load(providers, fallbackName: "Dropped file") { [weak self] files in
            self?.session.importer.importFiles(files, .drop(at: Point(x: Double(at.x), y: Double(at.y))))
        }
    }

    // ── Pickers ────────────────────────────────────────────────────────

    private func present(_ show: (ImportPickers, UIViewController) -> Void) {
        // Nothing is added to a read-only board (spec §17.8).
        guard !engine.readOnly, var presenter = window?.rootViewController else { return }
        while let next = presenter.presentedViewController { presenter = next }
        show(pickers, presenter)
    }
}

/// A view that takes no presses itself, only its subviews.
final class PassThroughView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

/// A picture of copied content, for pasting into other apps: the strokes,
/// pictures and plain text as the board shows them, on the board's black.
enum SelectionPicture {
    static func png(_ content: BoardContent, _ bounds: Rect, images: ImageStore) -> Data? {
        let width = bounds.maxX - bounds.minX
        let height = bounds.maxY - bounds.minY
        guard width > 0, height > 0 else { return nil }
        let margin = 16.0
        // Two pixels a board unit, but no side longer than 2048 px.
        let scale = min(2, 2048 / (max(width, height) + 2 * margin))
        let viewport = Viewport(dpr: 1, height: ((height + 2 * margin) * scale).rounded(.up), width: ((width + 2 * margin) * scale).rounded(.up))
        let camera = Camera(x: (margin - bounds.minX) * scale, y: (margin - bounds.minY) * scale, zoom: scale)
        let board = Board(images: content.images, strokes: content.strokes, texts: content.texts)
        let scene = BoardScene(board: board, camera: camera, grid: false, viewport: viewport)
        guard let surface = BoardRenderer(images: images).renderFlat(scene) else { return nil }
        TextBoxPainter().draw(content.texts, camera: camera, dpr: 1, in: surface.context, height: surface.height) { layoutTextBox($0) }
        return surface.makeImage().flatMap { pngData($0) }
    }
}
