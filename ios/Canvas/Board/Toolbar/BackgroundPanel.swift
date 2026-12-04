// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasRender
import SwiftUI
import UIKit

/// The last background chosen on this device (spec §13, §20): new boards
/// start with it. `canvas.lastBackground` in UserDefaults, as JSON in the
/// web's shape (web/src/app/_lib/board/lastBackground.ts). Kept on sign-out.
enum LastBackground {
    static let key = "canvas.lastBackground"

    static func read(_ defaults: UserDefaults = .standard) -> BoardBackground? {
        guard let text = defaults.string(forKey: key) else { return nil }
        return parseBackground(Data(text.utf8))
    }

    static func remember(_ background: BoardBackground, _ defaults: UserDefaults = .standard) {
        defaults.set(String(decoding: backgroundJSON(background), as: UTF8.self), forKey: key)
    }

    /// What a new board stores: the last choice, or nothing when that is the default.
    static func forNewBoard(_ defaults: UserDefaults = .standard) -> BoardBackground? {
        guard let last = read(defaults), !sameBackground(last, DEFAULT_BACKGROUND) else { return nil }
        return last
    }
}

/// `#rgb` / `#rrggbb` (with or without `#`) → lower-case `#rrggbb`, else nil
/// (the web panel's `normalizeHex`).
func normalizeHex(_ input: String) -> String? {
    let text = input.trimmingCharacters(in: .whitespaces)
    guard let rgb = backgroundRgb(text.hasPrefix("#") ? text : "#\(text)") else { return nil }
    return "#" + rgb.map { String(format: "%02x", $0) }.joined()
}

/// The paper choices, in panel order: Blank, then the patterns.
private enum PaperChoice: Hashable {
    case blank
    case pattern(BackgroundPattern)

    static let all: [PaperChoice] = [.blank] + BackgroundPattern.allCases.map { .pattern($0) }

    var name: String {
        switch self {
        case .blank: return "blank"
        case .pattern(let pattern): return pattern.rawValue
        }
    }

    func label(_ t: Strings) -> String {
        switch self {
        case .blank: return t.backgroundBlank
        case .pattern(.square): return t.backgroundSquare
        case .pattern(.dot): return t.backgroundDot
        case .pattern(.lined): return t.backgroundLined
        case .pattern(.graph): return t.backgroundGraph
        case .pattern(.isometric): return t.backgroundIsometric
        }
    }
}

/// The Background panel of the "⋯" menu (spec §14.4): the paper, its colour
/// and the grid controls. Every change goes to the board at once (saved and
/// synced, not an undo step) and becomes this device's choice for new
/// boards. The twin of web/src/app/_components/board/toolbar/BackgroundPanel.tsx.
struct BackgroundPanel: View {
    @ObservedObject var session: BoardSession
    let onBack: () -> Void
    @State private var hex = ""
    @FocusState private var hexFocused: Bool

    private var t: Strings { Strings.current }
    private var background: BoardBackground { session.background }

    private func apply(_ change: (inout BoardBackground) -> Void) {
        var next = session.engine.background
        change(&next)
        session.guarded {
            if session.engine.setBackground(next) { LastBackground.remember(session.engine.background) }
        }
    }

    private func commitHex() {
        if let next = normalizeHex(hex) { apply { $0.color = next } } else { hex = background.color.lowercased() }
    }

    var body: some View {
        let color = background.color.lowercased()
        let presetIndex = BACKGROUND_PRESETS.firstIndex { $0.lowercased() == color }
        let presetLabels = [t.backgroundBlack, t.backgroundNavy, t.backgroundWhite, t.backgroundCream]
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Button(action: onBack) {
                    IconGlyph(icon: .chevronRight).rotationEffect(.degrees(180)).frame(width: 30, height: 30)
                }
                .buttonStyle(PlainPress())
                .accessibilityLabel(t.backgroundBack)
                .accessibilityIdentifier("background-back")
                Text(t.background)
                    .font(.canvas(size: 0.82 * 16, weight: .bold))
                    .foregroundStyle(Color(Tokens.Color.panelTextStrong))
            }

