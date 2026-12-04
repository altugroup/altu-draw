// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// The parts of selecting several items in the library (spec §17.2
/// "Selecting several"): the drag source, the drop targets, the selection
/// bar, the Undo toast, the shake and the haptics. The rules are the
/// engine's (`LibrarySelection.swift`).

/// What is being dragged, shared by the drag source (UIKit) and the drop
/// targets (SwiftUI): a drop reads the ids here at once instead of loading
/// them from the item providers.
@MainActor
final class LibraryDragState: ObservableObject {
    /// The ids in the drag session, in the order picked up.
    var ids: [String] = []
    /// The cards on their way (shown faded).
    @Published var dragging: Set<String> = []
}

/// Light haptics: a tick for each card selected, a soft thud on a drop,
/// a warning on a refused drop.
@MainActor
enum LibraryHaptics {
    private static let tick = UISelectionFeedbackGenerator()
    private static let thud = UIImpactFeedbackGenerator(style: .light)
    private static let warning = UINotificationFeedbackGenerator()

    static func selected() { tick.selectionChanged() }
    static func dropped() { thud.impactOccurred() }
    static func refused() { warning.notificationOccurred(.warning) }
}

/// The library's drag source. A long press on a card lifts it — with every
/// selected card when it is selected — and, while dragging, a tap on another
/// card adds it to the pile (the system's multi-item drag). The interaction
/// sits on the window, so it sees every card; it starts nothing away from a
/// card. This view itself is an empty background that gives the library's
/// coordinate space (`LibraryView.space`).
struct LibraryDragHost: UIViewRepresentable {
    /// The ids to lift for a long press at a point; empty: no drag.
    var begin: (CGPoint) -> [String]
    /// The id of a card to add to the pile for a tap at a point, if any.
    var add: (CGPoint, [String]) -> String?
    /// A card's frame in this view's coordinates.
    var frameOf: (String) -> CGRect?
    var ended: () -> Void

    final class Host: UIView {
        weak var coordinator: Coordinator?
        private var interaction: UIDragInteraction?
        private var touches: TouchDown?

        /// A drag session's location, or where the touch went down when the
        /// session has none yet (it reads (0, 0) as the lift begins, at least
        /// in the simulator).
        func place(_ location: CGPoint) -> CGPoint {
            if location != .zero { return location }
            guard let window, let down = touches?.last else { return location }
            return convert(down, from: window)
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            guard let window, let coordinator else { return }
            let drag = UIDragInteraction(delegate: coordinator)
            drag.isEnabled = true
            window.addInteraction(drag)
            interaction = drag
            let down = TouchDown()
            window.addGestureRecognizer(down)
            touches = down
        }

        func detach() {
            if let interaction { interaction.view?.removeInteraction(interaction) }
            interaction = nil
            if let touches { touches.view?.removeGestureRecognizer(touches) }
            touches = nil
        }
    }

    final class Coordinator: NSObject, UIDragInteractionDelegate {
        var parent: LibraryDragHost
        weak var host: Host?

        init(_ parent: LibraryDragHost) {
            self.parent = parent
        }

        private func item(_ id: String) -> UIDragItem {
            let item = UIDragItem(itemProvider: LibraryDrag.provider(id))
            item.localObject = id
            return item
        }

        func dragInteraction(_ interaction: UIDragInteraction, itemsForBeginning session: UIDragSession) -> [UIDragItem] {
            guard let host else { return [] }
            let at = host.place(session.location(in: host))
            return MainActor.assumeIsolated { parent.begin(at) }.map(item)
        }

        func dragInteraction(_ interaction: UIDragInteraction, itemsForAddingTo session: UIDragSession, withTouchAt point: CGPoint) -> [UIDragItem] {
            guard let host, let view = interaction.view else { return [] }
            let current = session.items.compactMap { $0.localObject as? String }
            let at = host.place(host.convert(point, from: view))
            guard let id = MainActor.assumeIsolated({ parent.add(at, current) }) else { return [] }
            return [item(id)]
        }

        func dragInteraction(_ interaction: UIDragInteraction, sessionIsRestrictedToDraggingApplication session: UIDragSession) -> Bool { true }

        func dragInteraction(_ interaction: UIDragInteraction, previewForLifting item: UIDragItem, session: UIDragSession) -> UITargetedDragPreview? {
            guard let host, let window = host.window, let id = item.localObject as? String else { return nil }
            if let frame = parent.frameOf(id), host.bounds.intersects(frame),
               let picture = window.resizableSnapshotView(from: host.convert(frame, to: window), afterScreenUpdates: false, withCapInsets: .zero) {
                let parameters = UIDragPreviewParameters()
                parameters.visiblePath = UIBezierPath(roundedRect: CGRect(origin: .zero, size: frame.size), cornerRadius: Tokens.Radius.card)
                return UITargetedDragPreview(
                    view: picture, parameters: parameters, target: UIDragPreviewTarget(container: host, center: CGPoint(x: frame.midX, y: frame.midY))
                )
            }
            // A card that is not on screen: a plain card under the finger.
            let card = UIView(frame: CGRect(x: 0, y: 0, width: 120, height: 96))
            card.backgroundColor = UIColor(Color(Tokens.Color.libraryFolderPreview))
            card.layer.cornerRadius = 12
            card.layer.borderWidth = 2
            card.layer.borderColor = UIColor(Color(Tokens.Color.brandNavy)).cgColor
            return UITargetedDragPreview(view: card, parameters: UIDragPreviewParameters(), target: UIDragPreviewTarget(container: host, center: session.location(in: host)))
        }

