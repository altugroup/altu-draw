// SPDX-License-Identifier: AGPL-3.0-or-later

/// The board's UI-facing state: what the toolbar shows.
/// Mirrors web/src/app/_lib/board/engine/uiState.ts.
///
/// Hot input state (camera offset, the stroke being drawn) is deliberately
/// not here; only values whose change should update the toolbar are.
/// Everything resets each time a canvas opens (spec §20).

public struct SavedSticker: Equatable, Sendable {
    public var key: String
    public var number: Int

    public init(key: String, number: Int) {
        self.key = key
        self.number = number
    }
}

public struct BoardUiState: Equatable, Sendable {
    /// The image selected for move/resize/layers.
    public var activeImageId: String?
    public var brush: BrushChoice = .pen
    public var canRedo = false
    public var canUndo = false
    public var color: String = DEFAULT_COLOUR
    /// The text box being edited.
    public var editingTextId: String?
    public var grid = true
    public var hints = false
    /// The latest import error card (spec §19), or nil.
    public var importError: String?
    /// The import progress card, or nil when no import is running.
    public var importProgress: String?
    /// Import warnings, collected across the files of one import.
    public var importWarnings: [String] = []
    public var latex = true
    /// The marquee being dragged, in board units, or nil.
    public var marquee: Rect?
    /// The board notice card (spec §19), or nil.
    public var notice: String?
    public var opacity: Double = OPACITY.defaultValue
    /// The selection that was last saved as a sticker, and its number.
    public var savedSticker: SavedSticker?
    /// Selected item ids.
    public var selection: [String] = []
    public var shape: ShapeChoice = .freehand
    public var size: Double = SIZE.defaultValue
    public var tool: ToolMode = .draw
    public var zoom: Double = 1

    public init() {}
}

public func initialUiState() -> BoardUiState { BoardUiState() }

/// A minimal observable store.
public final class UiStore {
    private var state = initialUiState()
    private var listeners: [Int: () -> Void] = [:]
    private var nextListener = 1

    public init() {}

    public func get() -> BoardUiState { state }

    @discardableResult
    public func subscribe(_ listener: @escaping () -> Void) -> () -> Void {
        let id = nextListener
        nextListener += 1
        listeners[id] = listener
        return { [weak self] in self?.listeners[id] = nil }
    }

    /// Apply a change; listeners run only if something actually changed.
    public func set(_ change: (inout BoardUiState) -> Void) {
        var next = state
        change(&next)
        if next == state { return }
        state = next
        for (_, listener) in listeners.sorted(by: { $0.key < $1.key }) { listener() }
    }
}
