// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasRender
import CoreText
import UIKit

/// The text view a box is edited in. Undo, redo and Escape go to the board
/// (a typing session is one step of the board's history, spec §9.6), and a
/// pasted picture or PDF goes to the board even while typing (§10.1).
final class BoardTextView: UITextView {
    var onKey: (KeyEvent) -> Bool = { _ in false }
    /// Paste files from the pasteboard onto the board; false when it has none.
    var onPasteFiles: () -> Bool = { false }

    // The board's history replaces the field's own.
    override var undoManager: UndoManager? { nil }

    override var keyCommands: [UIKeyCommand]? {
        func command(_ input: String, _ flags: UIKeyModifierFlags) -> UIKeyCommand {
            let command = UIKeyCommand(input: input, modifierFlags: flags, action: #selector(handleKey(_:)))
            command.wantsPriorityOverSystemBehavior = true
            return command
        }
        return [command("z", .command), command("z", [.command, .shift]), command("y", .command), command(UIKeyCommand.inputEscape, [])]
    }

    @objc private func handleKey(_ command: UIKeyCommand) {
        guard let input = command.input else { return }
        if input == UIKeyCommand.inputEscape {
            _ = onKey(KeyEvent(key: "Escape"))
        } else {
            _ = onKey(KeyEvent(key: input, metaKey: true, shiftKey: command.modifierFlags.contains(.shift)))
        }
    }

    override func paste(_ sender: Any?) {
        if onPasteFiles() { return }
        super.paste(sender)
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)), UIPasteboard.general.itemProviders.contains(where: ImportSources.isPictureOrPdf) { return true }
        return super.canPerformAction(action, withSender: sender)
    }
}

/// The box being edited (spec §9.6), the twin of `TextEditor` in
/// web/src/app/_components/board/text/TextLayer.tsx: a `UITextView` placed
/// over the box, with the box's font, colour, padding and line height at
/// the board's zoom. It grows the box to fit what is typed and never
/// shrinks it; the width is fixed and text wraps.
final class TextEditor: NSObject, UITextViewDelegate {
    private let session: BoardSession
    private weak var host: UIView?
    private weak var canvas: BoardCanvasView?
    private(set) var view: BoardTextView?
    private var boxId: String?
    private var shown: (box: TextBox, zoom: Double)?
    private let placeholder = UILabel()
    private var applying = false
    /// Paste the pasteboard's pictures and PDFs onto the board (§10.1).
    var onPasteFiles: () -> Bool = { false }

    private var engine: BoardEngine { session.engine }

    init(session: BoardSession, host: UIView, canvas: BoardCanvasView) {
        self.session = session
        self.host = host
        self.canvas = canvas
    }

    var isTyping: Bool { view?.isFirstResponder ?? false }

    /// Follow the engine: the box being edited, where it is and how it looks.
    func sync() {
        guard var box = engine.editingBox(), let host, let canvas else {
            if view != nil { stop() }
            return
        }
        // On light paper, default white text is shown near-black (spec §13).
        box.color = shownInk(box.color, isLightColor(engine.background.color))
        if boxId != box.id {
            stop(focusCanvas: false)
            start(box, in: host)
        }
        guard let view else { return }
        let camera = engine.camera
        let zoom = camera.zoom
        let origin = toScreen(camera, Point(x: box.x, y: box.y))
        let frame = canvas.convert(CGRect(x: origin.x, y: origin.y, width: box.width * zoom, height: box.height * zoom), to: host)
        if view.frame != frame { view.frame = frame }
        if let shown, shown.zoom == zoom, shown.box.fontSize == box.fontSize, shown.box.color == box.color, shown.box.text == box.text,
           shown.box.width == box.width {
            self.shown = (box, zoom)
            return
        }
        let restyle = shown.map { $0.zoom != zoom || $0.box.fontSize != box.fontSize || $0.box.color != box.color } ?? true
        shown = (box, zoom)
        applying = true
        let attributes = Self.attributes(box, zoom)
        if restyle || view.text != box.text {
            let selection = view.selectedRange
            view.attributedText = NSAttributedString(string: box.text, attributes: attributes)
            // Undo, redo or a change from elsewhere: keep the caret where it can stay.
            let length = (box.text as NSString).length
            view.selectedRange = NSRange(location: min(selection.location, length), length: 0)
        }
        view.typingAttributes = attributes
        view.textContainerInset = UIEdgeInsets(
            top: TEXT_PADDING.y * zoom, left: TEXT_PADDING.x * zoom, bottom: TEXT_PADDING.y * zoom, right: TEXT_PADDING.x * zoom
        )
        view.tintColor = UIColor(Tokens.Color.selectionBase)
        view.layer.borderWidth = 1.5
        placeholder.attributedText = NSAttributedString(string: "Type here…", attributes: Self.attributes(box, zoom, weight: 500))
        placeholder.frame = CGRect(
            x: TEXT_PADDING.x * zoom, y: TEXT_PADDING.y * zoom, width: max(0, box.width - 2 * TEXT_PADDING.x) * zoom,
            height: TEXT_LINE_HEIGHT * box.fontSize * zoom
        )
        placeholder.isHidden = !box.text.isEmpty
        applying = false
        grow()
    }

