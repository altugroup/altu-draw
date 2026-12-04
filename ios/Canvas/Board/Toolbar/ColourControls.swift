// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import SwiftUI
import UIKit

// The account's colours (spec §9.3, §14.2 items 7–8, §14.3): the quick
// colours, which are arranged by dragging, and "My colours" in the palette.
// The twin of web/src/app/_components/board/toolbar/ColourControls.tsx; the
// rules of the lists are CanvasEngine's QuickColours.swift, and the press
// rules (tap, or hold and drag) are the sticker drag's (`StickerDrag`).

/// The quick colours and My colours on screen: the account's
/// (`PreferencesStore`: the `user_preferences` row, the device's copy and the
/// outbox), or, with no account open (a Debug sample board), in memory.
@MainActor
final class ColourPrefsModel: ObservableObject {
    static let shared = ColourPrefsModel()

    @Published private(set) var prefs = DEFAULT_COLOUR_PREFS
    private weak var store: PreferencesStore?
    private var unsubscribe: (() -> Void)?

    /// Follow the open account's preferences, or none (signed out).
    func attach(_ next: PreferencesStore?) {
        if next === store, next != nil { return }
        unsubscribe?()
        unsubscribe = nil
        store = next
        if let next {
            unsubscribe = next.subscribe { [weak self, weak next] in
                guard let next else { return }
                self?.prefs = next.get()
            }
            prefs = next.get()
        } else {
            prefs = DEFAULT_COLOUR_PREFS
        }
    }

    /// Apply at once; with an account, kept on the device and sent when online.
    func set(_ next: ColourPrefs) {
        if let store {
            store.set(next)
        } else {
            prefs = normalizeColourPrefs(["custom": next.custom, "quick": next.quick])
        }
    }

    /// Settings → "Reset colours to defaults": the six quick colours, no custom ones.
    func reset() { set(DEFAULT_COLOUR_PREFS) }
}

/// Where a dragged colour came from: a quick colour can be moved or removed;
/// a palette colour (built in or one of My colours) can only be added.
enum ColourSource: Equatable {
    case quick
    case palette
}

/// What a release would do.
enum ColourOver: Equatable {
    case quick(QuickDropTarget)
    case remove
}

/// The quick colours as the drag began: the drop targets are measured once.
struct ColourDragGeometry: Equatable {
    var centres: [Double]
    var group: CGRect
    var trash: CGPoint
    /// The open palette, if it is open: a quick colour dropped there is removed.
    var palette: CGRect?
}

/// A colour on its way (spec §9.3). Set by `ColourDragRecognizer`.
struct CarriedColour: Equatable {
    let colour: String
    let source: ColourSource
    var at: CGPoint
    /// Dragging, not only held.
    var dragging: Bool
    let geometry: ColourDragGeometry
}

/// The palette's editor of My colours: adding (`index` nil) or editing one.
struct ColourEditing: Equatable {
    var colour: String
    var index: Int?
}

/// Where the colour swatches are, in the window. Swatches are keyed by
/// their colour in lower case; the lists themselves say which are shown.
struct ColourFrames {
    var quick: [String: CGRect] = [:]
    var palette: [String: CGRect] = [:]
    var custom: [String: CGRect] = [:]
    var group: CGRect = .null
    var panel: CGRect = .null
}

/// Tests: what the last colour drag showed (`BoardCanvasView`'s state).
struct ColourDragTrace {
    var gap: Int?
    var replace: Int?
    var trash = "none"
    var preview: CGPoint?
}

/// Around the quick-colour group, in points, that still counts as on it.
private let GROUP_SLOP = 14.0
private let TRASH_SIZE = 40.0

enum ColourDrop {
    static func over(_ carried: CarriedColour, at: CGPoint, quick: [String]) -> ColourOver? {
        let geometry = carried.geometry
        if geometry.group.insetBy(dx: -GROUP_SLOP, dy: -GROUP_SLOP).contains(at) {
            let full = carried.source == .palette && quickColoursFull(quick, carried.colour)
            return .quick(quickDropTarget(geometry.centres, Double(at.x), full))
        }
        guard carried.source == .quick else { return nil }
        if hypot(at.x - geometry.trash.x, at.y - geometry.trash.y) <= TRASH_SIZE / 2 + 8 { return .remove }
        if let palette = geometry.palette, palette.contains(at) { return .remove }
        return nil
    }

