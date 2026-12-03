// SPDX-License-Identifier: AGPL-3.0-or-later

/// The contract between the canvas input layer and whatever a press starts.
/// Mirrors web/src/app/_lib/board/engine/actions.ts.
///
/// A press on the canvas may open one `PointerAction` (a stroke, an eraser
/// sweep, a selection drag, a marquee…). The pointer that opened it owns it
/// (spec §4.2): only that pointer's moves, ups and cancels reach it, enforced
/// once in `CanvasInput`, never in the actions.

public enum EndReason: Equatable, Sendable {
    /// A real lift: `at` is the lift position in the surface.
    case up(at: Point)
    /// A cancelled touch: the position is unreliable and not used.
    case cancel
    /// A mouse left the canvas (spec §3.4): end and commit, no last point.
    case leave
}

public protocol PointerAction: AnyObject {
    var kind: PointerKind { get }
    var pointerId: Int { get }
    /// A second finger landed during this finger's action (spec §4.4): a
    /// stroke is dropped; an eraser sweep keeps and commits what it removed.
    func abort()
    /// A Pencil landed while this finger action was open (spec §4.1 step 5):
    /// it was a palm, so it is dropped without committing anything.
    func discard()
    func end(_ reason: EndReason)
    func move(_ event: PointerEvent)
}

/// What a tool does with a press it is allowed to handle.
public enum PressResult {
    /// An action now owns the pointer.
    case action(PointerAction)
    /// The press was used up without an ongoing action (e.g. a fill).
    case consumed
    /// Nothing to act on: a finger may pan instead.
    case none
}

/// A tool's press handler: the event and its position in board units.
/// Select, Fill and Text register theirs through `BoardEngine.registerTool`;
/// Draw is built in.
public typealias ToolPressHandler = (PointerEvent, Point) -> PressResult
