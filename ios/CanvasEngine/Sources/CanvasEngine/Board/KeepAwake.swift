// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// No input on the board for this long lets the screen lock again
/// (milliseconds, as on the web).
public let KEEP_AWAKE_IDLE_MS: Double = 15 * 60 * 1000

/// Keeping the screen awake while a board is showing (spec §17.9).
/// Mirrors web/src/app/_lib/board/keepAwake.ts.
///
/// The rule, without the platform: the screen is kept awake while the board
/// is showing and there has been input on it in the last
/// `KEEP_AWAKE_IDLE_MS`. `apply` is told each time that answer changes; the
/// app sets `UIApplication.isIdleTimerDisabled` from it (`ScreenAwake.swift`),
/// the web holds a Screen Wake Lock.
public final class KeepAwake {
    /// Whether the screen is being kept awake (the last value given to `apply`).
    public private(set) var awake = false
    private var showing = false
    private var lastInput: Double = 0
    private var timer: Int?
    private let clock: EngineClock
    private let apply: (Bool) -> Void

    public init(clock: EngineClock, apply: @escaping (Bool) -> Void) {
        self.clock = clock
        self.apply = apply
    }

    /// The board is open, in the front and not covered (or no longer).
    /// Coming on screen counts as input.
    public func setShowing(_ showing: Bool) {
        if showing && !self.showing { lastInput = clock.now }
        self.showing = showing
        update()
    }

    /// A press or a key on the board screen.
    public func input() {
        lastInput = clock.now
        update()
    }

    /// Lets go for good (the board is closed).
    public func dispose() {
        setShowing(false)
    }

    private func update() {
        if let timer {
            clock.clearTimeout(timer)
            self.timer = nil
        }
        let left = lastInput + KEEP_AWAKE_IDLE_MS - clock.now
        let next = showing && left > 0
        if next {
            timer = clock.setTimeout(left) { [weak self] in
                self?.timer = nil
                self?.update()
            }
        }
        if next != awake {
            awake = next
            apply(next)
        }
    }
}
