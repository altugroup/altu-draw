// SPDX-License-Identifier: AGPL-3.0-or-later

/// The Text tool's press on an empty part of the board (spec §9.6). Presses
/// on a box go to the box itself, never here. While a box is being edited
/// the tap only stops editing; otherwise it makes a new box there.
/// Mirrors web/src/app/_lib/board/engine/textTool.ts.
public func textPressHandler(_ engine: BoardEngine) -> ToolPressHandler {
    { [unowned engine] _, at in
        if engine.state.editingTextId != nil {
            engine.setEditingText(nil)
            return .consumed
        }
        createTextAt(engine, at)
        return .consumed
    }
}
