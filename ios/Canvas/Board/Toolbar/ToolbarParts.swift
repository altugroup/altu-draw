// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import SwiftUI

// The toolbar's building blocks, styled from the generated tokens
// (spec §14.3). Sizes in rem on the web are × 16 here.

extension Color {
    /// "#rrggbb" ink colours (the palette is data, not a token colour).
    init(hex: String) {
        var value: UInt64 = 0
        Scanner(string: String(hex.dropFirst())).scanHexInt64(&value)
        self.init(.sRGB, red: Double((value >> 16) & 0xff) / 255, green: Double((value >> 8) & 0xff) / 255, blue: Double(value & 0xff) / 255)
    }
}

enum ToolbarMetrics {
    static let triggerFont = Tokens.Font.Size.control
    static let keyCapFont = Tokens.Font.Size.xs
    static let sliderFont = 0.74 * 16
    static let tileFont = 0.72 * 16
    static let chevron = 12.0
    static let toolIcon = 14.0
    static let shapeIcon = 16.0
    static let dividerHeight = 22.0
    static let dividerMargin = 4.0
    static let toolPadding = 11.0
    static let toolKeyGap = 7.0
    static let triggerPadding = 9.0
    static let triggerGap = 4.0
    static let textButtonPadding = 13.0
    static let disabledOpacity = 0.38
    static let textDisabledOpacity = 0.42
    static let swatch = 20.0
    static let swatchGap = 4.0
    static let paletteSwatch = 24.0
    static let paletteGap = 5.0
    static let paletteWrap = 244.0
    static let palettePadding = 12.0
    static let panelPadding = 6.0
    static let panelMinWidth = 160.0
    static let panelGap = 2.0
    static let panelOffset = 6.0
    static let panelEdge = 8.0
    static let moreWidth = 300.0
    static let morePadding = 8.0
    static let moreGap = 4.0
    static let tileHeight = 60.0
    static let tilePaddingX = 4.0
    static let tilePaddingY = 8.0
    static let tileGap = 4.0
    /// The 1 px border of the toolbar, a panel, a slider row and a key cap.
    /// The web's boxes are border-box: padding starts inside the border.
    static let border = 1.0
    static let hoverLift = 1.0
    static let weight = Tokens.Font.Weight.semibold
    static let optionWeight = Tokens.Font.Weight.medium
    static let optionPaddingX = 12.0
    static let optionPaddingY = 8.0
    static let optionGap = 8.0
    static let chevronStroke = 3.0
    static let swatchBorder = 2.0
    static let swatchesPadding = 4.0
    static let paletteSwatchBorder = 3.0
    static let swatchRing = 1.0
    static let swatchActiveRing = 2.0
    static let swatchHalo = 4.0
    static let keyCapMinWidth = 20.0
    static let keyCapPaddingX = 5.0
    static let keyCapPaddingY = 2.0
    static let keyCapLineHeight = 1.2
    static let keyCapWeight = Tokens.Font.Weight.extrabold
    static let keyCapActiveFill = Tokens.Color.white.opacity(0.16)
    static let keyCapActiveBorder = Tokens.Color.white.opacity(0.26)
    static let sliderRowMinHeight = 32.0
    static let sliderRowPaddingX = 10.0
    static let sliderRowPaddingY = 2.0
    static let sliderRowGap = 8.0
    static let sliderLabelEm = 4.4
    static let sliderLabelOpacity = 0.7
    static let sliderValueWidth = 44.0
    /// The danger colour at 16% (§14.4).
    static let dangerHover = Tokens.Color.statusDanger.opacity(0.16)
}