            sectionLabel(t.backgroundPaper)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
                ForEach(PaperChoice.all, id: \.self) { paper in
                    paperButton(paper)
                }
            }

            sectionLabel(t.backgroundColour)
            HStack(spacing: 6) {
                ForEach(Array(BACKGROUND_PRESETS.enumerated()), id: \.offset) { index, preset in
                    Button { apply { $0.color = preset } } label: {
                        Circle().fill(Color(hex: preset)).frame(width: 22, height: 22).padding(2)
                            .background(Circle().fill(Color(Tokens.Color.panelBackground)))
                    }
                    .buttonStyle(PlainPress())
                    .background(ring(index == presetIndex))
                    .accessibilityLabel(presetLabels[index])
                    .accessibilityIdentifier("background-colour-\(index)")
                    .accessibilityValue(index == presetIndex ? "on" : "off")
                    .accessibilityAddTraits(index == presetIndex ? .isSelected : [])
                }
                ColorPicker(
                    t.backgroundCustom,
                    selection: Binding(
                        get: { Color(hex: normalizeHex(color) ?? "#000000") },
                        set: { next in if let hex = hexOf(next) { apply { $0.color = hex } } }
                    ),
                    supportsOpacity: false
                )
                .labelsHidden()
                .frame(width: 26, height: 26)
                .background(ring(presetIndex == nil))
                .accessibilityLabel(t.backgroundCustom)
                .accessibilityIdentifier("background-custom")
                TextField(t.backgroundHex, text: $hex)
                    .font(.canvas(size: 0.74 * 16, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Color(Tokens.Color.panelTextStrong))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($hexFocused)
                    .onSubmit(commitHex)
                    .padding(.horizontal, 8)
                    .frame(width: 84, height: 28)
                    .background(RoundedRectangle(cornerRadius: Tokens.Radius.control).fill(Color(Tokens.Color.panelInset)))
                    .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.control).strokeBorder(Color(Tokens.Color.panelBorder)))
                    .accessibilityLabel(t.backgroundHex)
                    .accessibilityIdentifier("background-hex")
            }

            if background.grid {
                segmentRow(t.backgroundSpacing, identifier: "background-spacing") {
                    ForEach(Array(BackgroundSpacing.allCases.enumerated()), id: \.offset) { index, spacing in
                        segment(
                            [t.backgroundSmall, t.backgroundMedium, t.backgroundLarge][index], on: background.spacing == spacing,
                            identifier: "spacing-\(spacing.rawValue)"
                        ) { apply { $0.spacing = spacing } }
                    }
                }
                segmentRow(t.backgroundLines, identifier: "background-lines") {
                    ForEach(Array(LINE_OPACITY_STEPS.enumerated()), id: \.offset) { index, opacity in
                        segment(
                            [t.backgroundFaint, t.backgroundNormal, t.backgroundStrong][index], on: background.lineOpacity == opacity,
                            identifier: "lines-\(index)"
                        ) { apply { $0.lineOpacity = opacity } }
                    }
                }
                if background.pattern == .lined {
                    toggle(t.backgroundMargin, on: background.margin, identifier: "background-margin") { apply { $0.margin.toggle() } }
                } else {
                    toggle(t.backgroundMajor, on: background.major, identifier: "background-major") { apply { $0.major.toggle() } }
                }
            }

            Text(t.backgroundNote)
                .font(.canvas(size: 0.7 * 16, weight: .medium))
                .foregroundStyle(Color(Tokens.Color.panelTextMuted))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(Color(Tokens.Color.panelText))
        .onAppear { hex = color }
        .onChange(of: color) { _, next in if !hexFocused { hex = next } }
        .onChange(of: hexFocused) { _, focused in if !focused { commitHex() } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("background-panel")
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.canvas(size: 0.68 * 16, weight: .bold))
            .tracking(0.04 * 0.68 * 16)
            .foregroundStyle(Color(Tokens.Color.panelTextMuted))
    }

    private func ring(_ on: Bool) -> some View {
        ZStack {
            Circle().stroke(on ? Color(Tokens.Color.accentRing) : .clear, lineWidth: 8)
            Circle().stroke(on ? Color(Tokens.Color.accentBase) : Color(Tokens.Color.panelBorder), lineWidth: on ? 4 : 2)
        }
        .allowsHitTesting(false)
    }

    private func paperButton(_ paper: PaperChoice) -> some View {
        let on: Bool
        var shown = background
        switch paper {
        case .blank:
            on = !background.grid
            shown.grid = false
        case .pattern(let pattern):
            on = background.grid && background.pattern == pattern
            shown.grid = true
            shown.pattern = pattern
        }
        return Button {
            switch paper {
            case .blank: apply { $0.grid = false }
            case .pattern(let pattern):
                apply {
                    $0.grid = true
                    $0.pattern = pattern
                }
            }
        } label: {
            VStack(spacing: 4) {
                PaperPreview(background: shown)
                    .frame(height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.sm))
                    .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.sm).strokeBorder(Color(Tokens.Color.panelBorder)))
                Text(paper.label(t)).font(.canvas(size: 0.7 * 16, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 4)
            .padding(.top, 5)
            .padding(.bottom, 6)
            .modifier(ControlLook(on: on, radius: Tokens.Radius.control, restFill: Tokens.Color.panelInset, lift: false))
        }
        .buttonStyle(PlainPress())
        .accessibilityLabel(paper.label(t))
        .accessibilityIdentifier("paper-\(paper.name)")
        .accessibilityValue(on ? "on" : "off")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func segmentRow<Content: View>(_ label: String, identifier: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.canvas(size: 0.74 * 16, weight: .semibold)).opacity(0.7).frame(width: 4.6 * 0.74 * 16, alignment: .leading)
            HStack(spacing: 2) { content() }
                .padding(2)
                .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.control).strokeBorder(Color(Tokens.Color.panelBorder)))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(identifier)
        }
    }

    private func segment(_ label: String, on: Bool, identifier: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.canvas(size: 0.74 * 16, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, minHeight: 28)
                .modifier(ControlLook(on: on, radius: Tokens.Radius.md, lift: false))
        }
        .buttonStyle(PlainPress())
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
        .accessibilityValue(on ? "on" : "off")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func toggle(_ label: String, on: Bool, identifier: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.canvas(size: 0.74 * 16, weight: .semibold))
                .padding(.horizontal, 10)
                .frame(minHeight: 28)
                .modifier(ControlLook(on: on, radius: Tokens.Radius.md, restFill: Tokens.Color.panelInset, lift: false))
        }
        .buttonStyle(PlainPress())
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
        .accessibilityValue(on ? "on" : "off")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func hexOf(_ color: Color) -> String? {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        func byte(_ c: CGFloat) -> Int { Int((min(1, max(0, c)) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", byte(r), byte(g), byte(b))
    }
}

/// A small picture of a paper, drawn by the board's own pattern code: about
/// 14 px between the finest lines, whatever the spacing.
private struct PaperPreview: View {
    let background: BoardBackground

    var body: some View {
        GeometryReader { proxy in
            if let image = render(width: Double(proxy.size.width), height: Double(proxy.size.height)) {
                Image(decorative: image, scale: UIScreen.main.scale).resizable()
            }
        }
        .accessibilityHidden(true)
    }

    private func render(width: Double, height: Double) -> CGImage? {
        guard width > 0, height > 0 else { return nil }
        let viewport = Viewport(dpr: Double(UIScreen.main.scale), height: height, width: width)
        let camera = Camera(x: 0.5, y: 0.5, zoom: 14 / patternSpacing(background))
        let scene = BoardScene(board: Board(background: background), camera: camera, grid: true, viewport: viewport)
        return BoardRenderer().render(.board, scene)?.makeImage()
    }
}