    /// The quick colours after the drop `over` describes; the same list when nothing would change.
    static func after(_ quick: [String], _ carried: CarriedColour, _ over: ColourOver?) -> [String] {
        switch over {
        case nil: return quick
        case .remove: return removeQuickColour(quick, colourIndex(quick, carried.colour))
        case .quick(let target): return dropQuickColour(quick, carried.colour, target)
        }
    }
}

// ── The quick colours on the toolbar ───────────────────────────────────

/// The toolbar's quick colours (§14.2 item 7): tap to choose, hold and drag
/// to move one, to the trash or the palette to remove it. While a colour is
/// dragged over them they make room where it would land.
struct QuickColours: View {
    @ObservedObject var session: BoardSession
    @ObservedObject private var colours = ColourPrefsModel.shared

    var body: some View {
        let quick = colours.prefs.quick
        let carried = session.carriedColour
        let over = carried.flatMap { $0.dragging ? ColourDrop.over($0, at: $0.at, quick: quick) : nil }
        let changes = carried.map { ColourDrop.after(quick, $0, over) != quick } ?? false
        var gapAt = -1
        var replaceAt = -1
        if changes, case .quick(let target) = over {
            if target.kind == .insert { gapAt = target.index } else { replaceAt = target.index }
        }
        let lifted = carried?.dragging == true && carried?.source == .quick ? carried?.colour : nil
        let color = session.ui.color
        return HStack(spacing: ToolbarMetrics.swatchGap) {
            ForEach(Array(quick.enumerated()), id: \.element) { index, colour in
                if index == gapAt, let carried { Gap(colour: carried.colour) }
                Swatch(
                    colour: colour, active: sameColour(color, colour), size: ToolbarMetrics.swatch,
                    border: ToolbarMetrics.swatchBorder, identifier: "swatch-\(colour)"
                ) { session.guarded { choose(colour) } }
                .opacity(lifted.map { sameColour($0, colour) } == true ? 0.3 : 1)
                .overlay(
                    Circle()
                        .strokeBorder(Color(Tokens.Color.accentFocus), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                        .padding(-4)
                        .opacity(index == replaceAt ? 1 : 0)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                )
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { session.colourFrames.quick[colour.lowercased()] = $0 }
            }
            if gapAt == quick.count, let carried { Gap(colour: carried.colour) }
        }
        .padding(.horizontal, ToolbarMetrics.swatchesPadding)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { session.colourFrames.group = $0 }
        .onChange(of: gapAt) { _, at in if at >= 0 { session.lastColourDrag.gap = at } }
        .onChange(of: replaceAt) { _, at in if at >= 0 { session.lastColourDrag.replace = at } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Quick colours")
        .accessibilityIdentifier("quick-colours")
    }

    /// A quick colour pressed while the palette is open leaves it open (§14.8);
    /// any other menu closes, as for every toolbar control.
    private func choose(_ colour: String) {
        if session.openMenu != .palette { session.closeMenus() }
        session.engine.setColor(colour)
    }

    /// Where a dropped colour would land: a gap the size of a swatch, with
    /// the colour in a dashed ring.
    private struct Gap: View {
        let colour: String

        var body: some View {
            Circle()
                .fill(Color(hex: colour))
                .padding(ToolbarMetrics.swatchBorder)
                .background(Circle().fill(Color(Tokens.Color.panelBackground)))
                .overlay(Circle().strokeBorder(Color(Tokens.Color.accentFocus), style: StrokeStyle(lineWidth: 1, dash: [3, 2])).padding(-2))
                .frame(width: ToolbarMetrics.swatch, height: ToolbarMetrics.swatch)
                .accessibilityElement()
                .accessibilityIdentifier("quick-colour-gap")
        }
    }
}

// ── My colours, in the palette ─────────────────────────────────────────

/// The palette's second part (§14.3): My colours with its "+", then the
/// editor, or the hint about dragging.
struct MyColours: View {
    @ObservedObject var session: BoardSession
    let columns: Int
    @ObservedObject private var colours = ColourPrefsModel.shared

    private enum Item: Hashable {
        case colour(String)
        case add
    }

    var body: some View {
        let strings = Strings.current
        let custom = colours.prefs.custom
        let items = custom.map { Item.colour($0) } + [.add]
        let rows = stride(from: 0, to: items.count, by: columns).map { Array(items[$0..<min($0 + columns, items.count)]) }
        return VStack(alignment: .leading, spacing: ToolbarMetrics.paletteGap) {
            Text(strings.myColours)
                .font(.canvas(size: 0.74 * 16, weight: .semibold))
                .foregroundStyle(Color(Tokens.Color.panelTextStrong))
                .padding(.top, 10 - ToolbarMetrics.paletteGap)
                .padding(.bottom, 6 - ToolbarMetrics.paletteGap)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: ToolbarMetrics.paletteGap) {
                ForEach(rows, id: \.self) { row in
                    HStack(spacing: ToolbarMetrics.paletteGap) {
                        ForEach(row, id: \.self) { item in
                            switch item {
                            case .colour(let colour):
                                Swatch(
                                    colour: colour, active: sameColour(session.ui.color, colour), size: ToolbarMetrics.paletteSwatch,
                                    border: ToolbarMetrics.paletteSwatchBorder, identifier: "custom-\(colour)"
                                ) { session.guarded { session.engine.setColor(colour) } }
                                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                                    session.colourFrames.custom[colour.lowercased()] = $0
                                }
                            case .add:
                                addButton(disabled: custom.count >= CUSTOM_COLOURS_MAX, label: strings.addColour)
                            }
                        }
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(strings.myColours)
            .accessibilityIdentifier("my-colours")
            if let editing = session.colourEditor {
                ColourEditor(session: session, editing: editing)
                    .id("\(editing.index ?? -1):\(editing.colour)")
            } else {
                Text(strings.paletteHint)
                    .font(.canvas(size: 0.7 * 16))
                    .lineSpacing(0.7 * 16 * 0.2)
                    .foregroundStyle(Color(Tokens.Color.panelTextMuted))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8 - ToolbarMetrics.paletteGap)
                    .accessibilityIdentifier("palette-hint")
            }
        }
    }

    private func addButton(disabled: Bool, label: String) -> some View {
        Button {
            session.guarded { session.colourEditor = ColourEditing(colour: parseHexColour(session.ui.color) ?? "#ffffff", index: nil) }
        } label: {
            IconGlyph(icon: .plus, size: 14)
                .foregroundStyle(Color(Tokens.Color.panelText))
                .frame(width: ToolbarMetrics.paletteSwatch, height: ToolbarMetrics.paletteSwatch)
                .overlay(Circle().strokeBorder(Color(Tokens.Color.panelBorder), style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
                .contentShape(Circle())
        }
        .buttonStyle(PlainPress())
        .disabled(disabled)
        .opacity(disabled ? 0.42 : 1)
        .accessibilityLabel(label)
        .accessibilityIdentifier("add-colour")
    }
}

/// The picker of a colour of My colours: the hex field and the system's
/// colour picker (`ColorPicker`, which is UIColorPickerViewController with
/// its eyedropper), then Add or Save, Delete and Cancel.
private struct ColourEditor: View {
    @ObservedObject var session: BoardSession
    let editing: ColourEditing
    @State private var hex = ""
    @State private var picked = CGColor(gray: 1, alpha: 1)

    var body: some View {
        let strings = Strings.current
        let colour = parseHexColour(hex)
        VStack(alignment: .leading, spacing: 6) {
            Rectangle().fill(Color(Tokens.Color.panelBorder)).frame(height: 1).padding(.bottom, 4)
            HStack(spacing: 8) {
                ColorPicker(strings.editColour, selection: $picked, supportsOpacity: false)
                    .labelsHidden()
                    .accessibilityIdentifier("colour-picker")
                TextField(strings.colourHex, text: $hex)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.canvas(size: 0.74 * 16, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color(Tokens.Color.panelTextStrong))
                    .padding(.horizontal, 8)
                    .frame(minHeight: 30)
                    .background(RoundedRectangle(cornerRadius: Tokens.Radius.control).fill(Color(Tokens.Color.panelInset)))
                    .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.control).strokeBorder(Color(Tokens.Color.panelBorder), lineWidth: 1))
                    .accessibilityLabel(strings.colourHex)
                    .accessibilityIdentifier("colour-hex")
                    .onSubmit { if let colour { done(colour) } }
            }
            HStack(spacing: 6) {
                button(editing.index == nil ? strings.colourAdd : strings.colourSave, identifier: "colour-save", primary: true, disabled: colour == nil) {
                    if let colour { done(colour) }
                }
                if editing.index != nil {
                    button(strings.colourDelete, identifier: "colour-delete") { delete() }
                }
                button(strings.colourCancel, identifier: "colour-cancel") { session.colourEditor = nil }
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: ToolbarMetrics.paletteWrap, alignment: .leading)
        .padding(.top, 10 - ToolbarMetrics.paletteGap)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(strings.editColour)
        .accessibilityIdentifier("colour-editor")
        .onAppear {
            hex = editing.colour
            if let cg = Self.cgColour(editing.colour) { picked = cg }
        }
        .onChange(of: picked) { _, next in
            if let text = Self.hex(of: next), parseHexColour(hex) != text { hex = text }
        }
        .onChange(of: hex) { _, text in
            if let colour = parseHexColour(text), Self.hex(of: picked) != colour, let cg = Self.cgColour(colour) { picked = cg }
        }
    }

    private func done(_ colour: String) {
        session.guarded {
            let prefs = ColourPrefsModel.shared.prefs
            let custom = editing.index.map { editCustomColour(prefs.custom, $0, colour) } ?? addCustomColour(prefs.custom, colour)
            ColourPrefsModel.shared.set(ColourPrefs(custom: custom, quick: prefs.quick))
            session.engine.setColor(colour)
            session.colourEditor = nil
        }
    }

    private func delete() {
        session.guarded {
            let prefs = ColourPrefsModel.shared.prefs
            if let index = editing.index {
                ColourPrefsModel.shared.set(ColourPrefs(custom: removeCustomColour(prefs.custom, index), quick: prefs.quick))
            }
            session.colourEditor = nil
        }
    }

    private func button(_ title: String, identifier: String, primary: Bool = false, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.canvas(size: 0.74 * 16, weight: .semibold))
                .foregroundStyle(Color(primary ? Tokens.Color.white : Tokens.Color.panelText))
                .padding(.horizontal, 12)
                .frame(minHeight: 30)
                .background(RoundedRectangle(cornerRadius: Tokens.Radius.control).fill(Color(primary ? Tokens.Color.accentBase : Tokens.Color.panelInset)))
                .contentShape(Rectangle())
        }
        .buttonStyle(PlainPress())
        .disabled(disabled)
        .opacity(disabled ? 0.42 : 1)
        .accessibilityIdentifier(identifier)
    }

    static func cgColour(_ hex: String) -> CGColor? {
        guard let colour = parseHexColour(hex), let value = Int(colour.dropFirst(), radix: 16) else { return nil }
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        return CGColor(colorSpace: space, components: [
            CGFloat((value >> 16) & 255) / 255, CGFloat((value >> 8) & 255) / 255, CGFloat(value & 255) / 255, 1,
        ])
    }

    static func hex(of colour: CGColor) -> String? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let rgb = colour.converted(to: space, intent: .defaultIntent, options: nil), let parts = rgb.components, parts.count >= 3
        else { return nil }
        let byte = { (value: CGFloat) in Int((min(1, max(0, value)) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", byte(parts[0]), byte(parts[1]), byte(parts[2]))
    }
}

// ── The drag (spec §9.3) ───────────────────────────────────────────────

/// The colour under the touch while it is dragged (the sticker drag's
/// preview box with the swatch inside), and, while a quick colour is
/// dragged, the trash target under the toolbar. Not hit-testable.
struct ColourDragOverlay: View {
    @ObservedObject var session: BoardSession
    @ObservedObject private var colours = ColourPrefsModel.shared

    var body: some View {
        GeometryReader { proxy in
            let origin = proxy.frame(in: .global).origin
            if let carried = session.carriedColour {
                ZStack {
                    if carried.dragging && carried.source == .quick { trash(carried, origin: origin) }
                    preview(carried, origin: origin)
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func preview(_ carried: CarriedColour, origin: CGPoint) -> some View {
        Circle()
            .fill(Color(hex: carried.colour))
            .padding(3)
            .background(Circle().fill(Color(Tokens.Color.panelBackground)))
            .overlay(Circle().strokeBorder(Color(Tokens.Color.panelBorder), lineWidth: 1))
            .frame(width: 24, height: 24)
            .frame(width: 32, height: 32)
            .overlay(
                RoundedRectangle(cornerRadius: Tokens.Radius.control)
                    .strokeBorder(Color(Tokens.Color.accentFocus), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            )
            .opacity(0.85)
            .position(x: carried.at.x - origin.x, y: carried.at.y - origin.y)
            .accessibilityHidden(true)
            .onChange(of: carried.at, initial: true) { _, at in if carried.dragging { session.lastColourDrag.preview = at } }
    }

    private func trash(_ carried: CarriedColour, origin: CGPoint) -> some View {
        let strings = Strings.current
        let over = ColourDrop.over(carried, at: carried.at, quick: colours.prefs.quick) == .remove
        let disabled = colours.prefs.quick.count <= QUICK_COLOURS_MIN
        let lit = over && !disabled
        return IconGlyph(icon: .trash2, size: 18)
            .foregroundStyle(Color(lit ? Tokens.Color.white : Tokens.Color.panelText))
            .frame(width: TRASH_SIZE, height: TRASH_SIZE)
            .background(Circle().fill(Color(lit ? Tokens.Color.statusDanger : Tokens.Color.panelBackground)))
            .overlay(Circle().strokeBorder(Color(Tokens.Color.panelBorder), lineWidth: 1))
            .opacity(disabled ? 0.42 : 1)
            .animation(.easeOut(duration: Tokens.Duration.base / 1000), value: lit)
            .position(x: carried.geometry.trash.x - origin.x, y: carried.geometry.trash.y - origin.y)
            .accessibilityElement()
            .accessibilityLabel(disabled ? strings.lastQuickColour : strings.removeQuickColour)
            .accessibilityIdentifier("quick-colour-trash")
            .accessibilityValue(disabled ? "disabled" : over ? "over" : "off")
            .onChange(of: disabled ? "disabled" : over ? "over" : "shown", initial: true) { _, now in
                let rank = ["none": 0, "shown": 1, "disabled": 1, "over": 2]
                if rank[now, default: 0] >= rank[session.lastColourDrag.trash, default: 0] { session.lastColourDrag.trash = now }
            }
    }
}

/// Puts a `ColourDragRecognizer` on the window while the board is shown.
struct ColourDragInstaller: UIViewRepresentable {
    let session: BoardSession

    func makeUIView(context: Context) -> InstallerView {
        let view = InstallerView()
        view.recognizer = ColourDragRecognizer(session: session)
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: InstallerView, context: Context) {}

    static func dismantleUIView(_ view: InstallerView, coordinator: ()) {
        if let recognizer = view.recognizer { recognizer.view?.removeGestureRecognizer(recognizer) }
    }

    final class InstallerView: UIView {
        var recognizer: ColourDragRecognizer?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let recognizer else { return }
            recognizer.view?.removeGestureRecognizer(recognizer)
            window?.addGestureRecognizer(recognizer)
        }
    }
}

/// Watches the window for a press on a quick colour, or, with the palette
/// open, on a palette colour or one of My colours. A tap is left to the
/// swatch's button; a drag (`StickerDrag`, with the hold of a grid that
/// scrolls: the toolbar scrolls sideways when it is too wide) takes the
/// touch over, the preview follows it, and the release drops the colour
/// (`ColourDrop`). A press held and let go without moving chooses the
/// colour, or, on one of My colours, opens its editor.
final class ColourDragRecognizer: UIGestureRecognizer {
    private weak var session: BoardSession?
    private var drag: StickerDrag?
    private var carried: CarriedColour?
    /// One of My colours: a hold edits it.
    private var customIndex: Int?
    private var hold: DispatchWorkItem?

    init(session: BoardSession) {
        self.session = session
        super.init(target: nil, action: nil)
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    private var prefs: ColourPrefs { MainActor.assumeIsolated { ColourPrefsModel.shared.prefs } }

    /// The swatch under a window point: its colour, where it is from, and
    /// its place in My colours.
    private func swatch(at point: CGPoint, in session: BoardSession) -> (String, ColourSource, Int?)? {
        let prefs = self.prefs
        let frames = session.colourFrames
        if let colour = prefs.quick.first(where: { frames.quick[$0.lowercased()]?.contains(point) == true }) {
            return (colour, .quick, nil)
        }
        guard session.openMenu == .palette, frames.panel.contains(point) else { return nil }
        if let colour = PALETTE.first(where: { frames.palette[$0.lowercased()]?.contains(point) == true }) {
            return (colour, .palette, nil)
        }
        if let index = prefs.custom.firstIndex(where: { frames.custom[$0.lowercased()]?.contains(point) == true }) {
            return (prefs.custom[index], .palette, index)
        }
        return nil
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard drag == nil, touches.count == 1, event.allTouches?.count == 1, let touch = touches.first, let session,
              !session.engine.readOnly
        else {
            if drag == nil { state = .failed }
            return
        }
        let point = touch.location(in: nil)
        guard let (colour, source, index) = swatch(at: point, in: session) else {
            state = .failed
            return
        }
        let kind = session.palmGuard.kind(of: touch)
        let startedAt = touch.timestamp * 1000
        // A resting hand does not drag colours (spec §4.5).
        if kind == .touch, shouldBlockFinger(startedAt, session.palmGuard.pencilAlwaysActive ? PalmGuard.now : session.palmGuard.lastPenAt) {
            state = .failed
            return
        }
        let frames = session.colourFrames
        let centres = prefs.quick.compactMap { frames.quick[$0.lowercased()].map { Double($0.midX) } }
        let trash = CGPoint(x: frames.group.midX, y: session.toolbarFrame.maxY + 12 + TRASH_SIZE / 2)
        let geometry = ColourDragGeometry(
            centres: centres, group: frames.group, trash: trash, palette: session.openMenu == .palette ? frames.panel : nil
        )
        let drag = StickerDrag(kind: kind, scrollable: true, start: Point(x: Double(point.x), y: Double(point.y)), startedAt: startedAt)
        self.drag = drag
        carried = CarriedColour(colour: colour, source: source, at: point, dragging: false, geometry: geometry)
        customIndex = index
        session.lastColourDrag = ColourDragTrace()
        if drag.waitsForHold {
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.drag === drag else { return }
                drag.wait(PalmGuard.now + 1)
                self.carry(at: point)
            }
            hold = work
            DispatchQueue.main.asyncAfter(deadline: .now() + STICKER_DRAG_HOLD_MS / 1000, execute: work)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let drag, let touch = touches.first else { return }
        let point = touch.location(in: nil)
        switch drag.move(Point(x: Double(point.x), y: Double(point.y)), touch.timestamp * 1000) {
        case .scrolling:
            state = .failed
        case .dragging:
            state = state == .possible ? .began : .changed
            carry(at: point)
        case .held:
            carry(at: point)
        case .pressed, .ended:
            break
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let drag, var carried, let touch = touches.first, let session else {
            state = .failed
            return
        }
        let point = touch.location(in: nil)
        carried.at = point
        let held = drag.phase == .held
        let prefs = self.prefs
        let quick = ColourDrop.after(prefs.quick, carried, ColourDrop.over(carried, at: point, quick: prefs.quick))
        switch drag.release(Point(x: Double(point.x), y: Double(point.y)), touch.timestamp * 1000, overBoard: quick != prefs.quick) {
        case .place:
            MainActor.assumeIsolated { ColourPrefsModel.shared.set(ColourPrefs(custom: prefs.custom, quick: quick)) }
            state = .ended
        case .cancel:
            state = .cancelled
        case .tap:
            // A long press brings no tap to the button: done here.
            if held {
                session.guarded {
                    if let index = customIndex {
                        session.colourEditor = ColourEditing(colour: carried.colour, index: index)
                    } else {
                        if session.openMenu != .palette { session.closeMenus() }
                        session.engine.setColor(carried.colour)
                    }
                }
            }
            state = .failed
        case .none:
            state = .failed
        }
        session.carriedColour = nil
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        drag?.cancel()
        session?.carriedColour = nil
        state = state == .possible ? .failed : .cancelled
    }

    override func reset() {
        super.reset()
        hold?.cancel()
        hold = nil
        drag = nil
        carried = nil
        customIndex = nil
        if session?.carriedColour != nil { session?.carriedColour = nil }
    }

    // The window's other watchers (the palm guard's) keep seeing touches.
    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { !(other is TouchObserver) }
    // The toolbar's scrolling and the buttons' own gestures must not end the
    // press: `StickerDrag` decides, and a swipe that scrolls fails it.
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

    private func carry(at point: CGPoint) {
        guard let session, let drag, var carried, drag.showsPreview else { return }
        carried.at = point
        carried.dragging = drag.phase == .dragging
        self.carried = carried
        session.carriedColour = carried
    }
}
