// SPDX-License-Identifier: AGPL-3.0-or-later

/// Toolbar palm guard (spec §4.5): a *finger* input on the toolbar, or on a
/// menu or popover opened from it, is blocked when the Pencil was active at
/// any time from 1000 ms before that touch began until the input.
/// Mirrors the rule of web/src/app/_lib/board/input/palmGuard.ts; the
/// listeners of that file are the platform's (the app's `PalmGuard`).

private let LOOKBACK_MS = 1000.0

/// Pure rule: block when the latest Pencil activity is no older than one
/// second before the touch began.
public func shouldBlockFinger(_ touchStartedAt: Double, _ lastPenAt: Double) -> Bool {
    lastPenAt >= touchStartedAt - LOOKBACK_MS
}
