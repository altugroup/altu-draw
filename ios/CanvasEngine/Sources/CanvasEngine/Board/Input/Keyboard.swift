// SPDX-License-Identifier: AGPL-3.0-or-later

/// Keyboard shortcuts (spec §15) as a pure mapping from a key event to a
/// command, applying the spec's check order. Escape's "menu open" case is
/// handled by the menus themselves before this runs.
/// Mirrors web/src/app/_lib/board/input/keyboard.ts.

public enum KeyCommand: Equatable, Sendable {
    case escape
    case delete
    case layer(direction: Int)
    case undo
    case redo
    case toggleHints
    case digit(Int)
    case tool(ToolMode)
    case newText
    case home
    case brush(BrushChoice)
    case shape(ShapeChoice)
}

/// The facts of a key press: `key` is the DOM `KeyboardEvent.key` ("a", "?",
/// "Escape", "Backspace", …).
public struct KeyEvent: Equatable, Sendable {
    public var key: String
    public var altKey: Bool
    public var ctrlKey: Bool
    public var metaKey: Bool
    public var shiftKey: Bool

    public init(key: String, altKey: Bool = false, ctrlKey: Bool = false, metaKey: Bool = false, shiftKey: Bool = false) {
        self.key = key
        self.altKey = altKey
        self.ctrlKey = ctrlKey
        self.metaKey = metaKey
        self.shiftKey = shiftKey
    }
}

private let LETTERS: [String: KeyCommand] = [
    "c": .shape(.circle),
    "d": .tool(.draw),
    "f": .shape(.freehand),
    "g": .shape(.triangle),
    "h": .brush(.highlighter),
    "k": .tool(.fill),
    "l": .shape(.line),
    "o": .home,
    "p": .brush(.pen),
    "r": .shape(.rightTriangle),
    "s": .shape(.square),
    "t": .newText,
    "v": .tool(.select),
    "x": .brush(.eraser),
]

public func keyCommand(_ event: KeyEvent, typing: Bool) -> KeyCommand? {
    // `key.length === 1` counts UTF-16 code units.
    let key = event.key.utf16.count == 1 ? event.key.lowercased() : event.key
    let mod = event.metaKey || event.ctrlKey

    // 1. Escape.
    if key == "Escape" { return .escape }

    // 5–6. Undo and redo (also while typing, replacing the field's own undo).
    let redo = mod && (key == "y" || (key == "z" && event.shiftKey))
    let undo = mod && key == "z" && !event.shiftKey

    // 2. Typing guard.
    if typing { return redo ? .redo : undo ? .undo : nil }

    // 3. Delete.
    if key == "Backspace" || key == "Delete" { return .delete }
    // 4. Layers.
    if !mod && !event.altKey && (key == "[" || key == "]") { return .layer(direction: key == "[" ? -1 : 1) }
    if redo { return .redo }
    if undo { return .undo }
    // 7. Shortcut hints.
    if event.key == "?" { return .toggleHints }
    // 8. Any other key with a modifier.
    if mod || event.altKey { return nil }
    // 9. Digits.
    if key.utf8.count == 1, let digit = key.utf8.first, digit >= 48, digit <= 57 { return .digit(Int(digit) - 48) }
    // 10. Letters.
    return LETTERS[key]
}
