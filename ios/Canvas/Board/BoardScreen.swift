// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasRender
import SwiftUI

/// A board on screen: the canvas edge to edge, the toolbar floating over it
/// (spec §14.1), its menus, and the notice cards (§19).
struct BoardScreen: View {
    @StateObject private var session: BoardSession
    private let onClose: (() -> Void)?
    /// Read-only on the free plan (spec §17.8), and whether saves the server
    /// refused for that reason are on this device only.
    private let readOnly: Bool
    private let unsynced: Bool
    /// A shared board's Share button, banner and chip (collaboration §1.6, §8).
    private let shared: BoardShareChrome?
    @State private var triggers: [ToolbarMenu: CGRect] = [:]
    /// The overview of where everyone is (collaboration §6.1).
    @State private var overview = false
    @Environment(\.scenePhase) private var scenePhase
    /// The page layout question takes taps (spec §10.3).
    @ObservedObject private var importLayouts = ImportLayoutSettings.shared

    init(
        session: @autoclosure @escaping () -> BoardSession, onClose: (() -> Void)? = nil, readOnly: Bool = false, unsynced: Bool = false,
        shared: BoardShareChrome? = nil
    ) {
        // The engine is read-only from the start (the web sets it when it
        // makes the engine); `onChange` below follows the plan from then on.
        _session = StateObject(wrappedValue: BoardScreen.opened(session(), readOnly: readOnly))
        self.onClose = onClose
        self.readOnly = readOnly
        self.unsynced = unsynced
        self.shared = shared
    }

    private static func opened(_ session: BoardSession, readOnly: Bool) -> BoardSession {
        session.setReadOnly(readOnly)
        return session
    }

