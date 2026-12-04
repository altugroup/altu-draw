// SPDX-License-Identifier: AGPL-3.0-or-later

/// Pointer facts the input rules depend on (spec §3.3, §3.4, §6.2).
/// Mirrors web/src/app/_lib/board/input/pointers.ts. The DOM half of that
/// file (capture, coalesced events, local points) is the platform's job: the
/// UIKit view hands the engine a `PointerEvent` that already holds them.

public enum PointerKind: String, Equatable, Sendable, CaseIterable {
    case mouse, pen, touch
}

/// `pointerType` → kind: anything that is not a pen or a touch is a mouse.
public func pointerKind(_ pointerType: String) -> PointerKind {
    pointerType == "pen" ? .pen : pointerType == "touch" ? .touch : .mouse
}

/// Touches and touchscreen pens: already captured where they landed.
public func hasImplicitCapture(_ kind: PointerKind, touchscreen: Bool) -> Bool {
    kind == .touch || (kind == .pen && touchscreen)
}

/// Whether a pointer leaving the surface means anything (§3.4): only for a
/// pointer that is not implicitly captured (a mouse).
public func leaveIsMeaningful(_ kind: PointerKind, touchscreen: Bool) -> Bool {
    !hasImplicitCapture(kind, touchscreen: touchscreen)
}

/// Any of the modifier keys that turn a mouse or pen press into a pan.
public func hasModifier(altKey: Bool, ctrlKey: Bool, metaKey: Bool, shiftKey: Bool) -> Bool {
    metaKey || ctrlKey || altKey || shiftKey
}

/// The platform-neutral facts of a pointer event (the session ops of
/// fixtures/logic/README.md): a UIKit view builds one from a `UITouch`, the
/// web from a `PointerEvent`.
public struct PointerEvent: Equatable, Sendable {
    public var pointerId: Int
    public var kind: PointerKind
    /// Position in the surface, in points (CSS px on the web).
    public var position: Point
    public var altKey = false
    public var ctrlKey = false
    public var metaKey = false
    public var shiftKey = false
    /// The mouse button of a press (0 = primary).
    public var button = 0
    /// Buttons held (0 while hovering).
    public var buttons = 0
    /// Click count on a press.
    public var detail = 1
    /// The samples the system batched into this move, oldest first, the last
    /// equal to `position` (`coalescedTouches(for:)`). Empty: just `position`.
    public var coalesced: [Point] = []
    /// When it happened, in ms (the DOM event's `timeStamp`; on the iPad the
    /// touch's `timestamp` × 1000). Nil: the engine clock's now.
    public var timeStamp: Double?

    public init(pointerId: Int, kind: PointerKind, position: Point) {
        self.pointerId = pointerId
        self.kind = kind
        self.position = position
    }

    public var modifier: Bool { hasModifier(altKey: altKey, ctrlKey: ctrlKey, metaKey: metaKey, shiftKey: shiftKey) }

    /// Every sample of this move (spec §6.2).
    public var coalescedSamples: [Point] { coalesced.isEmpty ? [position] : coalesced }
}