/// Background and text of a control: resting, hovered (a pointer device),
/// or on (the active tool, an open trigger, the current option).
struct ControlLook: ViewModifier {
    var on = false
    var radius = Tokens.Radius.control
    var hoverFill = Tokens.Color.panelRaised
    var hoverText = Tokens.Color.panelTextStrong
    var restFill: RGBA?
    var lift = true
    var duration = Tokens.Duration.base
    /// The identifier its look is noted under (`LookProbe`).
    var probe: String?
    @State private var hovered = false
    @ObservedObject private var forced = HoverOverride.shared
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let hover = (hovered || (probe != nil && forced.identifier == probe)) && enabled
        let fill: RGBA? = on ? Tokens.Color.accentBase : hover ? hoverFill : restFill
        let text: RGBA = on ? Tokens.Color.white : hover ? hoverText : Tokens.Color.panelText
        let raised = hover && lift ? ToolbarMetrics.hoverLift : 0
        let reduced = Motion.reduced(reduceMotion)
        if let probe {
            LookProbe.note("\(probe).look", [
                "fill": fill?.css ?? "transparent", "text": text.css, "radius": radius, "lift": raised, "hovered": hover,
                "transition": Motion.duration(duration, reduced: reduced), "transitions": "background, colour, transform",
            ])
        }
        return content
            .foregroundStyle(Color(text))
            .background(RoundedRectangle(cornerRadius: radius).fill(fill.map { Color($0) } ?? .clear))
            // The whole control takes the press, clear background included.
            // (A plain rectangle: a rounded one hit-tested 25 px too wide
            // on the left here, so a press on one tool chose the next.)
            .contentShape(Rectangle())
            .offset(y: -raised)
            .onHover { hovered = $0 }
            .animation(Motion.ease(duration, reduced: reduced), value: on)
            .animation(Motion.ease(duration, reduced: reduced), value: hover)
    }
}

/// No pressed dimming of its own: the look is `ControlLook`'s.
struct PlainPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.8 : 1)
    }
}

struct IconGlyph: View {
    let icon: CanvasIcon
    var size = Tokens.Size.icon

    /// The stroke width the generated icons are drawn with, in the icon's
    /// 24 units (spec/icons → Icons.xcassets).
    static let stroke = Tokens.Icon.strokeWidth