    var body: some View {
        GeometryReader { proxy in
            let insets = proxy.safeAreaInsets
            let size = CGSize(
                width: proxy.size.width + insets.leading + insets.trailing, height: proxy.size.height + insets.top + insets.bottom
            )
            ZStack(alignment: .topLeading) {
                BoardCanvas(session: session)
                // Comment pins over the board, under the toolbar (collaboration §7.6.5).
                if session.comments.store != nil { CommentLayer(session: session, comments: session.comments, size: size) }

                VStack(spacing: 8) {
                    BoardToolbar(
                        session: session,
                        onAllCanvases: onClose.map { close in
                            {
                                // Leaving the board (§17.4): saved at once, then let go.
                                session.close()
                                close()
                            }
                        },
                        maxWidth: size.width - 24,
                        readOnly: readOnly,
                        extra: shared.map { chrome in
                            AnyView(HStack(spacing: Tokens.Size.toolbarGap) {
                                PeopleStack(session: session)
                                if let extra = chrome.extra { extra }
                            })
                        },
                        readOnlyLabel: shared?.readOnlyLabel
                    )
                    // The grips of a text box or picture stay out from under it (issue #9).
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("board-screen")) } action: { session.toolbarFrame = $0 }
                    if let notice = shared?.notice {
                        SharedBanner(width: min(520, size.width - 24)) { notice }
                    } else if readOnly || unsynced { ReadOnlyBanner(readOnly: readOnly, unsynced: unsynced, width: min(520, size.width - 24)) }
                    if session.confirmClear && !readOnly { ConfirmClearBar(session: session) }
                    if shared != nil { FollowChip(teaching: session.teaching) }
                }
                .frame(width: size.width, alignment: .top)
                .padding(.top, max(Tokens.Size.toolbarTop, insets.top))

                if let menu = session.openMenu, let trigger = triggers[menu] {
                    MenuPlacement(trigger: trigger, window: size, insets: insets) {
                        switch menu {
                        case .shape: ShapeMenu(session: session)
                        case .palette: PaletteMenu(session: session)
                        case .stickers: StickerMenu(session: session)
                        case .more: MoreMenu(session: session, maxWidth: min(460, size.width - 96), readOnly: readOnly)
                        case .account: AccountPanel(windowWidth: size.width, boardId: session.link?.id) { session.openMenu = nil }
                        case .people: PeopleMenu(session: session) { overview = true }
                        case .react: ReactMenu(session: session)
                        }
                    }
                }

                // "Where is everyone" (collaboration §6.1), under the toolbar at the right.
                if overview {
                    OverviewPanel(session: session) { overview = false }
                        .padding(.top, max(Tokens.Size.toolbarTop, insets.top) + Tokens.Size.toolbarButton + 24)
                        .padding(.trailing, 12 + insets.trailing)
                        .frame(width: size.width, height: size.height, alignment: .topTrailing)
                }

                // A sticker being dragged out of the drawer (spec §11).
                if let carried = session.carriedSticker {
                    StickerDragPreview(carried: carried, images: session.images, session: session)
                        .frame(width: size.width, height: size.height)
                }
                // A colour being dragged, and the trash under the toolbar (spec §9.3).
                if session.carriedColour != nil {
                    ColourDragOverlay(session: session).frame(width: size.width, height: size.height)
                }

                NoticeStack(session: session, insets: insets)
                    .frame(width: size.width, height: size.height, alignment: .bottomLeading)
                    .allowsHitTesting(
                        session.ui.notice != nil || importLayouts.asking || session.ui.importError != nil || !session.ui.importWarnings.isEmpty
                    )
            }
            // On light paper, the default white ink swatch is shown near-black (spec §13).
            .environment(\.lightBoard, isLightColor(session.background.color))
            .coordinateSpace(name: "board-screen")
            .background(ColourDragInstaller(session: session))
            .onPreferenceChange(TriggerFrames.self) { triggers = $0 }
            .ignoresSafeArea()
        }
        .background(Color.black)
        #if DEBUG
        // Outside the board's own layout, which ignores the keyboard: the
        // bridge's controls stay above a software keyboard, where a test
        // can reach them while a text box is being edited.
        .overlay(alignment: .bottomTrailing) {
            if UITestBridge.isOn { UITestBridgeView(session: session).ignoresSafeArea(.container) }
        }
        #endif
        .toolbar(.hidden, for: .navigationBar)
        .statusBarHidden(false)
        // A stroke may start at the very edge: the system's edge gestures
        // wait for a second swipe.
        .defersSystemGestures(on: .all)
        .preferredColorScheme(.dark)
        .onChange(of: scenePhase) { _, phase in
            // Leaving the foreground: save at once, an open stroke included.
            if phase != .active { session.saveNow() }
        }
        // The plan can change while the board is open (the subscription
        // ends, or the account subscribes): the engine follows at once.
        .onAppear { session.setReadOnly(readOnly) }
        .onChange(of: readOnly) { _, next in session.setReadOnly(next) }
        .onDisappear {
            session.close()
            // Leaving while asking: the import goes on without storing a choice.
            importLayouts.cancelAsk()
        }
        // The screen stays awake while the board is showing (spec §17.9).
        .keepsScreenAwake()
    }
}

/// What a shared board adds to the board screen (the web's `share` prop of CanvasBoard).
struct BoardShareChrome {
    var extra: AnyView?
    var notice: AnyView?
    var readOnlyLabel: String?
}

/// The banner under the toolbar of a shared board (collaboration §1.1, §3.2, §8.2).
private struct SharedBanner<Content: View>: View {
    let width: Double
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8, content: content)
            .font(.canvas(size: ToolbarMetrics.triggerFont))
            .foregroundStyle(Color(Tokens.Color.panelTextStrong))
            .frame(width: width - 2 * 13, alignment: .leading)
            .padding(.horizontal, 13)
            .padding(.vertical, 11)
            .background(
                RoundedRectangle(cornerRadius: Tokens.Radius.panel)
                    .fill(Color(Tokens.Color.panelBackground))
                    .strokeBorder(Color(Tokens.Color.panelBorder), lineWidth: 1)
            )
            .shadow(Tokens.Shadow.panel)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("share-banner")
    }
}

