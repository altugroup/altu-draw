// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Keeps the screen awake while a board is showing (spec §17.9): the idle
/// timer is off while the board is on screen, the app is active, Settings and
/// the paywall are closed, and there was a press or a key in the last 15
/// minutes (`KeepAwake`). The web's twin is
/// web/src/app/_components/board/useKeepAwake.ts.
@MainActor
final class ScreenAwake {
    static let shared = ScreenAwake()

    private lazy var keep = KeepAwake(clock: SystemClock()) { awake in
        UIApplication.shared.isIdleTimerDisabled = awake
    }

    /// The board screens showing now: when one board replaces another, the
    /// new one may appear before the old one is gone.
    private var showing: Set<UUID> = []

    private init() {}

    func setShowing(_ screen: UUID, _ isShowing: Bool) {
        if isShowing { showing.insert(screen) } else { showing.remove(screen) }
        keep.setShowing(!showing.isEmpty)
    }

    /// A press or a key on the board screen.
    func input() { keep.input() }
}

extension View {
    /// The board screen keeps the screen awake while it is showing.
    func keepsScreenAwake() -> some View { modifier(KeepsScreenAwake()) }
}

private struct KeepsScreenAwake: ViewModifier {
    @ObservedObject private var model = AppModel.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var onScreen = false
    @State private var screen = UUID()

    /// What `RootView` puts over the board.
    private var covered: Bool {
        model.settings != nil || (model.paywall != nil && model.state.billing?.billing_enabled == true)
    }

    private var showing: Bool { onScreen && scenePhase == .active && !covered }

    func body(content: Content) -> some View {
        content
            .background(InputWatcher().allowsHitTesting(false))
            .onAppear {
                onScreen = true
                ScreenAwake.shared.setShowing(screen, scenePhase == .active && !covered)
            }
            .onDisappear {
                onScreen = false
                ScreenAwake.shared.setShowing(screen, false)
            }
            .onChange(of: showing) { _, next in ScreenAwake.shared.setShowing(screen, next) }
            // Typing in a text box, from either keyboard.
            .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidChangeNotification)) { _ in
                ScreenAwake.shared.input()
            }
    }
}

/// Sees every touch that begins in the board's window (finger, Pencil,
/// pointer) without taking part in it: a recognizer on the window that never
/// recognizes, delays nothing and cancels nothing. Hardware keys are reported
/// by `BoardCanvasView.pressesBegan`.
private struct InputWatcher: UIViewRepresentable {
    func makeUIView(context: Context) -> WatcherView { WatcherView() }
    func updateUIView(_ uiView: WatcherView, context: Context) {}

    static func dismantleUIView(_ uiView: WatcherView, coordinator: ()) {
        uiView.detach()
    }

    final class WatcherView: UIView {
        private let recognizer = TouchWatcher()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            window?.addGestureRecognizer(recognizer)
        }

        func detach() {
            recognizer.view?.removeGestureRecognizer(recognizer)
        }
    }

    final class TouchWatcher: UIGestureRecognizer, UIGestureRecognizerDelegate {
        init() {
            super.init(target: nil, action: nil)
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
            delegate = self
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            ScreenAwake.shared.input()
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { finishIfLifted(event) }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { finishIfLifted(event) }

        /// Never recognized: fails once the last touch is up, so it is reset.
        private func finishIfLifted(_ event: UIEvent) {
            let open = event.allTouches?.contains { $0.phase != .ended && $0.phase != .cancelled } ?? false
            if !open { state = .failed }
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { false }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool { false }
    }
}