        func dragInteraction(_ interaction: UIDragInteraction, session: UIDragSession, didEndWith operation: UIDropOperation) {
            MainActor.assumeIsolated { parent.ended() }
        }

        func dragInteraction(_ interaction: UIDragInteraction, item: UIDragItem, willAnimateCancelWith animator: UIDragAnimating) {
            animator.addCompletion { _ in MainActor.assumeIsolated { self.parent.ended() } }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> Host {
        let host = Host()
        host.isUserInteractionEnabled = false
        host.backgroundColor = .clear
        host.coordinator = context.coordinator
        context.coordinator.host = host
        return host
    }

    func updateUIView(_ host: Host, context: Context) {
        context.coordinator.parent = self
    }

    static func dismantleUIView(_ host: Host, coordinator: Coordinator) {
        host.detach()
    }
}

/// Notes where each touch goes down (in its window) and steps aside at
/// once: it never recognizes, so it holds up no other gesture.
final class TouchDown: UIGestureRecognizer {
    private(set) var last: CGPoint?

    override init(target: Any? = nil, action: Selector? = nil) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = touches.first { last = touch.location(in: view) }
        state = .failed
    }
}

/// A drop target of the library: a folder card, a breadcrumb or the
/// Recently deleted button.
struct LibraryDropDelegate: DropDelegate {
    let entered: () -> Void
    let exited: () -> Void
    let drop: ([String]) -> Void
    let drag: LibraryDragState

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [LibraryDrag.type]) }

    func dropEntered(info: DropInfo) { entered() }

    func dropExited(info: DropInfo) { exited() }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        exited()
        if !drag.ids.isEmpty {
            drop(drag.ids)
            return true
        }
        // From the item providers (a drag this view did not start).
        return LibraryDrag.read(info.itemProviders(for: [LibraryDrag.type])) { drop([$0]) }
    }
}

/// A gentle side-to-side shake (a refused drop); each new value shakes once.
struct Shake: GeometryEffect {
    var animatableData: CGFloat

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 6 * sin(animatableData * .pi * 4), y: 0))
    }
}

/// The round check at a card's corner while selecting: white with a navy
/// ring, brand yellow with a navy tick when selected.
struct SelectCheck: View {
    let selected: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().fill(selected ? Color(Tokens.Color.brandYellow) : Color(Tokens.Color.white).opacity(0.88))
            Circle().strokeBorder(Color(Tokens.Color.brandNavy), lineWidth: 2)
            if selected {
                IconGlyph(icon: .check, size: 16).foregroundStyle(Color(Tokens.Color.brandNavy))
                    .transition(reduceMotion ? .identity : .scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .frame(width: 24, height: 24)
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.55), value: selected)
        .accessibilityHidden(true)
    }
}

/// The selection bar (iPad: floating at the bottom): Select all or Deselect
/// all, Move to…, Delete and Done.
struct SelectionBar: View {
    let count: Int
    let allSelected: Bool
    let empty: Bool
    let selectAll: () -> Void
    let move: () -> Void
    let delete: () -> Void
    let done: () -> Void
    private let strings = Strings.current

    var body: some View {
        HStack(spacing: 8) {
            LibraryButton(
                kind: .secondary, title: allSelected ? strings.deselectAll : strings.selectAll, tint: Tokens.Color.panelTextStrong,
                identifier: "selection-all", action: selectAll
            )
            .disabled(empty)
            Spacer(minLength: 8)
            LibraryButton(kind: .secondary, title: strings.moveTo, icon: .folderInput, tint: Tokens.Color.panelTextStrong, identifier: "selection-move", action: move)
                .disabled(count == 0)
            LibraryButton(kind: .destructive, title: strings.deleteAction, icon: .trash2, identifier: "selection-delete", action: delete)
                .disabled(count == 0)
                .keyboardShortcut(.delete, modifiers: [])
            LibraryButton(kind: .primary, title: strings.done, identifier: "selection-done", action: done)
                .keyboardShortcut(.escape, modifiers: [])
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: 640)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color(Tokens.Color.brandNavy)))
        .shadow(Tokens.Shadow.dialog)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("selection-bar")
    }
}

/// What was just deleted, with Undo; or why a drop was refused.
struct LibraryToast: Equatable {
    var id = UUID()
    let text: String
    var undo: [String]?
}

struct UndoToastView: View {
    let toast: LibraryToast
    let undo: () -> Void
    private let strings = Strings.current

    var body: some View {
        HStack(spacing: 14) {
            Text(toast.text)
                .font(.canvas(size: Tokens.Font.Size.body, weight: .semibold))
                .foregroundStyle(Color(Tokens.Color.white))
                .lineLimit(2)
                .accessibilityIdentifier("undo-toast-text")
            if toast.undo != nil {
                Button(action: undo) {
                    Text(strings.undo)
                        .font(.canvas(size: Tokens.Font.Size.body, weight: .heavy))
                        .foregroundStyle(Color(Tokens.Color.brandYellow))
                        .padding(.horizontal, 12)
                        .frame(minHeight: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlainPress())
                .accessibilityIdentifier("undo-button")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(Tokens.Color.brandNavy)))
        .shadow(Tokens.Shadow.dialog)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("undo-toast")
    }
}