/// The banner under the toolbar of a board that is read-only on the free
/// plan (spec §17.8; the web's `.readOnly`). The server refuses changes to
/// such a board (PT403) whatever the app does, and the board itself refuses
/// edits (`BoardEngine.setReadOnly`). Subscribe opens the paywall; Export
/// opens the settings at "Export", where the boards can be taken out.
private struct ReadOnlyBanner: View {
    let readOnly: Bool
    let unsynced: Bool
    let width: Double
    private let strings = Strings.current

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if readOnly { line(strings.readOnlyBanner).accessibilityIdentifier("read-only-text") }
            if unsynced { line(strings.readOnlyUnsynced).accessibilityIdentifier("read-only-unsynced") }
            HStack(spacing: 6) {
                Button { AppModel.shared.openPaywall(.settings) } label: {
                    Text(strings.readOnlySubscribe)
                        .font(.canvas(size: ToolbarMetrics.triggerFont, weight: .bold))
                        .foregroundStyle(Color(Tokens.Color.white))
                        .padding(.horizontal, ToolbarMetrics.textButtonPadding)
                        .frame(minHeight: Tokens.Size.toolbarButton)
                        .background(RoundedRectangle(cornerRadius: Tokens.Radius.control).fill(Color(Tokens.Color.statusDanger)))
                }
                .buttonStyle(PlainPress())
                .accessibilityIdentifier("read-only-subscribe")
                TextButton(title: strings.readOnlyExport, identifier: "read-only-export") { AppModel.shared.openSettings(.export) }
            }
        }
        .frame(width: width - 2 * 13, alignment: .leading)
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: Tokens.Radius.panel)
                .fill(Color(Tokens.Color.panelBackground))
                .strokeBorder(Color(Tokens.Color.panelBorder), lineWidth: 1)
        )
        .shadow(Tokens.Shadow.panel)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("read-only-banner")
    }

    private func line(_ text: String) -> some View {
        Text(text)
            .font(.canvas(size: ToolbarMetrics.triggerFont))
            .lineHeight(1.45, size: ToolbarMetrics.triggerFont)
            .foregroundStyle(Color(Tokens.Color.panelTextStrong))
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A dropdown or popover below its trigger (§14.8): 6 px under it; right
/// edges aligned when the trigger is in the right half of the window, left
/// edges otherwise; never closer than 8 px (plus the safe area) to an edge.
private struct MenuPlacement<Content: View>: View {
    let trigger: CGRect
    let window: CGSize
    let insets: EdgeInsets
    @ViewBuilder let content: () -> Content
    @State private var panel = CGSize.zero

    var body: some View {
        let rightHalf = trigger.midX > window.width / 2
        let lowest = ToolbarMetrics.panelEdge + insets.leading
        let highest = window.width - ToolbarMetrics.panelEdge - insets.trailing - panel.width
        let wanted = rightHalf ? trigger.maxX - panel.width : trigger.minX
        let x = max(lowest, min(wanted, max(lowest, highest)))
        let top = trigger.maxY + ToolbarMetrics.panelOffset
        content()
            .background(GeometryReader { proxy in
                Color.clear.onAppear { panel = proxy.size }.onChange(of: proxy.size) { _, next in panel = next }
            })
            .frame(maxHeight: window.height - 16 - insets.top - insets.bottom, alignment: .top)
            .offset(x: x, y: top)
            .opacity(panel == .zero ? 0 : 1)
    }
}

/// The numbers of the notice cards (spec §19; web board.module.css).
enum NoticeMetrics {
    static let inset = 14.0
    static let stackGap = 8.0
    static let maxWidth = 460.0
    static let gap = 10.0
    static let paddingX = 12.0
    static let paddingY = 10.0
    static let border = 1.0
    static let font = 12.5
    static let lineHeight = 1.45
    static let dismissFont = 15.0
    static let dismissLineHeight = 1.2
    static let dismissPadding = 2.0
    static let dismissOpacity = 0.6
    static let fill = Tokens.Color.white.opacity(0.96)
    static let borderColour = Tokens.Color.brandNavy.opacity(0.14)
    static let errorFill = RGBA(0xfff6f3, alpha: 0.98)
    static let errorBorder = RGBA(0xe4572e, alpha: 0.4)
}

/// The notice card stack at the bottom left of the board, 14 px in (§19),
/// top to bottom: the board notice, the page layout question (§10.3),
/// import progress, the latest import error, and import warnings. The twin
/// of web/src/app/_components/board/BoardNotices.tsx.
private struct NoticeStack: View {
    @ObservedObject var session: BoardSession
    @ObservedObject var layouts = ImportLayoutSettings.shared
    /// The window's safe area: this view is laid out edge to edge.
    let insets: EdgeInsets

    var body: some View {
        let ui = session.ui
        GeometryReader { proxy in
            let widest = min(NoticeMetrics.maxWidth, proxy.size.width - 2 * NoticeMetrics.inset - insets.leading - insets.trailing)
            let _ = LookProbe.note("notice-stack", [
                "inset": NoticeMetrics.inset, "gap": NoticeMetrics.stackGap, "maxWidth": Double(widest), "safeLeft": Double(insets.leading),
                "safeBottom": Double(insets.bottom), "safeRight": Double(insets.trailing), "width": Double(proxy.size.width),
                "height": Double(proxy.size.height),
            ])
            VStack(alignment: .leading, spacing: NoticeMetrics.stackGap) {
                if let notice = ui.notice {
                    NoticeCard(identifier: "notice-card", onDismiss: { session.engine.dismissNotice() }) {
                        NoticeLine(Strings.current.boardNotice(notice), identifier: "notice-text")
                    }
                }
                if layouts.asking {
                    NoticeCard(identifier: "import-layout-prompt") { LayoutQuestion(layouts: layouts) }
                }
                if let progress = ui.importProgress {
                    NoticeCard(identifier: "import-progress") {
                        HStack(alignment: .top, spacing: NoticeMetrics.gap) {
                            Spinner().padding(.top, 2)
                            NoticeLine(progress, identifier: "import-progress-text")
                        }
                    }
                }
                if let error = ui.importError {
                    NoticeCard(identifier: "import-error", kind: .error, onDismiss: { session.engine.ui.set { $0.importError = nil } }) {
                        NoticeLine(error, identifier: "import-error-text")
                    }
                }
                if !ui.importWarnings.isEmpty {
                    NoticeCard(identifier: "import-warning", onDismiss: { session.engine.ui.set { $0.importWarnings = [] } }) {
                        VStack(alignment: .leading, spacing: 2) {
                            NoticeLine("Added, with some parts missing", identifier: "import-warning-title", weight: .semibold)
                            ForEach(Array(ui.importWarnings.enumerated()), id: \.offset) { _, warning in
                                HStack(alignment: .top, spacing: 6) {
                                    NoticeLine("•", identifier: "import-warning-bullet")
                                    NoticeLine(warning, identifier: "import-warning-text")
                                }
                                .padding(.leading, 6)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: widest, alignment: .leading)
            .padding(.leading, NoticeMetrics.inset + insets.leading)
            .padding(.bottom, NoticeMetrics.inset + insets.bottom)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
    }
}

/// "How should pages be laid out?", asked once, at the first import with
/// more than one page; the answer is kept on this device and changes in
/// Settings. The twin of `LayoutQuestion` in BoardNotices.tsx.
private struct LayoutQuestion: View {
    @ObservedObject var layouts: ImportLayoutSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            NoticeLine("How should pages be laid out?", identifier: "import-layout-title", weight: .semibold)
            HStack(spacing: 8) {
                ForEach(PageLayout.allCases, id: \.self) { layout in
                    Button { layouts.set(layout) } label: {
                        VStack(spacing: 6) {
                            LayoutPreview(layout: layout)
                            Text(layout == .horizontal ? "Horizontal" : "Vertical")
                                .font(.canvas(size: NoticeMetrics.font, weight: .semibold))
                        }
                        .frame(minWidth: 96)
                        .padding(.vertical, 8)
                        .padding(.horizontal, 10)
                        .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.panel).strokeBorder(Color(Tokens.Color.brandNavy.opacity(0.2)), lineWidth: 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("import-layout-\(layout.rawValue)")
                }
            }
            NoticeLine("Used for every import from now on. You can change it in Settings.", identifier: "import-layout-note")
                .opacity(0.75)
        }
    }
}

/// Three little pages side by side or stacked.
struct LayoutPreview: View {
    let layout: PageLayout

    var body: some View {
        let page = RoundedRectangle(cornerRadius: 2).strokeBorder(lineWidth: 1.5).frame(width: 14, height: 10).opacity(0.7)
        Group {
            if layout == .vertical {
                VStack(spacing: 3) { page; page; page }
            } else {
                HStack(spacing: 3) { page; page; page }
            }
        }
        .accessibilityHidden(true)
    }
}

/// A text of a notice card: 12.5 px in lines of 1.45, and one element the
/// size of its line box (a `Text`'s own element is only as tall as its glyphs).
private struct NoticeLine: View {
    let text: String
    let identifier: String
    var weight = Font.Weight.regular

    init(_ text: String, identifier: String, weight: Font.Weight = .regular) {
        self.text = text
        self.identifier = identifier
        self.weight = weight
    }

    var body: some View {
        Text(text)
            .font(.canvas(size: NoticeMetrics.font, weight: weight))
            .lineHeight(NoticeMetrics.lineHeight, size: NoticeMetrics.font)
            .contentShape(.accessibility, Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
            .accessibilityAddTraits(.isStaticText)
            .accessibilityIdentifier(identifier)
    }
}

private struct NoticeCard<Content: View>: View {
    enum Kind { case plain, error }

    let identifier: String
    var kind = Kind.plain
    var onDismiss: (() -> Void)?
    @ViewBuilder let content: () -> Content

    var body: some View {
        let colour = kind == .error ? Tokens.Color.statusErrorText : Tokens.Color.brandNavy
        let fill = kind == .error ? NoticeMetrics.errorFill : NoticeMetrics.fill
        let border = kind == .error ? NoticeMetrics.errorBorder : NoticeMetrics.borderColour
        LookProbe.note(identifier, [
            "layout": "row", "gap": NoticeMetrics.gap, "paddingY": NoticeMetrics.paddingY, "paddingX": NoticeMetrics.paddingX,
            "radius": Tokens.Radius.panel, "fill": fill.css, "border": border.css, "borderWidth": NoticeMetrics.border, "text": colour.css,
            "font": NoticeMetrics.font, "lineHeight": NoticeMetrics.font * NoticeMetrics.lineHeight, "shadow": Tokens.Shadow.notice.css,
            "dismiss": onDismiss == nil ? "" : "×", "dismissFont": NoticeMetrics.dismissFont, "dismissOpacity": NoticeMetrics.dismissOpacity,
        ])
        return HStack(alignment: .top, spacing: NoticeMetrics.gap) {
            content()
                .foregroundStyle(Color(colour))
                .fixedSize(horizontal: false, vertical: true)
            if let onDismiss {
                Button(action: onDismiss) {
                    Text("×")
                        .font(.canvas(size: NoticeMetrics.dismissFont))
                        .lineHeight(NoticeMetrics.dismissLineHeight, size: NoticeMetrics.dismissFont)
                        .foregroundStyle(Color(colour))
                        .opacity(NoticeMetrics.dismissOpacity)
                        .padding(.horizontal, NoticeMetrics.dismissPadding)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Dismiss")
                .accessibilityIdentifier(identifier == "notice-card" ? "notice-dismiss" : "\(identifier)-dismiss")
            }
        }
        // The web's padding starts inside the 1 px border.
        .padding(.vertical, NoticeMetrics.paddingY + NoticeMetrics.border)
        .padding(.horizontal, NoticeMetrics.paddingX + NoticeMetrics.border)
        .background(
            RoundedRectangle(cornerRadius: Tokens.Radius.panel)
                .fill(Color(fill))
                .strokeBorder(Color(border), lineWidth: NoticeMetrics.border)
        )
        .shadow(Tokens.Shadow.notice)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }
}

/// The progress card's spinner: a 14 px ring, one turn in 0.8 s (2.4 s
/// with reduced motion).
private struct Spinner: View {
    @State private var turning = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.25)
            .stroke(Color(Tokens.Color.brandNavy), lineWidth: 2)
            .background(Circle().stroke(Color(Tokens.Color.brandNavy).opacity(0.2), lineWidth: 2))
            .frame(width: 12, height: 12)
            .padding(1)
            .rotationEffect(.degrees(turning ? 360 : 0))
            .animation(.linear(duration: reduceMotion ? 2.4 : 0.8).repeatForever(autoreverses: false), value: turning)
            .onAppear { turning = true }
            .accessibilityHidden(true)
    }
}

/// `BoardSurfaceView` (the canvas with the editor and the handles) in SwiftUI.
private struct BoardCanvas: UIViewRepresentable {
    let session: BoardSession

    func makeUIView(context: Context) -> BoardSurfaceView { BoardSurfaceView(session: session) }
    func updateUIView(_ view: BoardSurfaceView, context: Context) {}
}
