// SPDX-License-Identifier: AGPL-3.0-or-later

/// The board's UI-facing state: what the toolbar shows.
/// Mirrors web/src/app/_lib/board/engine/uiState.ts.
///
/// Hot input state (camera offset, the stroke being drawn) is deliberately
/// not here; only values whose change should update the toolbar are.
/// Everything resets each time a canvas opens (spec §20).

/// The toolbar's colour, size and opacity.
public struct InkStyle: Equatable, Sendable {
    public var color: String
    public var opacity: Double
    public var size: Double

    public init(color: String, opacity: Double, size: Double) {
        self.color = color
        self.opacity = opacity
        self.size = size
    }
}

/// Where the toolbar's colour, size and opacity are kept (spec §9.4): the
/// highlighter slot while drawing with the highlighter, the default slot for
/// everything else.
public enum StyleSlot: String, Equatable, Sendable, CaseIterable {
    case `default`, highlighter
}

public func styleSlotFor(_ tool: ToolMode, _ brush: BrushChoice) -> StyleSlot {
    tool == .draw && brush == .highlighter ? .highlighter : .default
}

/// The saved colour, size and opacity of each slot.
public struct StyleSlots: Equatable, Sendable {
    public var `default`: InkStyle
    public var highlighter: InkStyle

    public init(default: InkStyle, highlighter: InkStyle) {
        self.default = `default`
        self.highlighter = highlighter
    }

    public subscript(slot: StyleSlot) -> InkStyle {
        get { slot == .highlighter ? highlighter : self.default }
        set { if slot == .highlighter { highlighter = newValue } else { self.default = newValue } }
    }
}

/// Both slots at their starting values.
public func initialStyleSlots() -> StyleSlots {
    StyleSlots(
        default: InkStyle(color: DEFAULT_COLOUR, opacity: OPACITY.defaultValue, size: SIZE.defaultValue), highlighter: HIGHLIGHTER_STYLE
    )
}

/// The UI-state patch of a tool and/or brush change (the TypeScript
/// `Partial<BoardUiState>` that `switchStyleSlot` returns): nil fields are
/// left as they are.
public struct StyleSlotPatch: Equatable, Sendable {
    public var brush: BrushChoice?
    public var tool: ToolMode?
    public var style: InkStyle?
    public var styleSlots: StyleSlots?

    public init(brush: BrushChoice? = nil, tool: ToolMode? = nil, style: InkStyle? = nil, styleSlots: StyleSlots? = nil) {
        self.brush = brush
        self.tool = tool
        self.style = style
        self.styleSlots = styleSlots
    }

    public func apply(_ state: inout BoardUiState) {
        if let brush { state.brush = brush }
        if let tool { state.tool = tool }
        if let style {
            state.color = style.color
            state.opacity = style.opacity
            state.size = style.size
        }
        if let styleSlots { state.styleSlots = styleSlots }
    }
}

/// The patch for a tool and/or brush change (spec §9.4). When the change
/// moves to the other slot, the current colour, size and opacity are saved
/// into the slot being left and the new slot's values are loaded; otherwise
/// the patch is returned as it is.
public func switchStyleSlot(_ state: BoardUiState, brush: BrushChoice? = nil, tool: ToolMode? = nil) -> StyleSlotPatch {
    let from = styleSlotFor(state.tool, state.brush)
    let to = styleSlotFor(tool ?? state.tool, brush ?? state.brush)
    if from == to { return StyleSlotPatch(brush: brush, tool: tool) }
    var styleSlots = state.styleSlots
    styleSlots[from] = InkStyle(color: state.color, opacity: state.opacity, size: state.size)
    return StyleSlotPatch(brush: brush, tool: tool, style: styleSlots[to], styleSlots: styleSlots)
}

public struct SavedSticker: Equatable, Sendable {
    public var key: String
    public var number: Int

    public init(key: String, number: Int) {
        self.key = key
        self.number = number
    }
}

/// "Convert to math" in progress (spec §9.7): for the selection with this
/// key, downloading the model (with its progress, 0…1) or reading.
public struct MathConvertState: Equatable, Sendable {
    public enum Phase: Equatable, Sendable { case loading, reading }
    public var key: String
    public var phase: Phase
    public var progress: Double

    public init(key: String, phase: Phase, progress: Double) {
        self.key = key
        self.phase = phase
        self.progress = progress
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
    /// "Convert to math" in progress, or nil.
    public var mathConvert: MathConvertState?
    /// "Autocomplete" on the selected formula (spec §9.7), or nil.
    public var mathAutocomplete: MathAutocompleteState?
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
    /// The saved colour, size and opacity of each slot. The active slot's
    /// entry is stale: its live values are `color`, `size` and `opacity`.
    public var styleSlots = initialStyleSlots()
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
