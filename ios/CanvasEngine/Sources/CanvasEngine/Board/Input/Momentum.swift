// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Pan momentum and the soft start of a finger pan (spec §2.2.1).
/// Mirrors web/src/app/_lib/board/input/momentum.ts.
///
/// Pure maths and a small clock-free state machine: the caller passes every
/// time in milliseconds (touch and frame timestamps on one time base) and
/// applies the returned screen-point displacement to the camera.
///
/// Velocities are in screen points per millisecond.

public enum MOMENTUM {
    /// The velocity at release is measured over the samples of this last stretch.
    public static let SAMPLE_WINDOW_MS = 80.0
    /// A finger that has not moved for this long before lifting was held still: no glide.
    public static let STILL_MS = 40.0
    /// Slower releases stop where they are (precise pans). 0.25 pt/ms = 250 pt/s.
    public static let MIN_RELEASE_SPEED = 0.25
    /// Faster releases are clamped to this.
    public static let MAX_RELEASE_SPEED = 8.0
    /// Velocity kept per millisecond: v(t) = v₀ × 0.998^t, as UIScrollView's normal rate.
    public static let DECAY_PER_MS = 0.998
    /// The glide ends once slower than this. 0.02 pt/ms = 20 pt/s.
    public static let STOP_SPEED = 0.02
    /// A finger pan's soft start: up to this total movement the board follows more gently.
    public static let EASE_IN_PX = 10.0
    /// How fast the board follows at the very start of the soft start (1 = one-to-one).
    public static let EASE_IN_GAIN = 0.5
}

public struct PanSample: Equatable, Sendable {
    public var t: Double
    public var x: Double
    public var y: Double

    public init(t: Double, x: Double, y: Double) {
        self.t = t
        self.x = x
        self.y = y
    }
}

/// The pointer's velocity at `releaseAt`: the movement between the oldest
/// and the newest sample of the last `SAMPLE_WINDOW_MS`, over the time
/// between them. Zero when the pointer was held still for `STILL_MS` before
/// release, or when the window holds fewer than two samples at different
/// times. `samples` are oldest first.
public func releaseVelocity(_ samples: [PanSample], _ releaseAt: Double) -> Point {
    let zero = Point(x: 0, y: 0)
    guard let last = samples.last, !(releaseAt - last.t > MOMENTUM.STILL_MS) else { return zero }
    guard let first = samples.first(where: { $0.t >= releaseAt - MOMENTUM.SAMPLE_WINDOW_MS }) else { return zero }
    let dt = last.t - first.t
    guard dt > 0 else { return zero }
    return Point(x: (last.x - first.x) / dt, y: (last.y - first.y) / dt)
}

/// The velocity a glide starts with, or nil when the release is too slow to
/// glide (below `MIN_RELEASE_SPEED`, or not finite). Faster than
/// `MAX_RELEASE_SPEED` keeps its direction at that speed.
public func glideStart(_ velocity: Point) -> Point? {
    let speed = hypot(velocity.x, velocity.y)
    if !speed.isFinite || speed < MOMENTUM.MIN_RELEASE_SPEED { return nil }
    if speed <= MOMENTUM.MAX_RELEASE_SPEED { return velocity }
    let k = MOMENTUM.MAX_RELEASE_SPEED / speed
    return Point(x: velocity.x * k, y: velocity.y * k)
}

/// One step of a glide over `dtMs`: exponential decay v(t) = v × r^t with
/// r = `DECAY_PER_MS`, and the exact distance it covers, v × (r^dt − 1) / ln r,
/// so the path does not depend on the frame rate. `velocity` is nil when the
/// glide has ended (slower than `STOP_SPEED` after the step). A step of zero
/// or negative length moves nothing.
public func momentumStep(_ velocity: Point, _ dtMs: Double) -> (dx: Double, dy: Double, velocity: Point?) {
    let r = MOMENTUM.DECAY_PER_MS
    if !(dtMs > 0) {
        return (0, 0, hypot(velocity.x, velocity.y) < MOMENTUM.STOP_SPEED ? nil : velocity)
    }
    let decay = pow(r, dtMs)
    let travel = (decay - 1) / log(r)
    let next = Point(x: velocity.x * decay, y: velocity.y * decay)
    return (velocity.x * travel, velocity.y * travel, hypot(next.x, next.y) < MOMENTUM.STOP_SPEED ? nil : next)
}

/// The whole distance a glide starting at `velocity` covers (no stop speed): |v| / −ln r.
public func glideDistance(_ velocity: Point) -> Double {
    hypot(velocity.x, velocity.y) / -log(MOMENTUM.DECAY_PER_MS)
}

/// A finger pan's soft start: the camera moves by `easeInPan(movement)`
/// instead of the raw movement since the pan began. Below `EASE_IN_PX` the
/// length is eased by the cubic g(s) = R(a u³ + b u² + k u), u = s/R, with
/// k = `EASE_IN_GAIN`, a = k − 1, b = 2(1 − k); from `EASE_IN_PX` on, the
/// board follows one-to-one. The direction is kept.
public func easeInPan(_ dx: Double, _ dy: Double) -> Point {
    let s = hypot(dx, dy)
    let R = MOMENTUM.EASE_IN_PX
    if !(s < R) || s == 0 { return Point(x: dx, y: dy) }
    let k = MOMENTUM.EASE_IN_GAIN
    let u = s / R
    let eased = R * ((k - 1) * u * u * u + 2 * (1 - k) * u * u + k * u)
    let f = eased / s
    return Point(x: dx * f, y: dy * f)
}

/// One pan's momentum: `track` the pointer while it pans, `release` when it
/// lifts, then call `frame` on every display frame and move the camera by
/// what it returns, until it returns nil. `stop` ends a glide at once.
public final class PanMomentum {
    private var samples: [PanSample] = []
    private var velocity: Point?
    private var lastAt = 0.0

    public init() {}

    public var gliding: Bool { velocity != nil }

    /// A pan sample: the pointer at `position` at time `t`.
    public func track(_ t: Double, _ position: Point) {
        samples.append(PanSample(t: t, x: position.x, y: position.y))
        // Keep only what the window can still use (plus the one before it).
        let from = t - MOMENTUM.SAMPLE_WINDOW_MS
        var drop = 0
        while drop < samples.count - 1 && samples[drop + 1].t < from { drop += 1 }
        if drop > 0 { samples.removeFirst(drop) }
    }

    /// Forget the samples (a new pan, a pinch).
    public func clear() {
        samples = []
    }

    /// The pan ended at `t`. Returns whether a glide started.
    @discardableResult
    public func release(_ t: Double) -> Bool {
        velocity = glideStart(releaseVelocity(samples, t))
        lastAt = t
        samples = []
        return velocity != nil
    }

    /// Advance the glide to time `t`. The displacement to apply, or nil when not gliding.
    public func frame(_ t: Double) -> Point? {
        guard let velocity else { return nil }
        let step = momentumStep(velocity, t - lastAt)
        lastAt = max(lastAt, t)
        self.velocity = step.velocity
        return Point(x: step.dx, y: step.dy)
    }

    /// End any glide now and forget the samples.
    public func stop() {
        velocity = nil
        samples = []
    }
}