    var body: some View {
        Image(icon).resizable().renderingMode(.template).frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// A 34 × 34 icon button (§14.3).
struct IconButton: View {
    let icon: CanvasIcon
    let label: String
    let identifier: String
    var expanded = false
    var disabled = false
    /// The web's tooltip, when it says more than the name.
    var tooltip: String?
    /// A 7 px dot at the icon's top-right corner (the account button's).
    var badge: RGBA?
    let action: () -> Void

    var body: some View {
        LookProbe.note(identifier, [
            "icon": icon.rawValue, "iconSize": Tokens.Size.icon, "iconStroke": IconGlyph.stroke, "tooltip": tooltip ?? label,
            "size": Tokens.Size.toolbarButton, "opacity": disabled ? ToolbarMetrics.disabledOpacity : 1,
            "dot": badge?.css ?? "", "dotSize": badge == nil ? 0.0 : 7.0,
        ])
        return Button(action: action) {
            IconGlyph(icon: icon)
                .overlay(alignment: .topTrailing) {
                    if let badge {
                        Circle().fill(Color(badge)).frame(width: 7, height: 7)
                            .background(Circle().fill(Color(Tokens.Color.panelBackground)).padding(-2))
                            .offset(x: 3, y: -2)
                    }
                }
                .frame(width: Tokens.Size.toolbarButton, height: Tokens.Size.toolbarButton)
                .modifier(ControlLook(on: expanded, probe: identifier))
        }
        .buttonStyle(PlainPress())
        .disabled(disabled)
        .opacity(disabled ? ToolbarMetrics.disabledOpacity : 1)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
        .accessibilityValue(expanded ? "expanded" : "")
        .accessibilityHint(tooltip ?? "")
    }
}

struct ToolbarDivider: View {
    var body: some View {
        LookProbe.note("toolbar-divider", [
            "width": 1.0, "height": ToolbarMetrics.dividerHeight, "margin": ToolbarMetrics.dividerMargin, "fill": Tokens.Color.panelBorder.css,
        ])
        return Rectangle()
            .fill(Color(Tokens.Color.panelBorder))
            .frame(width: 1, height: ToolbarMetrics.dividerHeight)
            .padding(.horizontal, ToolbarMetrics.dividerMargin)
            .accessibilityHidden(true)
    }
}

/// A key cap (§14.7): at least 20 px wide, upper case, 1 px border.
struct KeyCap: View {
    let text: String
    var onActive = false
    /// The identifier its look is noted under (`LookProbe`).
    var probe: String?
    /// Read out by VoiceOver (a hint that is not on a button of its own).
    var spoken = false

    var body: some View {
        let fill = onActive ? ToolbarMetrics.keyCapActiveFill : Tokens.Color.panelRaised
        let border = onActive ? ToolbarMetrics.keyCapActiveBorder : Tokens.Color.panelBorder
        let colour = onActive ? Tokens.Color.white : Tokens.Color.panelText
        if let probe {
            LookProbe.note("\(probe).cap", [
                "text": text, "minWidth": ToolbarMetrics.keyCapMinWidth, "paddingX": ToolbarMetrics.keyCapPaddingX,
                "paddingY": ToolbarMetrics.keyCapPaddingY, "border": border.css, "borderWidth": ToolbarMetrics.border,
                "radius": Tokens.Radius.sm, "fill": fill.css, "colour": colour.css, "weight": ToolbarMetrics.keyCapWeight,
                "font": ToolbarMetrics.keyCapFont, "case": "upper",
            ])
        }
        return Text(text)
            .font(.canvas(size: ToolbarMetrics.keyCapFont, weight: Font.Weight(css: ToolbarMetrics.keyCapWeight)))
            .textCase(.uppercase)
            .lineHeight(ToolbarMetrics.keyCapLineHeight, size: ToolbarMetrics.keyCapFont)
            .foregroundStyle(Color(colour))
            .padding(.horizontal, ToolbarMetrics.keyCapPaddingX + ToolbarMetrics.border)
            .padding(.vertical, ToolbarMetrics.keyCapPaddingY + ToolbarMetrics.border)
            .frame(minWidth: ToolbarMetrics.keyCapMinWidth)
            .background(RoundedRectangle(cornerRadius: Tokens.Radius.sm).fill(Color(fill)))
            .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.sm).strokeBorder(Color(border), lineWidth: ToolbarMetrics.border))
            .accessibilityHidden(!spoken)
    }
}

/// A button of the Tools group: a 14 px icon and, with hints on, its key.
struct ToolButton: View {
    let icon: CanvasIcon
    let label: String
    let keyName: String
    let identifier: String
    let active: Bool
    let hints: Bool
    var disabled = false
    var hint: String?
    let action: () -> Void

