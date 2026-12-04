// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasRender
import GameController
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// The shape dropdown's list (§14.2 item 6, §14.8).
struct ShapeMenu: View {
    @ObservedObject var session: BoardSession

    var body: some View {
        VStack(alignment: .leading, spacing: ToolbarMetrics.panelGap) {
            ForEach(ShapeChoice.allCases, id: \.self) { shape in
                ShapeOption(session: session, shape: shape)
            }
        }
        .fixedSize()
        .modifier(PanelLook(minWidth: ToolbarMetrics.panelMinWidth, probe: "shape-menu"))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Shape")
        .accessibilityIdentifier("shape-menu")
    }
}

/// One row of the shape dropdown; the rows are as wide as the widest.
private struct ShapeOption: View {
    @ObservedObject var session: BoardSession
    let shape: ShapeChoice

    var body: some View {
        let current = session.ui.shape == shape
        let identifier = "shape-option-\(shape.rawValue)"
        let weight = current ? ToolbarMetrics.weight : ToolbarMetrics.optionWeight
        LookProbe.note(identifier, [
            "paddingX": ToolbarMetrics.optionPaddingX, "paddingY": ToolbarMetrics.optionPaddingY, "gap": ToolbarMetrics.optionGap,
            "font": ToolbarMetrics.triggerFont, "weight": weight, "key": session.ui.hints ? shape.keyName : "",
            "iconSize": ToolbarMetrics.shapeIcon,
        ])
        return Button {
            session.guarded {
                session.engine.setShape(shape)
                session.closeMenus()
            }
        } label: {
            HStack(spacing: ToolbarMetrics.optionGap) {
                ShapeGlyph(shape: shape)
                Text(shape.title)
                    .font(.canvas(size: ToolbarMetrics.triggerFont, weight: Font.Weight(css: weight)))
                    .frame(maxWidth: .infinity, alignment: .leading)
                if session.ui.hints { KeyCap(text: shape.keyName, onActive: current, probe: identifier) }
            }
            .padding(.horizontal, ToolbarMetrics.optionPaddingX)
            .padding(.vertical, ToolbarMetrics.optionPaddingY)
            .frame(
                minWidth: ToolbarMetrics.panelMinWidth - 2 * (ToolbarMetrics.panelPadding + ToolbarMetrics.border), maxWidth: .infinity,
                alignment: .leading
            )
            .modifier(ControlLook(on: current, radius: Tokens.Radius.md, lift: false, duration: Tokens.Duration.fast, probe: identifier))
        }
        .buttonStyle(PlainPress())
        .accessibilityLabel(shape.title)
        .accessibilityIdentifier(identifier)
        .accessibilityAddTraits(current ? .isSelected : [])
    }
}

/// The 15-colour palette (§14.2 item 8): 24 px swatches wrapping within
/// 244 px. Picking a colour keeps it open.
struct PaletteMenu: View {
    @ObservedObject var session: BoardSession

    private var columns: Int {
        Int((ToolbarMetrics.paletteWrap + ToolbarMetrics.paletteGap) / (ToolbarMetrics.paletteSwatch + ToolbarMetrics.paletteGap))
    }

    var body: some View {
        let rows = stride(from: 0, to: PALETTE.count, by: columns).map { Array(PALETTE[$0..<min($0 + columns, PALETTE.count)]) }
        LookProbe.note("palette-menu", [
            "gap": ToolbarMetrics.paletteGap, "wrap": ToolbarMetrics.paletteWrap, "swatch": ToolbarMetrics.paletteSwatch,
            "swatchBorder": ToolbarMetrics.paletteSwatchBorder,
        ])
        return VStack(alignment: .leading, spacing: ToolbarMetrics.paletteGap) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: ToolbarMetrics.paletteGap) {
                    ForEach(row, id: \.self) { colour in
                        Swatch(
                            colour: colour, active: session.ui.color.lowercased() == colour.lowercased(), size: ToolbarMetrics.paletteSwatch,
                            border: ToolbarMetrics.paletteSwatchBorder, identifier: "palette-\(colour)"
                        ) { session.guarded { session.engine.setColor(colour) } }
                        // Where a press can start dragging it (`ColourDragRecognizer`, spec §9.3).
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                            session.colourFrames.palette[colour.lowercased()] = $0
                        }
                    }
                }
            }
            MyColours(session: session, columns: columns)
        }
        .frame(width: ToolbarMetrics.paletteWrap, alignment: .leading)
        .modifier(PanelLook(padding: ToolbarMetrics.palettePadding, probe: "palette-menu"))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { session.colourFrames.panel = $0 }
        .onDisappear { session.colourEditor = nil }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("More colours")
        .accessibilityIdentifier("palette-menu")
    }
}

