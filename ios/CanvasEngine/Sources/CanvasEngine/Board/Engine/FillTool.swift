// SPDX-License-Identifier: AGPL-3.0-or-later

/// The Fill tool's press (spec §9.5): fill the smallest closed stroke under
/// the point with the active colour, as one undo step. A press with nothing
/// to fill lets a finger pan; one that hits a shape never pans, even when the
/// colour is already the same (no step then).
/// Mirrors web/src/app/_lib/board/engine/fillTool.ts.
public func fillPressHandler(_ engine: BoardEngine) -> ToolPressHandler {
    { [unowned engine] _, at in
        let board = engine.board
        if fillTargetAt(board, at) == nil { return .none }
        if let next = applyFill(board, at, engine.state.color), next != board { engine.commit(next) }
        return .consumed
    }
}