    var body: some View {
        let tooltip = hint ?? "\(label) (\(keyName))"
        LookProbe.note(identifier, [
            "icon": icon.rawValue, "iconSize": ToolbarMetrics.toolIcon, "iconStroke": IconGlyph.stroke, "tooltip": tooltip,
            "key": hints ? keyName : "", "padding": ToolbarMetrics.toolPadding, "keyGap": ToolbarMetrics.toolKeyGap,
            "minHeight": Tokens.Size.toolbarButton, "weight": ToolbarMetrics.weight,
        ])
        return Button(action: action) {
            HStack(spacing: ToolbarMetrics.toolKeyGap) {
                IconGlyph(icon: icon, size: ToolbarMetrics.toolIcon)
                if hints { KeyCap(text: keyName, onActive: active, probe: identifier) }
            }
            .font(.canvas(size: Tokens.Font.Size.control, weight: Font.Weight(css: ToolbarMetrics.weight)))
            .padding(.horizontal, ToolbarMetrics.toolPadding)
            .frame(minHeight: Tokens.Size.toolbarButton)
            .modifier(ControlLook(on: active, probe: identifier))
        }
        .buttonStyle(PlainPress())
        .disabled(disabled)
        .opacity(disabled ? ToolbarMetrics.disabledOpacity : 1)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
        .accessibilityValue(active ? "on" : "off")
        .accessibilityHint(tooltip)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// A text button (Layer down, Layer up, Cancel).
struct TextButton: View {
    let title: String
    let identifier: String
    var keyName: String?
    var disabled = false
    /// The web's tooltip.
    var tooltip: String?
    /// A 7 px dot at the icon's top-right corner (the account button's).
    var badge: RGBA?
    let action: () -> Void

    var body: some View {
        LookProbe.note(identifier, ["tooltip": tooltip ?? "", "key": keyName ?? ""])
        return Button(action: action) {
            HStack(spacing: ToolbarMetrics.toolKeyGap) {
                Text(title).font(.canvas(size: ToolbarMetrics.triggerFont, weight: Font.Weight(css: ToolbarMetrics.weight)))
                if let keyName { KeyCap(text: keyName, probe: identifier) }
            }
            .padding(.horizontal, ToolbarMetrics.textButtonPadding)
            .frame(minHeight: Tokens.Size.toolbarButton)
            .modifier(ControlLook(probe: identifier))
        }
        .buttonStyle(PlainPress())
        .disabled(disabled)
        .opacity(disabled ? ToolbarMetrics.textDisabledOpacity : 1)
        .accessibilityIdentifier(identifier)
        .accessibilityHint(tooltip ?? "")
    }
}

/// The dropdown's chevron (lucide chevron-down): 24 units, stroke 3.
struct ChevronIcon: View {
    var size = ToolbarMetrics.chevron

    var body: some View {
        Path { path in
            let unit = size / 24
            path.move(to: CGPoint(x: 6 * unit, y: 9 * unit))
            path.addLine(to: CGPoint(x: 12 * unit, y: 15 * unit))
            path.addLine(to: CGPoint(x: 18 * unit, y: 9 * unit))
        }
        .stroke(style: StrokeStyle(lineWidth: ToolbarMetrics.chevronStroke * size / 24, lineCap: .round, lineJoin: .round))
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The right triangle's icon: a 24-unit outline with the right angle at the
/// bottom left, stroke 2.6, round joins (§14.2).
struct RightTriangleIcon: View {
    var size: Double

    var body: some View {
        Path { path in
            let unit = size / 24
            path.move(to: CGPoint(x: 5 * unit, y: 4 * unit))
            path.addLine(to: CGPoint(x: 5 * unit, y: 20 * unit))
            path.addLine(to: CGPoint(x: 20 * unit, y: 20 * unit))
            path.closeSubpath()
        }
        .stroke(style: StrokeStyle(lineWidth: Tokens.Icon.strokeWidth * size / 24, lineCap: .round, lineJoin: .round))
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct ShapeGlyph: View {
    let shape: ShapeChoice
    var size = ToolbarMetrics.shapeIcon

    var body: some View {
        switch shape {
        case .freehand: IconGlyph(icon: .pencil, size: size)
        case .line: IconGlyph(icon: .minus, size: size)
        case .square: IconGlyph(icon: .square, size: size)
        case .circle: IconGlyph(icon: .circle, size: size)
        case .triangle: IconGlyph(icon: .triangle, size: size)
        case .rightTriangle: RightTriangleIcon(size: size)
        }
    }
}

extension ShapeChoice {
    var title: String {
        switch self {
        case .freehand: return "Freehand"
        case .line: return "Line"
        case .square: return "Square"
        case .circle: return "Circle"
        case .triangle: return "Triangle"
        case .rightTriangle: return "Right Triangle"
        }
    }

    var keyName: String {
        switch self {
        case .freehand: return "F"
        case .line: return "L"
        case .square: return "S"
        case .circle: return "C"
        case .triangle: return "G"
        case .rightTriangle: return "R"
        }
    }
}

/// A colour swatch: a circle with a panel-coloured border and a 1 px ring;
/// the active one has the 2 px accent ring and the 4 px halo (§14.3). The
/// rings are outside the swatch's own size, as a CSS box-shadow is.
/// Whether the open board's background is light (spec §13): swatches of the
/// default white ink are then shown in the near-black it is drawn in.
private struct LightBoardKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var lightBoard: Bool {
        get { self[LightBoardKey.self] }
        set { self[LightBoardKey.self] = newValue }
    }
}

struct Swatch: View {
    let colour: String
    let active: Bool
    let size: Double
    let border: Double
    let identifier: String
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.lightBoard) private var lightBoard

    var body: some View {
        let ring = active ? Tokens.Color.accentBase : Tokens.Color.panelBorder
        let ringWidth = active ? ToolbarMetrics.swatchActiveRing : ToolbarMetrics.swatchRing
        let reduced = Motion.reduced(reduceMotion)
        LookProbe.note(identifier, [
            "size": size, "border": border, "borderColour": Tokens.Color.panelBackground.css, "ring": ring.css, "ringWidth": ringWidth,
            "halo": active ? Tokens.Color.accentRing.css : "", "haloWidth": active ? ToolbarMetrics.swatchHalo : 0,
            "transition": Motion.duration(Tokens.Duration.base, reduced: reduced),
            "fill": shownInk(colour, lightBoard),
        ])
        return Button(action: action) {
            Circle()
                .fill(Color(hex: shownInk(colour, lightBoard)))
                .frame(width: size - 2 * border, height: size - 2 * border)
                .padding(border)
                .background(Circle().fill(Color(Tokens.Color.panelBackground)))
        }
        .buttonStyle(PlainPress())
        .accessibilityLabel("Use \(colour)")
        .accessibilityIdentifier(identifier)
        .accessibilityValue(active ? "on" : "off")
        .accessibilityAddTraits(active ? .isSelected : [])
        // The rings are strokes on the swatch's edge, the outer half of each
        // showing: they take no room, as a CSS box-shadow takes none. They
        // are behind the button, after its accessibility: the button's frame
        // (what VoiceOver and the tests see) is the swatch.
        .background(
            ZStack {
                Circle().stroke(active ? Color(Tokens.Color.accentRing) : .clear, lineWidth: 2 * ToolbarMetrics.swatchHalo)
                Circle().stroke(Color(ring), lineWidth: 2 * ringWidth)
            }
            .animation(Motion.ease(Tokens.Duration.base, reduced: reduced), value: active)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        )
    }
}

/// The look of a dropdown or popover panel (§14.8): the 1 px border, then
/// the padding inside it.
struct PanelLook: ViewModifier {
    var padding = ToolbarMetrics.panelPadding
    /// The panel's width, border included.
    var width: Double?
    var minWidth: Double?
    /// The identifier its look is noted under (`LookProbe`).
    var probe: String?

    func body(content: Content) -> some View {
        if let probe {
            LookProbe.note("\(probe).panel", [
                "fill": Tokens.Color.panelBackground.css, "border": Tokens.Color.panelBorder.css, "borderWidth": ToolbarMetrics.border,
                "radius": Tokens.Radius.panel, "padding": padding, "shadow": Tokens.Shadow.panel.css, "text": Tokens.Color.panelText.css,
                "minWidth": minWidth ?? 0, "width": width ?? 0,
            ])
        }
        return content
            .padding(padding + ToolbarMetrics.border)
            .frame(width: width.map { CGFloat($0) })
            .frame(minWidth: minWidth.map { CGFloat($0) }, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Tokens.Radius.panel)
                    .fill(Color(Tokens.Color.panelBackground))
                    .strokeBorder(Color(Tokens.Color.panelBorder), lineWidth: ToolbarMetrics.border)
            )
            .shadow(Tokens.Shadow.panel)
    }
}

/// Where each menu's trigger is, in the board screen's space.
struct TriggerFrames: PreferenceKey {
    static var defaultValue: [ToolbarMenu: CGRect] = [:]

    static func reduce(value: inout [ToolbarMenu: CGRect], nextValue: () -> [ToolbarMenu: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

extension View {
    func menuTrigger(_ menu: ToolbarMenu) -> some View {
        background(GeometryReader { proxy in
            Color.clear.preference(key: TriggerFrames.self, value: [menu: proxy.frame(in: .named("board-screen"))])
        })
    }
}