/// The "⋯" menu (§14.4): the Size, Opacity and Zoom sliders, then the tiles.
struct MoreMenu: View {
    @ObservedObject var session: BoardSession
    /// The widest the panel may be: min(460, window − 96).
    let maxWidth: CGFloat
    /// Read-only on the free plan (spec §17.8): Size, Opacity and the tiles
    /// that change the board (Add photo, Add file, Clear board) are hidden.
    var readOnly = false

    private var ui: BoardUiState { session.ui }
    private var engine: BoardEngine { session.engine }
    /// The Background panel is shown in place of the tools (spec §14.4).
    @State private var showBackground = false

    /// "Shortcuts" is for a hardware keyboard; without one it is hidden,
    /// as on the web's touch devices.
    private var hasKeyboard: Bool {
        #if DEBUG
        // `-uiTestKeyboard YES`: a simulator does not always report the Mac's keyboard.
        if UserDefaults.standard.bool(forKey: "uiTestKeyboard") { return true }
        #endif
        return GCKeyboard.coalesced != nil
    }

    /// The tiles in order. "Add photo" and "Add file" are the iPad's own
    /// (spec/platforms.md): the web takes pictures and PDFs by paste and
    /// drag only; an iPad also has its photo library and the Files app.
    private var tiles: [TileSpec] {
        var list = [
            TileSpec(icon: .locateFixed, label: "Back to start", identifier: "tile-back-to-start", hint: ui.hints ? "O" : nil) {
                engine.resetCamera()
            },
            TileSpec(icon: .sigma, label: "LaTeX", identifier: "tile-latex", on: ui.latex, tooltip: "Show LaTeX as formulas") {
                engine.toggleLatex()
            },
            TileSpec(
                icon: .pencilLine, label: "Pencil only", identifier: "tile-pencil-only", on: session.pencil.enabled,
                tooltip: "Only an Apple Pencil draws — one finger pans the board, two fingers zoom"
            ) { session.setPencilOnly(!session.pencil.enabled) },
        ]
        if !readOnly {
            // The board's paper: the Grid tile and the Background panel (spec §13).
            list.insert(
                TileSpec(icon: .grid3x3, label: "Grid", identifier: "tile-grid", on: ui.grid) {
                    engine.toggleGrid()
                    LastBackground.remember(engine.background)
                },
                at: 1
            )
            list.insert(TileSpec(icon: .wallpaper, label: Strings.current.background, identifier: "tile-background") { showBackground = true }, at: 2)
        }
        // Comment pins and the Laser (collaboration §7.3, §7.6.5), in the web's order.
        if session.comments.store != nil {
            let comments = session.comments
            if !readOnly {
                list.append(TileSpec(icon: .messageSquarePlus, label: Strings.current.comment, identifier: "tile-comment", on: comments.toolOn) {
                    session.setPageTool(comments.toolOn ? nil : .comment)
                    session.closeMenus()
                })
            }
            if !readOnly && session.teaching.canTeach {
                list.append(TileSpec(icon: .zap, label: Strings.current.laser, identifier: "tile-laser", on: session.teaching.laserOn) {
                    session.setPageTool(session.teaching.laserOn ? nil : .laser)
                    session.closeMenus()
                })
            }
            list.append(TileSpec(icon: .messageSquare, label: Strings.current.showComments, identifier: "tile-show-comments", on: comments.showComments) {
                comments.setShowComments(!comments.showComments)
            })
            list.append(TileSpec(icon: .checkCheck, label: Strings.current.showResolved, identifier: "tile-show-resolved", on: comments.showResolved) {
                comments.setShowResolved(!comments.showResolved)
            })
        }
        // Report board… (collaboration §13.1): a board someone else shares with this account.
        if let id = session.link?.id, let account = AppModel.shared.account, account.shared.isShared(id), account.library.get(id) == nil {
            list.append(TileSpec(icon: .flag, label: Strings.current.reportBoardAction, identifier: "report-board") {
                session.closeMenus()
                SafetyModel.shared.ask(report: ReportTarget(kind: .board, boardId: id))
            })
        }
        if hasKeyboard {
            list.append(TileSpec(icon: .keyboard, label: "Shortcuts", identifier: "tile-shortcuts", on: ui.hints) {
                session.closeMenus()
                engine.toggleHints()
            })
        }
        if readOnly { return list }
        list += [
            TileSpec(icon: .plus, label: "Add photo", identifier: "tile-add-photo", tooltip: "Add pictures from your photo library") {
                session.closeMenus()
                session.presentPhotos()
            },
            TileSpec(icon: .folderInput, label: "Add file", identifier: "tile-add-file", tooltip: "Add a picture or a PDF from Files") {
                session.closeMenus()
                session.presentFiles()
            },
            TileSpec(icon: .trash2, label: "Clear board", identifier: "tile-clear-board", danger: true) {
                session.closeMenus()
                session.confirmClear = true
            },
        ]
        return list
    }