    /// The box's type at the board's zoom: Hanken Grotesk 600, letter
    /// spacing −0.005 em, lines 1.25 × the font size apart with the glyphs
    /// centred in them as CSS does (`layoutTextBox`).
    static func attributes(_ box: TextBox, _ zoom: Double, weight: Double = BoardFont.weight) -> [NSAttributedString.Key: Any] {
        let size = max(1, box.fontSize * zoom)
        var font = UIFont(descriptor: CTFontCopyFontDescriptor(BoardFont.font(size)) as UIFontDescriptor, size: size)
        if weight != BoardFont.weight {
            let axis = 0x7767_6874 // 'wght'
            let descriptor = font.fontDescriptor.addingAttributes([UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): [axis: weight]])
            font = UIFont(descriptor: descriptor, size: size)
        }
        let lineHeight = TEXT_LINE_HEIGHT * size
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = lineHeight
        paragraph.maximumLineHeight = lineHeight
        paragraph.lineBreakMode = .byWordWrapping
        // TextKit sets the glyphs at the bottom of a line of fixed height;
        // CSS centres ascent + descent in it.
        let centred = (lineHeight - Double(font.ascender - font.descender)) / 2
        let color = (CSSColor(box.color) ?? CSSColor(r: 1, g: 1, b: 1)).cgColor
        return [
            .font: font, .foregroundColor: UIColor(cgColor: color).withAlphaComponent(weight == BoardFont.weight ? UIColor(cgColor: color).cgColor.alpha : 0.38),
            .kern: -0.005 * size, .paragraphStyle: paragraph, .baselineOffset: centred,
        ]
    }

    private func start(_ box: TextBox, in host: UIView) {
        let view = BoardTextView(frame: .zero)
        view.delegate = self
        view.backgroundColor = UIColor(Tokens.Color.selectionBase).withAlphaComponent(0.06)
        view.layer.borderColor = UIColor(Tokens.Color.selectionBase).cgColor
        view.isScrollEnabled = false
        view.textContainer.lineFragmentPadding = 0
        view.clipsToBounds = true
        // As the web's `spellCheck={false}`; and LaTeX is typed here, which
        // smart quotes and dashes would break.
        view.spellCheckingType = .no
        view.autocorrectionType = .no
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.autocapitalizationType = .sentences
        view.keyboardAppearance = .dark
        view.accessibilityIdentifier = "text-editor"
        view.accessibilityLabel = "Text box"
        view.onKey = { [weak self] event in self?.canvas?.press(event, typing: true) ?? false }
        view.onPasteFiles = { [weak self] in self?.onPasteFiles() ?? false }
        placeholder.isUserInteractionEnabled = false
        placeholder.accessibilityIdentifier = "text-placeholder"
        view.addSubview(placeholder)
        host.addSubview(view)
        self.view = view
        boxId = box.id
        shown = nil
        // Caret at the end.
        view.text = box.text
        view.becomeFirstResponder()
        let end = view.endOfDocument
        view.selectedTextRange = view.textRange(from: end, to: end)
    }

    private func stop(focusCanvas: Bool = true) {
        guard let view else { return }
        let wasTyping = view.isFirstResponder
        self.view = nil
        boxId = nil
        shown = nil
        view.delegate = nil
        view.removeFromSuperview()
        // Keys go to the board again.
        if wasTyping && focusCanvas { canvas?.becomeFirstResponder() }
    }

    func textViewDidChange(_ textView: UITextView) {
        guard !applying, let boxId else { return }
        placeholder.isHidden = !textView.text.isEmpty
        setText(engine, boxId, textView.text)
        grow()
    }

    /// Grow to fit the content; never shrink.
    private func grow() {
        guard let view, let box = engine.editingBox(), box.id == boxId else { return }
        let zoom = engine.camera.zoom
        let fitted = view.sizeThatFits(CGSize(width: box.width * zoom, height: .greatestFiniteMagnitude)).height / zoom
        let needed = (fitted - 0.01).rounded(.up)
        if needed > box.height + 0.5 { growText(engine, box.id, needed) }
    }
}
