// SPDX-License-Identifier: AGPL-3.0-or-later

/// Where the move grip of the edited text box and of the active image goes
/// (spec §9.6, §10.5). Mirrors web/src/app/_lib/board/grip.ts.

/// The grip's size in screen px.
public let GRIP_WIDTH = 36.0
public let GRIP_HEIGHT = 22.0

/// The grip's top, in screen px, for a box whose top edge is at `top`: 28 px
/// above the box, or 4 px inside it when that would put the grip above
/// `clear` (the box's top above `clear`: then 4 px below `clear`, still over
/// the box). `clear` is the first line of the view a press can reach
/// (`gripClearLine`); 0 is the top of the view.
public func gripTop(_ top: Double, clear: Double = 0) -> Double {
    top < clear + 26 ? max(top, clear) + 4 : top - 28
}

/// The line a grip at `left` must stay below: the top of the view's safe
/// area (iPadOS: the status bar, where a drag pulls down the system's
/// notifications instead), or the bottom of the toolbar, which floats over
/// the board, when the grip would sit under it. A grip above that line
/// shows but cannot be pressed (issue #9).
public func gripClearLine(left: Double, safeTop: Double, toolbar: Rect?) -> Double {
    guard let toolbar, toolbar.maxY > toolbar.minY, left < toolbar.maxX, left + GRIP_WIDTH > toolbar.minX else { return safeTop }
    return max(safeTop, toolbar.maxY)
}