    var body: some View {
        // A container of its own (not a Group, whose modifiers would land on the panel itself).
        VStack(spacing: 0) {
            if showBackground && !readOnly {
                BackgroundPanel(session: session) { showBackground = false }
            } else {
                tools
            }
        }
        .modifier(PanelLook(
            padding: ToolbarMetrics.morePadding, width: min(ToolbarMetrics.moreWidth, maxWidth), probe: "more-menu"
        ))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("More tools")
        .accessibilityIdentifier("more-menu")
    }

    private var tools: some View {
        let tiles = self.tiles
        let rows = stride(from: 0, to: tiles.count, by: MoreMenu.columns).map { Array(tiles[$0..<min($0 + MoreMenu.columns, tiles.count)]) }
        LookProbe.note("more-menu", ["gap": ToolbarMetrics.moreGap, "columns": MoreMenu.columns, "tiles": tiles.map(\.label)])
        return VStack(spacing: ToolbarMetrics.moreGap) {
            if !readOnly {
                SliderRow(
                    label: "Size", name: "Brush size", identifier: "more-size", value: jsNumberString(ui.size), hint: ui.hints ? "⌥ scroll" : nil,
                    position: Binding(get: { ui.size }, set: { next in session.guarded { engine.setSize(next) } }),
                    range: SIZE.min...SIZE.max, step: SIZE.step
                ) { editing in engine.setSliderPreview(editing) }
                SliderRow(
                    label: "Opacity", name: "Brush opacity", identifier: "more-opacity", value: "\(Int((ui.opacity * 100).rounded()))%",
                    position: Binding(
                        get: { (ui.opacity * 100).rounded() }, set: { next in session.guarded { engine.setOpacity(next / 100) } }
                    ),
                    range: (OPACITY.min * 100)...(OPACITY.max * 100), step: OPACITY.step * 100
                ) { editing in engine.setSliderPreview(editing) }
            }
            SliderRow(
                label: "Zoom", name: "Board zoom", identifier: "more-zoom", value: formatZoom(ui.zoom),
                position: Binding(
                    get: { zoomToSlider(ui.zoom) }, set: { next in session.guarded { engine.zoomAtCenter(sliderToZoom(next)) } }
                ),
                range: ZOOM_SLIDER.min...ZOOM_SLIDER.max, step: ZOOM_SLIDER.step
            ) { _ in }

            // Three to a row; the tiles of a row are as tall as its tallest
            // (a CSS grid row), and a short last row keeps the column width.
            VStack(spacing: ToolbarMetrics.tileGap) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: ToolbarMetrics.tileGap) {
                        ForEach(row, id: \.identifier) { tile in
                            Tile(spec: tile) { session.guarded(tile.action) }
                        }
                        ForEach(0..<(MoreMenu.columns - row.count), id: \.self) { _ in
                            Color.clear.frame(maxWidth: .infinity).frame(height: 1).accessibilityHidden(true)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private static let columns = 3
}

private struct SliderRow: View {
    let label: String
    let name: String
    let identifier: String
    let value: String
    var hint: String?
    @Binding var position: Double
    let range: ClosedRange<Double>
    let step: Double
    let onEditing: (Bool) -> Void

    var body: some View {
        LookProbe.note("\(identifier)-row", [
            "border": Tokens.Color.panelBorder.css, "borderWidth": ToolbarMetrics.border, "radius": Tokens.Radius.control,
            "minHeight": ToolbarMetrics.sliderRowMinHeight, "paddingX": ToolbarMetrics.sliderRowPaddingX,
            "paddingY": ToolbarMetrics.sliderRowPaddingY, "gap": ToolbarMetrics.sliderRowGap, "font": ToolbarMetrics.sliderFont,
            "weight": ToolbarMetrics.weight, "text": Tokens.Color.panelTextStrong.css, "labelEm": ToolbarMetrics.sliderLabelEm,
            "labelOpacity": ToolbarMetrics.sliderLabelOpacity, "valueWidth": ToolbarMetrics.sliderValueWidth, "valueAlign": "center",
            "figures": "tabular", "accent": Tokens.Color.accentBase.css, "hint": hint ?? "", "name": name,
        ])
        return HStack(spacing: ToolbarMetrics.sliderRowGap) {
            Text(label)
                .opacity(ToolbarMetrics.sliderLabelOpacity)
                .frame(width: ToolbarMetrics.sliderLabelEm * ToolbarMetrics.sliderFont, alignment: .leading)
                // An element the size of the column, not of the word.
                .contentShape(.accessibility, Rectangle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
                .accessibilityIdentifier("\(identifier)-label")
            Slider(value: $position, in: range, step: step, onEditingChanged: onEditing)
                .tint(Color(Tokens.Color.accentBase))
                .accessibilityLabel(name)
                .accessibilityIdentifier(identifier)
            Text(value)
                .monospacedDigit()
                .multilineTextAlignment(.center)
                .frame(width: ToolbarMetrics.sliderValueWidth, alignment: .center)
                .contentShape(.accessibility, Rectangle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(value)
                .accessibilityIdentifier("\(identifier)-value")
            if let hint {
                KeyCap(text: hint, probe: "\(identifier)-row", spoken: true)
                    .accessibilityLabel(hint)
                    .accessibilityIdentifier("\(identifier)-hint")
            }
        }
        .font(.canvas(size: ToolbarMetrics.sliderFont, weight: Font.Weight(css: ToolbarMetrics.weight)))
        .foregroundStyle(Color(Tokens.Color.panelTextStrong))
        .padding(.horizontal, ToolbarMetrics.sliderRowPaddingX + ToolbarMetrics.border)
        .padding(.vertical, ToolbarMetrics.sliderRowPaddingY + ToolbarMetrics.border)
        .frame(minHeight: ToolbarMetrics.sliderRowMinHeight)
        .overlay(
            RoundedRectangle(cornerRadius: Tokens.Radius.control).strokeBorder(Color(Tokens.Color.panelBorder), lineWidth: ToolbarMetrics.border)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(identifier)-row")
    }
}

/// What a tile of the "⋯" menu shows and does.
private struct TileSpec {
    let icon: CanvasIcon
    let label: String
    let identifier: String
    var on: Bool?
    var hint: String?
    var tooltip: String?
    var danger = false
    let action: () -> Void
}

/// A tile: an 18 px icon above a caption and, with hints on, its key.
private struct Tile: View {
    let spec: TileSpec
    let action: () -> Void

    var body: some View {
        LookProbe.note(spec.identifier, [
            "icon": spec.icon.rawValue, "iconSize": Tokens.Size.icon, "tooltip": spec.tooltip ?? spec.label, "key": spec.hint ?? "",
            "minHeight": ToolbarMetrics.tileHeight, "paddingX": ToolbarMetrics.tilePaddingX, "paddingY": ToolbarMetrics.tilePaddingY,
            "font": ToolbarMetrics.tileFont, "weight": ToolbarMetrics.weight, "danger": spec.danger,
            "hoverFill": (spec.danger ? ToolbarMetrics.dangerHover : Tokens.Color.panelHover).css,
            "hoverText": (spec.danger ? Tokens.Color.statusDangerText : Tokens.Color.panelTextStrong).css,
        ])
        return Button(action: action) {
            VStack(spacing: ToolbarMetrics.tileGap) {
                IconGlyph(icon: spec.icon)
                Text(spec.label)
                    .font(.canvas(size: ToolbarMetrics.tileFont, weight: Font.Weight(css: ToolbarMetrics.weight)))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if let hint = spec.hint { KeyCap(text: hint, probe: spec.identifier) }
            }
            .padding(.vertical, ToolbarMetrics.tilePaddingY)
            .padding(.horizontal, ToolbarMetrics.tilePaddingX)
            .frame(maxWidth: .infinity, minHeight: ToolbarMetrics.tileHeight, maxHeight: .infinity)
            .modifier(ControlLook(
                on: spec.on == true,
                hoverFill: spec.danger ? ToolbarMetrics.dangerHover : Tokens.Color.panelHover,
                hoverText: spec.danger ? Tokens.Color.statusDangerText : Tokens.Color.panelTextStrong,
                restFill: Tokens.Color.panelInset,
                probe: spec.identifier
            ))
        }
        .buttonStyle(PlainPress())
        .accessibilityLabel(spec.label)
        .accessibilityIdentifier(spec.identifier)
        .accessibilityValue(spec.on.map { $0 ? "on" : "off" } ?? "")
        .accessibilityHint(spec.tooltip ?? "")
    }
}

/// The sticker drawer (§14.5): save the selection, or place a saved one.
/// The twin of web/src/app/_components/StickerPanel.tsx.
struct StickerMenu: View {
    @ObservedObject var session: BoardSession

    private var canSave: Bool { !session.ui.selection.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { session.guarded { session.saveSelectionAsSticker() } } label: {
                HStack(spacing: 6) {
                    IconGlyph(icon: .plus, size: 14)
                    Text("Save selection as sticker").font(.canvas(size: 0.78 * 16, weight: .semibold))
                }
                .foregroundStyle(Color(canSave ? Tokens.Color.white : Tokens.Color.panelTextDisabled))
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(RoundedRectangle(cornerRadius: Tokens.Radius.control).fill(Color(canSave ? Tokens.Color.accentBase : Tokens.Color.panelInset)))
                .contentShape(Rectangle())
            }
            .buttonStyle(PlainPress())
            .disabled(!canSave)
            .accessibilityIdentifier("sticker-save")
            .accessibilityHint(canSave ? "Save the selection as a sticker" : "Select part of the board first (V)")

            if session.stickerList.isEmpty {
                Text("No stickers yet. Select part of the board with the Select tool and save it here.")
                    .font(.canvas(size: 0.74 * 16))
                    .lineSpacing(0.74 * 16 * 0.2)
                    .foregroundStyle(Color(Tokens.Color.panelTextMuted))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("sticker-empty")
            } else {
                Text("Press a sticker's number on the board to place it at the pointer.")
                    .font(.canvas(size: 0.7 * 16))
                    .lineSpacing(0.7 * 16 * 0.2)
                    .foregroundStyle(Color(Tokens.Color.panelTextMuted))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("sticker-hint")
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                        ForEach(session.stickerList, id: \.id) { sticker in
                            StickerTile(session: session, sticker: sticker)
                        }
                    }
                    .padding(.top, 6)
                    .padding(.trailing, 6)
                    .background(GeometryReader { proxy in
                        Color.clear.onChange(of: proxy.size.height, initial: true) { _, height in contentHeight = height }
                    })
                }
                .frame(maxHeight: 320)
                .fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { proxy in
                    Color.clear.onChange(of: proxy.frame(in: .global), initial: true) { _, frame in
                        session.stickerGridFrame = frame
                        gridHeight = frame.height
                    }
                })
                .onPreferenceChange(StickerTileFrames.self) { session.stickerTileFrames = $0 }
                .onChange(of: contentHeight > gridHeight + 1, initial: true) { _, scrolls in session.stickerGridScrolls = scrolls }
            }
        }
        .modifier(PanelLook(padding: ToolbarMetrics.morePadding, width: ToolbarMetrics.moreWidth, probe: "sticker-drawer"))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Stickers")
        .accessibilityIdentifier("sticker-drawer")
        // While a sticker is dragged out, the drawer fades so the board under
        // it can be seen; it still takes a drop (which cancels).
        .opacity(faded ? 0.25 : 1)
        .animation(.easeOut(duration: 0.12), value: faded)
        .onChange(of: faded) { _, now in if now { session.lastCarryFaded = true } }
        // Only installed while the drawer is open, so the frames it reads
        // are this drawer's (not cleared on disappear: a reopened drawer
        // reports them before the old one's disappearance).
        .background(StickerDragInstaller(session: session))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { session.stickerDrawerFrame = $0 }
    }

    @State private var gridHeight: CGFloat = 0
    @State private var contentHeight: CGFloat = 0
    private var faded: Bool { session.carriedSticker?.dragging == true }
}

/// One sticker: its number, a picture of it on black, and its delete button.
private struct StickerTile: View {
    @ObservedObject var session: BoardSession
    let sticker: Sticker

    var body: some View {
        Button { session.guarded { session.placeFromDrawer(sticker) } } label: {
            ZStack(alignment: .topLeading) {
                StickerThumbnail(sticker: sticker, images: session.images)
                    .padding(4)
                Text("\(sticker.number)")
                    .font(.canvas(size: 0.68 * 16, weight: .bold))
                    .foregroundStyle(Color(Tokens.Color.white))
                    .padding(.horizontal, 5)
                    .frame(minWidth: 18, minHeight: 18)
                    .background(Capsule().fill(Color(Tokens.Color.accentBase)))
                    .padding(4)
            }
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: Tokens.Radius.control)
                    .fill(Color(Tokens.Color.black))
                    .strokeBorder(Color(Tokens.Color.panelBorder), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainPress())
        .accessibilityLabel("Place sticker \(sticker.number) on the board")
        .accessibilityIdentifier("sticker-place-\(sticker.number)")
        // Where a press can start dragging it out (`StickerDragRecognizer`).
        .background(GeometryReader { proxy in
            Color.clear.preference(key: StickerTileFrames.self, value: [sticker.id: proxy.frame(in: .global)])
        })
        .overlay(alignment: .topTrailing) {
            // Always shown: there is no hover on a touch screen.
            Button { session.guarded { session.stickers.remove(sticker.id) } } label: {
                IconGlyph(icon: .x, size: 12)
                    .foregroundStyle(Color(Tokens.Color.panelText))
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(Color(Tokens.Color.panelBackground)).strokeBorder(Color(Tokens.Color.panelBorder), lineWidth: 1))
                    .contentShape(Circle())
            }
            .buttonStyle(PlainPress())
            .offset(x: 5, y: -5)
            .accessibilityLabel("Delete sticker")
            .accessibilityIdentifier("sticker-delete-\(sticker.number)")
        }
    }
}

/// A sticker's content fitted into its tile (the web's `BoardThumbnail`).
struct StickerThumbnail: View {
    let sticker: Sticker
    let images: ImageStore

