// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// The hold timer of hold-to-snap (spec §7). Feed it the pointer's screen
/// position on every move; it fires once the pointer has rested within 6 px
/// of an anchor for 500 ms. Whether the stroke may still snap is the
/// caller's check when it fires.
/// Mirrors web/src/app/_lib/board/input/holdToSnap.ts.
public final class HoldTimer {
    private var anchor: Point?
    private var timer: Int?
    private let clock: EngineClock
    private let onHold: () -> Void

    public init(clock: EngineClock, _ onHold: @escaping () -> Void) {
        self.clock = clock
        self.onHold = onHold
    }

    public func update(_ screen: Point) {
        if let anchor, hypot(screen.x - anchor.x, screen.y - anchor.y) <= SHAPE_SNAP_HOLD_TOLERANCE_PX { return }
        anchor = screen
        restart()
    }

    public func cancel() {
        if let timer { clock.clearTimeout(timer) }
        timer = nil
        anchor = nil
    }

    private func restart() {
        if let timer { clock.clearTimeout(timer) }
        timer = clock.setTimeout(SHAPE_SNAP_HOLD_MS) { [weak self] in
            guard let self else { return }
            self.timer = nil
            self.onHold()
        }
    }
}

/// The minimum shape size: 24 screen px, in board units.
public func snapMinSize(_ zoom: Double) -> Double { 24 / zoom }

/// Hold at stroke start (spec §7): when the hold timer fires, a freehand
/// stroke whose every point is within 6 screen px (at `zoom`) of its first
/// point becomes a straight line from that point. `points` are board units.
public func isStartHold(_ points: [Point], _ zoom: Double) -> Bool {
    guard let first = points.first else { return false }
    let reach = SHAPE_SNAP_HOLD_TOLERANCE_PX / zoom
    return points.allSatisfy { hypot($0.x - first.x, $0.y - first.y) <= reach }
}
