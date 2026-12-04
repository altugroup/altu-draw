// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

// "Autocomplete" on a formula (spec §9.7): which selections can be
// completed, the text box the chosen result goes in, and the action itself.
// The twin of web/src/app/_lib/board/math/autocomplete.ts and
// web/src/app/_lib/board/engine/mathAutocomplete.ts. The computer algebra
// is the web app's own code, run by `AutocompleteEngine` (CanvasCas).

/// What a result does to the formula.
public enum AutocompleteKind: String, Codable, Equatable, Sendable {
    case calculate, decimal, simplify, expand, factor, solve
}

public struct AutocompleteOption: Codable, Equatable, Sendable {
    public var kind: AutocompleteKind
    /// The LaTeX of the result line, e.g. `=87`, `\approx 0.3333333333` or `x=2`.
    public var line: String
    /// For `solve`: the variable solved for, as LaTeX.
    public var variable: String?

    public init(kind: AutocompleteKind, line: String, variable: String? = nil) {
        self.kind = kind
        self.line = line
        self.variable = variable
    }
}

/// "Autocomplete" on the selection with this key: working out the results
/// (`options` nil), or the results offered. `text` is the formula's text
/// they were worked out from.
public struct MathAutocompleteState: Equatable, Sendable {
    public var key: String
    public var options: [AutocompleteOption]?
    public var text: String

    public init(key: String, options: [AutocompleteOption]?, text: String) {
        self.key = key
        self.options = options
        self.text = text
    }
}

/// The LaTeX of a text whose only content is one formula (any delimiters,
/// spec §9.6), trimmed; nil for anything else.
public func mathSource(_ text: String) -> String? {
    let parts = splitLatex(text)
    var formulas: [String] = []
    for part in parts {
        switch part {
        case .math(_, let tex): formulas.append(tex)
        case .text(let plain): if !isBlank(plain) { return nil }
        }
    }
    guard formulas.count == 1 else { return nil }
    let tex = trimmed(formulas[0])
    return tex.isEmpty ? nil : tex
}

/// The selected text box when the selection is exactly one box holding one formula; else nil.
public func autocompletableBox(_ board: Board, _ ids: [String]) -> TextBox? {
    guard ids.count == 1, let box = board.texts.first(where: { $0.id == ids[0] }) else { return nil }
    return mathSource(box.text) != nil ? box : nil
}

/// The box that holds a result: directly under the formula's box as shown,
/// with the same left edge, width, font size and colour, tall enough for
/// one line of display math (it grows to fit, like any box).
public func autocompleteBox(_ source: TextBox, shownHeight: Double, line: String, id: String = createItemId()) -> TextBox {
    TextBox(
        color: source.color, fontSize: source.fontSize,
        height: source.fontSize * TEXT_LINE_HEIGHT * 2 + 2 * TEXT_PADDING.y,
        id: id, text: "$$\(line)$$", width: source.width,
        x: source.x, y: source.y + max(source.height, shownHeight)
    )
}

/// JavaScript's `trim()`: whitespace and line terminators at both ends.
private func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
private func isBlank(_ text: String) -> Bool { trimmed(text).isEmpty }

// ── The action ─────────────────────────────────────────────────────────

/// The computer algebra: the results a formula's LaTeX can be completed
/// with, nil when it can't be read as math. Throws when it can't be loaded.
public protocol AutocompleteEngine: AnyObject {
    func autocompleteOptions(_ latex: String) async throws -> [AutocompleteOption]?
}

public let AUTOCOMPLETE_NOTICE_CHANGED = "The formula changed, so nothing was added."
public let AUTOCOMPLETE_NOTICE_FAILED = "Couldn't load the math engine. Check your connection and try again."
public let AUTOCOMPLETE_NOTICE_NOTHING = "There's nothing to calculate in this formula."
public let AUTOCOMPLETE_NOTICE_UNREADABLE = "This formula couldn't be read as math."

/// Work out the results for the selected formula and offer them (or say why there are none).
@MainActor
public func openAutocomplete(_ engine: BoardEngine, _ cas: AutocompleteEngine) async {
    let ids = engine.state.selection
    let key = selectionKey(ids)
    guard let box = autocompletableBox(engine.board, ids), !engine.readOnly, engine.state.mathAutocomplete?.key != key else { return }
    let source = mathSource(box.text) ?? ""
    engine.ui.set { $0.mathAutocomplete = MathAutocompleteState(key: key, options: nil, text: box.text) }

    let options: [AutocompleteOption]?
    do {
        options = try await cas.autocompleteOptions(source)
    } catch {
        engine.ui.set { $0.mathAutocomplete = nil }
        engine.showNotice(AUTOCOMPLETE_NOTICE_FAILED)
        return
    }
    // Closed meanwhile (another selection, Escape, a press elsewhere).
    guard engine.state.mathAutocomplete?.key == key else { return }
    guard let options, !options.isEmpty else {
        engine.ui.set { $0.mathAutocomplete = nil }
        engine.showNotice(options == nil ? AUTOCOMPLETE_NOTICE_UNREADABLE : AUTOCOMPLETE_NOTICE_NOTHING)
        return
    }
    engine.ui.set { $0.mathAutocomplete = MathAutocompleteState(key: key, options: options, text: box.text) }
}

/// Close the results without adding one.
public func closeAutocomplete(_ engine: BoardEngine) {
    if engine.state.mathAutocomplete != nil { engine.ui.set { $0.mathAutocomplete = nil } }
}

/// Add the chosen result in a new box under the formula, as one undo step,
/// and select it. Refused if the formula changed since the results were
/// worked out.
@discardableResult
public func applyAutocomplete(_ engine: BoardEngine, _ option: AutocompleteOption) -> Bool {
    let offer = engine.state.mathAutocomplete
    engine.ui.set { $0.mathAutocomplete = nil }
    guard let offer, !engine.readOnly else { return false }
    guard let box = autocompletableBox(engine.board, engine.state.selection),
          selectionKey([box.id]) == offer.key, Array(box.text.utf16) == Array(offer.text.utf16)
    else {
        engine.showNotice(AUTOCOMPLETE_NOTICE_CHANGED)
        return false
    }
    let shown = engine.hitBoard.texts.first { $0.id == box.id }?.height ?? box.height
    let result = autocompleteBox(box, shownHeight: shown, line: option.line)
    var board = engine.board
    board.texts.append(result)
    engine.commit(board)
    engine.select([result.id])
    return true
}