    var body: some View {
        GeometryReader { proxy in
            if let picture = Self.render(sticker, images, side: min(proxy.size.width, proxy.size.height)) {
                Image(decorative: picture, scale: UIScreen.main.scale).resizable().frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
    }

    static func render(_ sticker: Sticker, _ images: ImageStore, side: Double) -> CGImage? {
        render(sticker, images, width: side, height: side)
    }

    static func render(_ sticker: Sticker, _ images: ImageStore, width: Double, height: Double) -> CGImage? {
        guard width > 0, height > 0, let bounds = contentBounds(sticker.content) else { return nil }
        let dpr = Double(UIScreen.main.scale)
        let viewport = Viewport(dpr: dpr, height: height, width: width)
        let camera = fitRect(bounds, width, height, THUMBNAIL_MARGIN, THUMBNAIL_MAX_ZOOM)
        let board = Board(images: sticker.images, strokes: sticker.strokes, texts: sticker.texts)
        guard let surface = BoardRenderer(images: images).renderFlat(BoardScene(board: board, camera: camera, grid: false, viewport: viewport))
        else { return nil }
        TextBoxPainter().draw(sticker.texts, camera: camera, dpr: dpr, in: surface.context, height: surface.height) { layoutTextBox($0) }
        return surface.makeImage()
    }
}

// ── Dragging a sticker out of the drawer (spec §11) ────────────────────
// The twin of the drag in web/src/app/_components/StickerPanel.tsx; the
// rules (tap or drag, hold in a grid that scrolls) are `StickerDrag`.

/// A sticker on its way from the drawer to the board.
struct CarriedSticker: Equatable {
    let sticker: Sticker
    /// The touch, in the window.
    var at: CGPoint
    /// Dragging (the drawer fades), not only held.
    var dragging: Bool
    /// The board's zoom: the preview has the size the sticker will have.
    let zoom: Double
}

struct StickerTileFrames: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// Puts a `StickerDragRecognizer` on the window while the drawer is open.
private struct StickerDragInstaller: UIViewRepresentable {
    let session: BoardSession

    func makeUIView(context: Context) -> InstallerView {
        let view = InstallerView()
        view.recognizer = StickerDragRecognizer(session: session)
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: InstallerView, context: Context) {}

    static func dismantleUIView(_ view: InstallerView, coordinator: ()) {
        if let recognizer = view.recognizer { recognizer.view?.removeGestureRecognizer(recognizer) }
    }

    final class InstallerView: UIView {
        var recognizer: StickerDragRecognizer?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let recognizer else { return }
            recognizer.view?.removeGestureRecognizer(recognizer)
            window?.addGestureRecognizer(recognizer)
        }
    }
}

/// Watches the window for a press on a sticker tile. A tap is left to the
/// tile's button; a drag (`StickerDrag`) takes the touch over: the
/// button and the grid's scrolling are cancelled, the preview follows the
/// touch, and a release over the board places the sticker centred there.
/// Releasing on the drawer, the toolbar or anywhere off the board cancels.
final class StickerDragRecognizer: UIGestureRecognizer {
    private weak var session: BoardSession?
    private var drag: StickerDrag?
    private var sticker: Sticker?
    private var hold: DispatchWorkItem?

