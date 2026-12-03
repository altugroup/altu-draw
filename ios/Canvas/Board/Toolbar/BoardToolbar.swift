// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import SwiftUI

/// The floating toolbar (spec §14): All boards, undo, redo, the tools
/// group, the shape dropdown, quick colours, more colours, Delete, the layer
/// buttons, stickers, the account button and the "⋯" menu, in that order.
/// The twin of web/src/app/_components/board/toolbar/Toolbar.tsx.
///
/// The whole toolbar is a palm-guarded zone (§4.5): every action goes
/// through `BoardSession.guarded`.
struct BoardToolbar: View {
    @ObservedObject var session: BoardSession
    /// Back to the library. Nil until there is one to go back to.
    var onAllCanvases: (() -> Void)?
    /// The widest the toolbar may be: the window less 24 px.
    let maxWidth: CGFloat
    /// Read-only on the free plan (spec §17.8): the tools give way to a notice.
    var readOnly = false

    private var ui: BoardUiState { session.ui }
    private var engine: BoardEngine { session.engine }

    var body: some View {
        LookProbe.note("board-toolbar", [
            "fill": Tokens.Color.panelBackground.css, "border": Tokens.Color.panelBorder.css, "borderWidth": ToolbarMetrics.border,
            "radius": Tokens.Radius.panel, "padding": Tokens.Size.toolbarPadding, "gap": Tokens.Size.toolbarGap,
            "shadow": Tokens.Shadow.panel.css, "text": Tokens.Color.panelText.css, "wraps": false, "scrolls": "sideways",
            "top": Tokens.Size.toolbarTop,
        ])
        // One row that never wraps; too wide, it scrolls sideways (§14.1).
        return ViewThatFits(in: .horizontal) {
            row
            ScrollView(.horizontal, showsIndicators: false) { row }
                .accessibilityIdentifier("toolbar-scroll")
        }
        .background(
            RoundedRectangle(cornerRadius: Tokens.Radius.panel)
                .fill(Color(Tokens.Color.panelBackground))
                .strokeBorder(Color(Tokens.Color.panelBorder), lineWidth: ToolbarMetrics.border)
        )
        .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.panel))
        .shadow(Tokens.Shadow.panel)
        .frame(maxWidth: maxWidth)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("board-toolbar")
        .accessibilityLabel("Board tools")
    }

    private var row: some View {
        HStack(spacing: Tokens.Size.toolbarGap) {
            IconButton(icon: .layoutGrid, label: "All boards", identifier: "toolbar-all-canvases", disabled: onAllCanvases == nil) {
                session.toolbar { onAllCanvases?() }
            }
            ToolbarDivider()
            if readOnly { ReadOnlyChip() } else { editing }
            if session.link != nil {
                ToolbarAccountButton(session: session)
            } else {
                // A Debug sample board belongs to no account.
                IconButton(icon: .circleUser, label: "Account", identifier: "toolbar-account", disabled: true) {}
            }
            IconButton(icon: .ellipsis, label: "More tools", identifier: "toolbar-more", expanded: session.openMenu == .more) {
                session.toggleMenu(.more)
            }
            .menuTrigger(.more)
        }
        // The web's padding starts inside the 1 px border.
        .padding(Tokens.Size.toolbarPadding + ToolbarMetrics.border)
        .fixedSize(horizontal: true, vertical: false)
    }

    /// Everything that changes the board: undo and redo, the tools, the
    /// shape, the colours, Delete, the layer buttons and the stickers.
    @ViewBuilder private var editing: some View {
        IconButton(icon: .undo, label: "Undo", identifier: "toolbar-undo", disabled: !ui.canUndo) {
            session.toolbar { engine.undo() }
        }
        IconButton(icon: .redo, label: "Redo", identifier: "toolbar-redo", disabled: !ui.canRedo) {
            session.toolbar { engine.redo() }
        }
        ToolbarDivider()
        tools
        shapeTrigger
        quickColours
        IconButton(icon: .palette, label: "More colours", identifier: "toolbar-palette", expanded: session.openMenu == .palette) {
            session.toggleMenu(.palette)
        }
        .menuTrigger(.palette)
        if ui.activeImageId != nil || ui.editingTextId != nil || !ui.selection.isEmpty {
            IconButton(icon: .trash2, label: "Delete", identifier: "toolbar-delete", tooltip: "Delete (⌫)") {
                session.toolbar { deleteActive(engine) }
            }
        }
        if let imageId = ui.activeImageId {
            TextButton(
                title: "Layer down", identifier: "toolbar-layer-down", keyName: ui.hints ? "[" : nil,
                disabled: !canMoveLayer(engine.board.images, imageId, -1), tooltip: "Send back ([)"
            ) { session.toolbar { moveActiveImageLayer(engine, -1) } }
            TextButton(
                title: "Layer up", identifier: "toolbar-layer-up", keyName: ui.hints ? "]" : nil,
                disabled: !canMoveLayer(engine.board.images, imageId, 1), tooltip: "Bring forward (])"
            ) { session.toolbar { moveActiveImageLayer(engine, 1) } }
        }
        IconButton(icon: .sticker, label: "Stickers", identifier: "toolbar-stickers", expanded: session.openMenu == .stickers) {
            session.toggleMenu(.stickers)
        }
        .menuTrigger(.stickers)
    }

    private var tools: some View {
        let drawing = ui.tool == .draw
        return HStack(spacing: Tokens.Size.toolbarGap) {
            ToolButton(
                icon: .mousePointer2, label: "Select", keyName: "V", identifier: "tool-select", active: ui.tool == .select, hints: ui.hints,
                hint: "Select — drag an area, then move or resize it"
            ) { session.toolbar { engine.setTool(.select) } }
            ToolButton(icon: .pen, label: "Pen", keyName: "P", identifier: "tool-pen", active: drawing && ui.brush == .pen, hints: ui.hints) {
                session.toolbar { engine.setBrush(.pen) }
            }
            ToolButton(
                icon: .lightbulb, label: "Neon", keyName: "N", identifier: "tool-neon", active: drawing && ui.brush == .neon, hints: ui.hints
            ) { session.toolbar { engine.setBrush(.neon) } }
            ToolButton(
                icon: .eraser, label: "Stroke eraser", keyName: "X", identifier: "tool-eraser", active: drawing && ui.brush == .eraser,
                hints: ui.hints
            ) { session.toolbar { engine.setBrush(.eraser) } }
            ToolButton(
                icon: .paintBucket, label: "Fill", keyName: "K", identifier: "tool-fill", active: ui.tool == .fill, hints: ui.hints,
                hint: "Fill — tap inside a closed shape to colour it in"
            ) { session.toolbar { engine.setTool(.fill) } }
            ToolButton(icon: .type, label: "Text", keyName: "T", identifier: "tool-text", active: ui.tool == .text, hints: ui.hints) {
                session.toolbar { engine.setTool(.text) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tools")
    }

    private var shapeTrigger: some View {
        let open = session.openMenu == .shape
        LookProbe.note("shape-trigger", [
            "trailing": ui.hints ? "key" : "chevron", "key": ui.hints ? ui.shape.keyName : "", "chevronSize": ToolbarMetrics.chevron,
            "chevronStroke": ToolbarMetrics.chevronStroke, "iconSize": ToolbarMetrics.shapeIcon, "padding": ToolbarMetrics.triggerPadding,
            "gap": ToolbarMetrics.triggerGap, "font": ToolbarMetrics.triggerFont, "weight": ToolbarMetrics.weight,
            "minHeight": Tokens.Size.toolbarButton, "tooltip": "Shape: \(ui.shape.title)",
        ])
        return Button { session.toggleMenu(.shape) } label: {
            HStack(spacing: ToolbarMetrics.triggerGap) {
                ShapeGlyph(shape: ui.shape)
                if ui.hints {
                    KeyCap(text: ui.shape.keyName, onActive: open, probe: "shape-trigger")
                } else {
                    Chevron(open: open)
                }
            }
            .font(.canvas(size: ToolbarMetrics.triggerFont, weight: Font.Weight(css: ToolbarMetrics.weight)))
            .padding(.horizontal, ToolbarMetrics.triggerPadding)
            .frame(minHeight: Tokens.Size.toolbarButton)
            .modifier(ControlLook(on: open, probe: "shape-trigger"))
        }
        .buttonStyle(PlainPress())
        .accessibilityLabel("Shape")
        .accessibilityIdentifier("shape-trigger")
        .accessibilityValue(ui.shape.title + (open ? ", expanded" : ""))
        .accessibilityHint("Shape: \(ui.shape.title)")
        .menuTrigger(.shape)
    }

    private var quickColours: some View {
        HStack(spacing: ToolbarMetrics.swatchGap) {
            ForEach(QUICK_COLOURS, id: \.self) { colour in
                Swatch(
                    colour: colour, active: ui.color.lowercased() == colour.lowercased(), size: ToolbarMetrics.swatch,
                    border: ToolbarMetrics.swatchBorder, identifier: "swatch-\(colour)"
                ) { session.toolbar { engine.setColor(colour) } }
            }
        }
        .padding(.horizontal, ToolbarMetrics.swatchesPadding)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Quick colours")
    }
}

/// "Read-only", where the tools were (spec §17.8; the web's `.readOnlyChip`).
private struct ReadOnlyChip: View {
    var body: some View {
        let text = Strings.current.readOnlyBadge
        Text(text)
            .font(.canvas(size: 0.8 * 16, weight: .bold))
            .lineLimit(1)
            .foregroundStyle(Color(Tokens.Color.panelTextStrong))
            .padding(.horizontal, 12)
            .frame(minHeight: 30)
            .background(RoundedRectangle(cornerRadius: Tokens.Radius.control).fill(Color(Tokens.Color.brandNavy.opacity(0.1))))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
            .accessibilityAddTraits(.isStaticText)
            .accessibilityIdentifier("read-only-chip")
    }
}

/// The dropdown's chevron: 12 px, stroke 3, turned over while open (180 ms).
struct Chevron: View {
    let open: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ChevronIcon()
            .rotationEffect(.degrees(open ? 180 : 0))
            .animation(Motion.ease(Tokens.Duration.base, reduced: Motion.reduced(reduceMotion)), value: open)
    }
}

/// The inline "Clear the whole board?" bar under the toolbar (§14.4).
struct ConfirmClearBar: View {
    @ObservedObject var session: BoardSession

    var body: some View {
        HStack(spacing: 6) {
            Text("Clear the whole board?")
                .font(.canvas(size: ToolbarMetrics.triggerFont, weight: Font.Weight(css: ToolbarMetrics.weight)))
                .foregroundStyle(Color(Tokens.Color.panelTextStrong))
            Button {
                session.guarded {
                    session.confirmClear = false
                    session.engine.clearBoard()
                }
            } label: {
                Text("Clear")
                    .font(.canvas(size: ToolbarMetrics.triggerFont, weight: .bold))
                    .foregroundStyle(Color(Tokens.Color.white))
                    .padding(.horizontal, ToolbarMetrics.textButtonPadding)
                    .frame(minHeight: Tokens.Size.toolbarButton)
                    .background(RoundedRectangle(cornerRadius: Tokens.Radius.control).fill(Color(Tokens.Color.statusDanger)))
            }
            .buttonStyle(PlainPress())
            .accessibilityIdentifier("confirm-clear")
            TextButton(title: "Cancel", identifier: "confirm-cancel") { session.guarded { session.confirmClear = false } }
        }
        .padding(.leading, 12 - 5)
        .modifier(PanelLook(padding: 5))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Clear the whole board?")
        .accessibilityIdentifier("confirm-bar")
    }
}

/// The account button (§14.6): the icon with the dot that says whether
/// everything has reached the account; opens the account panel.
private struct ToolbarAccountButton: View {
    @ObservedObject var session: BoardSession
    @ObservedObject private var app = AppModel.shared

    var body: some View {
        let state = SaveState(app.state)
        IconButton(
            icon: .circleUser, label: "Account", identifier: "toolbar-account", expanded: session.openMenu == .account, badge: state.dot
        ) { session.toggleMenu(.account) }
            .accessibilityValue(state.rawValue + (session.openMenu == .account ? ", expanded" : ""))
            .menuTrigger(.account)
    }
}
