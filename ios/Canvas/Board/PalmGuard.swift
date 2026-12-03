// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// The toolbar palm guard (spec §4.5). iPadOS rejects a palm only where the
/// Pencil is drawing; a hand resting on the toolbar would still press its
/// buttons. So Pencil activity anywhere in the window is tracked, and a
/// finger input on the toolbar or one of its menus is dropped when the
/// Pencil was active from 1000 ms before that touch began (the rule is
/// `shouldBlockFinger`).
final class PalmGuard {
    /// When the Pencil last touched or moved on the glass, in ms of system uptime.
    private(set) var lastPenAt = -Double.infinity
    /// The touch that began last: what a control's action was caused by.
    private(set) var lastTouch: (kind: PointerKind, startedAt: Double)?
    /// Where the last touch began, in the window (tests).
    var lastTouchPoint = CGPoint.zero
    /// Tests: behave as if a Pencil were moving on the glass right now.
    var pencilAlwaysActive = false
    /// Tests: read direct touches as this kind (XCUITest has no Pencil).
    var forcedTouchKind: PointerKind?

    static var now: Double { ProcessInfo.processInfo.systemUptime * 1000 }

    func kind(of touch: UITouch) -> PointerKind {
        switch touch.type {
        case .pencil: return .pen
        case .indirectPointer: return .mouse
        default: return forcedTouchKind ?? .touch
        }
    }

    func notePen(at time: Double = PalmGuard.now) {
        lastPenAt = max(lastPenAt, time)
    }

    func noteTouchBegan(_ kind: PointerKind, at time: Double) {
        lastTouch = (kind, time)
        if kind == .pen { notePen(at: time) }
    }

    /// Whether the input being handled now came from a resting hand.
    var blocksCurrentInput: Bool {
        guard let touch = lastTouch, touch.kind == .touch else { return false }
        return shouldBlockFinger(touch.startedAt, pencilAlwaysActive ? PalmGuard.now : lastPenAt)
    }
}

/// Watches every touch in the window without ever recognising, so controls
/// keep working: it only tells the palm guard what kind of touch began and
/// when the Pencil was active.
final class TouchObserver: UIGestureRecognizer {
    private let guardian: PalmGuard

    init(_ guardian: PalmGuard) {
        self.guardian = guardian
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches {
            guardian.lastTouchPoint = touch.location(in: nil)
            guardian.noteTouchBegan(guardian.kind(of: touch), at: touch.timestamp * 1000)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches where guardian.kind(of: touch) == .pen { guardian.notePen(at: touch.timestamp * 1000) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches where guardian.kind(of: touch) == .pen { guardian.notePen(at: touch.timestamp * 1000) }
        if event.allTouches?.allSatisfy({ $0.phase == .ended || $0.phase == .cancelled }) ?? true { state = .failed }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        if event.allTouches?.allSatisfy({ $0.phase == .ended || $0.phase == .cancelled }) ?? true { state = .failed }
    }

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
}
