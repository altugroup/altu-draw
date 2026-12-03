// SPDX-License-Identifier: AGPL-3.0-or-later

/// Copy, cut and paste of board content (spec §9.8).
/// Mirrors the board-content half of
/// web/src/app/_lib/board/engine/clipboardInput.ts; pasting and dropping
/// files (§10.1) arrives with imports in phase 6.
///
/// Copy and cut run from the key press itself. The marker for the system
/// clipboard is handed to the platform through `takePending`.

private let FRESH_MS = 1500.0

final class ClipboardInput {
    private let engine: BoardEngine
    private let clipboard: BoardClipboard
    private var pending: (at: Double, text: String)?

    init(_ engine: BoardEngine, _ clipboard: BoardClipboard) {
        self.engine = engine
        self.clipboard = clipboard
    }

    private func canCopy(typing: Bool) -> Bool {
        engine.state.tool == .select && !engine.state.selection.isEmpty && !typing
    }

    /// Copy (or cut) the selection now. Returns whether there was one.
    @discardableResult
    func copyNow(cut: Bool) -> Bool {
        guard let text = copySelection(engine, clipboard) else { return false }
        pending = (engine.clock.now, text)
        if cut && !engine.readOnly { deleteSelection(engine) }
        return true
    }

    func keyDown(_ event: KeyEvent, typing: Bool) {
        if !(event.metaKey || event.ctrlKey) || event.altKey { return }
        let key = event.key.lowercased()
        if (key == "c" || key == "x") && canCopy(typing: typing) { copyNow(cut: key == "x") }
    }

    /// The marker a copy within the last 1.5 s left for the system
    /// clipboard, handed over once.
    func takePending() -> String? {
        guard let pending, engine.clock.now - pending.at <= FRESH_MS else { return nil }
        self.pending = nil
        return pending.text
    }

    /// Paste `text` from the system clipboard. Returns whether board content
    /// was placed.
    func paste(_ text: String, typing: Bool) -> Bool {
        // Nothing is pasted onto a read-only board (spec §17.8).
        if engine.readOnly { return false }
        if typing { return false }
        guard let copied = clipboard.read(text) else { return false }
        placeSticker(engine, copied, engine.placementPoint())
        return true
    }
}