    init(session: BoardSession) {
        self.session = session
        super.init(target: nil, action: nil)
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard drag == nil, touches.count == 1, event.allTouches?.count == 1, let touch = touches.first, let session,
              !session.engine.readOnly
        else {
            if drag == nil { state = .failed }
            return
        }
        let point = touch.location(in: nil)
        guard session.stickerGridFrame.contains(point),
              let id = session.stickerTileFrames.first(where: { $0.value.contains(point) })?.key,
              let sticker = session.stickerList.first(where: { $0.id == id })
        else {
            state = .failed
            return
        }
        let kind = session.palmGuard.kind(of: touch)
        let startedAt = touch.timestamp * 1000
        // A resting hand does not drag stickers out (spec §4.5).
        if kind == .touch, shouldBlockFinger(startedAt, session.palmGuard.pencilAlwaysActive ? PalmGuard.now : session.palmGuard.lastPenAt) {
            state = .failed
            return
        }
        let drag = StickerDrag(kind: kind, scrollable: session.stickerGridScrolls, start: Point(x: Double(point.x), y: Double(point.y)), startedAt: startedAt)
        self.drag = drag
        self.sticker = sticker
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
        let phaseNow = drag.move(Point(x: Double(point.x), y: Double(point.y)), touch.timestamp * 1000)
        switch phaseNow {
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
        guard let drag, let sticker, let touch = touches.first else {
            state = .failed
            return
        }
        let point = touch.location(in: nil)
        let surface = boardSurface(at: point, touch: touch)
        let held = drag.phase == .held
        switch drag.release(Point(x: Double(point.x), y: Double(point.y)), touch.timestamp * 1000, overBoard: surface != nil) {
        case .place:
            if let surface { session?.dropSticker(sticker, at: touch.location(in: surface)) }
            state = .ended
        case .cancel:
            state = .cancelled
        case .tap:
            // A long press brings no tap to the button: placed here.
            if held { session?.guarded { session?.placeFromDrawer(sticker) } }
            state = .failed
        case .none:
            state = .failed
        }
        session?.carriedSticker = nil
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        drag?.cancel()
        session?.carriedSticker = nil
        state = state == .possible ? .failed : .cancelled
    }

    override func reset() {
        super.reset()
        hold?.cancel()
        hold = nil
        drag = nil
        sticker = nil
        if session?.carriedSticker != nil { session?.carriedSticker = nil }
    }

    // The window's other watchers (the palm guard's) keep seeing touches.
    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { !(other is TouchObserver) }
    // The grid's own recognizers (its delayed-touch and button gestures fire
    // while a finger rests) must not end the press: `StickerDrag` decides,
    // and a swipe that scrolls fails it (`.scrolling`).
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

    private func carry(at point: CGPoint) {
        guard let session, let drag, let sticker, drag.showsPreview else { return }
        session.carriedSticker = CarriedSticker(
            sticker: sticker, at: point, dragging: drag.phase == .dragging, zoom: session.engine.camera.zoom
        )
    }

    /// The board view under a window point, or nil on the toolbar, a menu
    /// (the drawer itself) or outside the board.
    private func boardSurface(at point: CGPoint, touch: UITouch) -> BoardSurfaceView? {
        guard let session, !session.stickerDrawerFrame.contains(point) else { return nil }
        var view = view?.hitTest(point, with: nil)
        while let current = view {
            if let surface = current as? BoardSurfaceView {
                // SwiftUI text and panel backgrounds pass hit-testing through:
                // the toolbar is ruled out by its frame (the board's points).
                return session.toolbarFrame.contains(touch.location(in: surface)) ? nil : surface
            }
            view = current.superview
        }
        return nil
    }
}

/// The sticker under the touch while it is carried: as big as it will be on
/// the board at the current zoom, centred on the touch. Not hit-testable.
struct StickerDragPreview: View {
    let carried: CarriedSticker
    let images: ImageStore
    let session: BoardSession

