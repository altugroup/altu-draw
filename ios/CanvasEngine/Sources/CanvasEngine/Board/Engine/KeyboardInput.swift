// SPDX-License-Identifier: AGPL-3.0-or-later

/// Board shortcuts (spec §15). The mapping is `keyCommand`; this runs the
/// commands. The content layer plugs in the commands whose features it adds
/// (selection delete, layers, stickers, new text box) through `extra`.
/// Mirrors web/src/app/_lib/board/engine/keyboardInput.ts.

public struct KeyExtensions {
    /// Backspace/Delete with a selection in the Select tool. Returns true if handled.
    public var deleteSelection: (() -> Bool)?
    /// Number keys: stickers.
    public var digit: ((Int) -> Void)?
    /// `[` and `]` with an active image.
    public var layer: ((Int) -> Void)?
    /// T: create a text box at the last pointer position.
    public var newText: (() -> Void)?

    public init() {}
}

final class KeyboardInput {
    private let engine: BoardEngine
    private let extra: () -> KeyExtensions
    /// With a menu open, Escape only closes the menu (the menu handles it).
    var isAnyMenuOpen: () -> Bool = { false }

    init(_ engine: BoardEngine, _ extra: @escaping () -> KeyExtensions) {
        self.engine = engine
        self.extra = extra
    }

    /// Run a command; returns whether the key was used up.
    func run(_ command: KeyCommand) -> Bool {
        let ext = extra()
        // A read-only board (spec §17.8): only the keys that change nothing.
        if engine.readOnly {
            switch command {
            case .escape, .toggleHints, .home: break
            default: return false
            }
        }
        switch command {
        case .escape:
            engine.escape()
            return false // Leave the key alone (e.g. a field's own Escape).
        case .delete:
            if engine.state.tool == .select && !engine.state.selection.isEmpty { return ext.deleteSelection?() ?? false }
            if engine.state.activeImageId != nil {
                engine.deleteActiveImage()
                return true
            }
            return false
        case .layer(let direction):
            guard engine.state.activeImageId != nil, let layer = ext.layer else { return false }
            layer(direction)
            return true
        case .undo:
            engine.undo()
            return true
        case .redo:
            engine.redo()
            return true
        case .toggleHints:
            engine.toggleHints()
            return true
        case .digit(let digit):
            // Digits are always consumed outside text fields.
            ext.digit?(digit)
            return true
        case .tool(let tool):
            engine.setTool(tool)
            return true
        case .newText:
            engine.setTool(.text)
            ext.newText?()
            return true
        case .home:
            engine.resetCamera()
            return true
        case .brush(let brush):
            engine.setBrush(brush)
            return true
        case .shape(let shape):
            engine.setShape(shape)
            return true
        }
    }

    func keyDown(_ event: KeyEvent, typing: Bool) -> Bool {
        if event.key == "Escape" && isAnyMenuOpen() { return false }
        guard let command = keyCommand(event, typing: typing) else { return false }
        return run(command)
    }
}
