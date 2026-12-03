// SPDX-License-Identifier: AGPL-3.0-or-later

/// Placement of a dropdown or popover below its trigger (spec §14.8), as a
/// pure function. Mirrors web/src/app/_lib/ui/floating.ts (`readSafeInsets`
/// reads CSS and stays on the web; UIKit has `safeAreaInsets`).

public struct Insets: Equatable, Sendable {
    public var bottom: Double
    public var left: Double
    public var right: Double
    public var top: Double

    public init(bottom: Double = 0, left: Double = 0, right: Double = 0, top: Double = 0) {
        self.bottom = bottom
        self.left = left
        self.right = right
        self.top = top
    }
}

/// Exactly one of `left` and `right` is set: the edge the panel lines up on.
public struct Placement: Equatable, Sendable {
    public var left: Double?
    public var maxHeight: Double
    /// The widest the panel may be (panels keep their own, narrower caps).
    public var maxWidth: Double
    public var right: Double?
    public var top: Double

    public init(left: Double? = nil, maxHeight: Double, maxWidth: Double, right: Double? = nil, top: Double) {
        self.left = left
        self.maxHeight = maxHeight
        self.maxWidth = maxWidth
        self.right = right
        self.top = top
    }
}

private let GAP = 6.0
private let EDGE = 8.0

/// - The top edge sits 6 px below the trigger.
/// - A trigger whose centre is in the right half of the window lines up the
///   right edges; otherwise the left edges line up.
/// - The aligned edge stays at least 8 px (plus the safe-area inset) inside
///   the window.
/// - The height is capped at the viewport − 16 px − the top and bottom
///   insets, and also by the room left below the trigger, so the panel never
///   runs off the bottom; the content scrolls beyond that.
/// - Once the panel's width is known, the aligned edge also moves inwards
///   if the far edge would leave the window, so the whole panel stays inside
///   (spec §18.10); the width is capped the same way.
public func placeBelow(
    _ trigger: (bottom: Double, left: Double, right: Double),
    _ viewport: (height: Double, width: Double),
    _ insets: Insets,
    _ panelWidth: Double = 0
) -> Placement {
    let top = trigger.bottom + GAP
    let maxHeight = max(
        80,
        min(
            viewport.height - 16 - insets.top - insets.bottom,
            viewport.height - top - EDGE - insets.bottom
        )
    )
    let minLeft = EDGE + insets.left
    let minRight = EDGE + insets.right
    let maxWidth = max(0, viewport.width - minLeft - minRight)
    let width = min(panelWidth, maxWidth)
    let centre = (trigger.left + trigger.right) / 2
    if centre > viewport.width / 2 {
        let right = max(minRight, viewport.width - trigger.right)
        return Placement(maxHeight: maxHeight, maxWidth: maxWidth, right: min(right, viewport.width - minLeft - width), top: top)
    }
    let left = max(minLeft, trigger.left)
    return Placement(left: min(left, viewport.width - minRight - width), maxHeight: maxHeight, maxWidth: maxWidth, top: top)
}