    var body: some View {
        // The thumbnail keeps a margin round the content: grow the box by it.
        let grow = 1 / (1 - 2 * THUMBNAIL_MARGIN)
        let fit = { (side: Double) in CGFloat(min(2000, max(24, side * carried.zoom * grow))) }
        let size = CGSize(width: fit(carried.sticker.width), height: fit(carried.sticker.height))
        GeometryReader { proxy in
            let origin = proxy.frame(in: .global).origin
            Picture(sticker: carried.sticker, images: images, size: size)
                .frame(width: size.width, height: size.height)
                .overlay(
                    RoundedRectangle(cornerRadius: Tokens.Radius.control)
                        .strokeBorder(Color(Tokens.Color.accentFocus), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                )
                .opacity(0.85)
                .position(x: carried.at.x - origin.x, y: carried.at.y - origin.y)
                .onChange(of: carried.at, initial: true) { _, at in
                    if carried.dragging { session.lastCarryPreview = at }
                }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Rendered once per sticker and size, not on every move.
    private struct Picture: View {
        let sticker: Sticker
        let images: ImageStore
        let size: CGSize
        @State private var picture: CGImage?

        var body: some View {
            Group {
                if let picture { Image(decorative: picture, scale: UIScreen.main.scale).resizable() } else { Color.clear }
            }
            .onAppear { picture = StickerThumbnail.render(sticker, images, width: size.width, height: size.height) }
        }
    }
}
