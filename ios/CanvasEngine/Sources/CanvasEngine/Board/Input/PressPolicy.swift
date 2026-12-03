// SPDX-License-Identifier: AGPL-3.0-or-later

/// What a press on the canvas may do (spec §4.1), as a pure decision.
/// Mirrors web/src/app/_lib/board/input/pressPolicy.ts.
///
/// The checks run in the spec's order. The Pencil-detection check (step 1)
/// is a side effect the caller performs for every pen press before asking.

public struct PressFacts: Equatable, Sendable {
    /// An image is active (selected for move/resize).
    public var imageActive: Bool
    public var kind: PointerKind
    public var modifier: Bool
    /// The open canvas action, if any.
    public var open: (kind: PointerKind, pointerId: Int)?
    /// Another tracked finger is already down (this one would be a 2nd).
    public var otherFingerDown: Bool
    public var pencilOnly: Bool
    public var pointerId: Int
    /// The previous action asked for the next press to be consumed (§8.4).
    public var pressConsumed: Bool

    public init(
        imageActive: Bool, kind: PointerKind, modifier: Bool, open: (kind: PointerKind, pointerId: Int)?, otherFingerDown: Bool,
        pencilOnly: Bool, pointerId: Int, pressConsumed: Bool
    ) {
        self.imageActive = imageActive
        self.kind = kind
        self.modifier = modifier
        self.open = open
        self.otherFingerDown = otherFingerDown
        self.pencilOnly = pencilOnly
        self.pointerId = pointerId
        self.pressConsumed = pressConsumed
    }

    public static func == (a: PressFacts, b: PressFacts) -> Bool {
        a.imageActive == b.imageActive && a.kind == b.kind && a.modifier == b.modifier && a.open?.kind == b.open?.kind
            && a.open?.pointerId == b.open?.pointerId && a.otherFingerDown == b.otherFingerDown && a.pencilOnly == b.pencilOnly
            && a.pointerId == b.pointerId && a.pressConsumed == b.pressConsumed
    }
}

/// In the last three, `discardOpen` means: first drop the open finger action
/// without committing it (the palm that landed just before the Pencil).
public enum PressDecision: Equatable, Sendable {
    /// Do nothing on the canvas; the gesture layer may pan or pinch.
    case pass
    /// Ignore the pointer completely (another pointer owns the canvas).
    case ignore
    /// The press is used up and does nothing else (a consumed press, §8.4).
    case consume(discardOpen: Bool)
    /// Only deactivate the active image; draw nothing.
    case deactivateImage(discardOpen: Bool)
    /// Run the tool.
    case tool(discardOpen: Bool)

    public var discardOpen: Bool {
        switch self {
        case .pass, .ignore: return false
        case .consume(let discard), .deactivateImage(let discard), .tool(let discard): return discard
        }
    }
}

public func decidePress(_ facts: PressFacts) -> PressDecision {
    // 2. Modifier held: the press pans instead.
    if facts.modifier { return .pass }
    // 3. Pencil-only: a finger navigates.
    if facts.pencilOnly && facts.kind == .touch { return .pass }
    // 4. The second finger of a pinch.
    if facts.kind == .touch && facts.otherFingerDown { return .pass }

    // 5. Something is already open under a different pointer.
    var discardOpen = false
    if let open = facts.open, open.pointerId != facts.pointerId {
        if facts.kind == .pen && open.kind == .touch {
            // The finger stroke was the palm landing just before the Pencil.
            discardOpen = true
        } else {
            return .ignore
        }
    }

    // §8.4: the press after a double-tap action is only consumed.
    if facts.pressConsumed { return .consume(discardOpen: discardOpen) }
    // 6. An active image: this press only deactivates it.
    if facts.imageActive { return .deactivateImage(discardOpen: discardOpen) }
    // 7. Dispatch by tool.
    return .tool(discardOpen: discardOpen)
}
