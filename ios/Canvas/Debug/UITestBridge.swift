// SPDX-License-Identifier: AGPL-3.0-or-later

#if DEBUG
import CanvasEngine
import SwiftUI
import UIKit

/// What XCUITest cannot do itself (spec/parity.md §3): there is no
/// synthetic Apple Pencil, and no way to hold a palm down while a second
/// touch draws. With `-uiTestBridge YES` on the command line, Debug builds
/// show three small controls in the bottom-right corner:
///
/// - **bridge-kind** switches what the simulator's touches are read as
///   (finger or Pencil), so a real `UITouch` runs the whole pipeline as a
///   Pencil would;
/// - **bridge-script** takes pointer events as text and feeds them to the
///   engine's own entry points (`BoardMount`), for sequences of several
///   pointers at once;
/// - **bridge-pencil-active** makes the palm guard see a Pencil in motion.
///
/// A script is ops separated by ";": `down|move|up|cancel <id> <pen|touch|
/// mouse> <x> <y> [alt|ctrl|meta|shift]…`, `key <key> [alt|ctrl|meta|shift]…`, `wait <ms>`,
/// `reset-perf`, and, for content (there is no synthetic drag from another
/// app, and no second app to copy from):
///
/// - `import paste <file>…` and `import drop <x> <y> <file>…` hand files to
///   the importer as a paste or a drop would;
/// - `pasteboard <file>…` puts files on the system pasteboard and
///   `pasteboard-text <text>` a text, for a real paste (⌘V) to read, and
///   `read-clipboard` notes the pasteboard's text for the dump;
///   `strip-clipboard-text` leaves only the app's own type on it;
/// - `seed <board>` shows a board as if it came from the server, and
///   `store <file>` puts a file in the device's file store;
/// - `zoom <percent> <x> <y>` zooms about a point, as a pinch would, and
///   `camera <x> <y> <percent>` sets the view outright;
/// - `dblclick <x> <y>` is a mouse's double-click, and `mark` notes the
///   number of strokes at that moment (for checks of timing);
/// - `reset-peak` starts the importer's peak-memory measurement afresh;
/// - `window <width> <height>` makes the app's window that size, at the top
///   left of the screen, for the checks of a narrow window (`window 0 0`
///   gives it the screen again): XCUITest cannot resize a scene, and the
///   board's layout only knows its window's size and safe area;
/// - `pasteboard-clear` empties the pasteboard;
/// - `hover <identifier>` draws that control as with a pointer over it
///   (`hover none`: no longer). XCUITest's `hover()` moves no pointer over
///   SwiftUI's views on a simulator.
///
/// **look-dump**'s value is JSON too: what the toolbar's views were last
/// drawn with (`LookProbe`: colours, radii, fonts, hints, by accessibility
/// identifier), and the app's declared colour scheme and its UI font.
/// `-uiTestReduceMotion YES` makes the toolbar behave as with Reduce Motion
/// on, and `-uiTestKeyboard YES` as with a hardware keyboard attached.
///
/// A `<file>` names a launch environment variable `UITEST_FILE_<file>`
/// holding "name|type|base64"; a `<board>` names `UITEST_BOARD_<board>`,
/// JSON with `images` and `texts`. **bridge-dump**'s value is the board as
/// JSON, for what the canvas's own value does not say.
/// Release builds have none of this.
///
/// `-uiTestBridge quiet` shows a single, invisible control instead,
/// **bridge-next**, which runs the scripts `step1`, `step2`, … of the launch
/// environment in turn. It is how the screenshots under design/captures are
/// drawn (CanvasUITests/CaptureTests.swift): handwriting needs curves, and
/// nothing of the bridge may be in the picture.
enum UITestBridge {
    static var isOn: Bool { UserDefaults.standard.string(forKey: "uiTestBridge") != nil && UserDefaults.standard.string(forKey: "uiTestBridge") != "NO" }
    static var isQuiet: Bool { UserDefaults.standard.string(forKey: "uiTestBridge") == "quiet" }

    /// `-uiTestReset YES`: start from an empty device — no stored boards,
    /// Pencil-only never seen — except that imports lay pages out
    /// horizontally without asking (see `uiTestImportLayout`).
    static func resetIfAsked() {
        guard UserDefaults.standard.bool(forKey: "uiTestReset") else { return }
        FileBoardStore().removeAll()
        DeviceFileStore.shared.removeAll()
        DeviceStickerStore.shared.removeAll()
        UIPasteboard.general.items = []
        UserDefaults.standard.removeObject(forKey: PENCIL_ONLY_STORAGE_KEY)
        UserDefaults.standard.removeObject(forKey: Lang.storageKey)
        UserDefaults.standard.removeObject(forKey: LastBackground.key)
        UserDefaults.standard.removeObject(forKey: BoardComments.showKey)
        UserDefaults.standard.removeObject(forKey: BoardComments.resolvedKey)
        // The page layout for imports (spec §10.3): horizontal unless the
        // test asks for another (`-uiTestImportLayout vertical`) or for none
        // yet (`-uiTestImportLayout ask`: the first import with several pages asks).
        switch UserDefaults.standard.string(forKey: "uiTestImportLayout") {
        case "ask": UserDefaults.standard.removeObject(forKey: IMPORT_LAYOUT_STORAGE_KEY)
        case "vertical": UserDefaults.standard.set(PageLayout.vertical.rawValue, forKey: IMPORT_LAYOUT_STORAGE_KEY)
        default: UserDefaults.standard.set(PageLayout.horizontal.rawValue, forKey: IMPORT_LAYOUT_STORAGE_KEY)
        }
        // No account either: its database and the session.
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.removeItem(at: support.appendingPathComponent("Accounts", isDirectory: true))
        KeychainSessionStorage.shared.save(nil)
    }

    /// The pasteboard's text when `read-clipboard` last ran.
    static var clipboard = ""
    /// Stroke counts noted by `mark`.
    static var marks: [Int] = []

    static func run(_ script: String, on session: BoardSession, canvas: BoardCanvasView?) {
        let mount = session.mount
        var down: Set<Int> = []
        for op in script.split(separator: ";") {
            let words = op.split(separator: " ").map(String.init)
            guard let name = words.first else { continue }
            switch name {
            case "down", "move", "up", "cancel":
                guard words.count >= 5, let id = Int(words[1]), let kind = PointerKind(rawValue: words[2]), let x = Double(words[3]),
                      let y = Double(words[4])
                else { continue }
                var event = PointerEvent(pointerId: id, kind: kind, position: Point(x: x, y: y))
                let flags = Set(words.dropFirst(5))
                event.altKey = flags.contains("alt")
                event.ctrlKey = flags.contains("ctrl")
                event.metaKey = flags.contains("meta")
                event.shiftKey = flags.contains("shift")
                event.buttons = name == "up" || name == "cancel" ? 0 : (down.contains(id) || name == "down" ? 1 : 0)
                event.detail = name == "down" ? 1 : 0
                if kind == .pen { session.palmGuard.notePen() }
                switch name {
                case "down":
                    mount.pointerDown(event)
                    down.insert(id)
                case "move": mount.pointerMove(event)
                case "up":
                    mount.pointerUp(event)
                    down.remove(id)
                default:
                    mount.pointerCancel(event)
                    down.remove(id)
                }
            case "key":
                guard words.count >= 2 else { continue }
                let flags = Set(words.dropFirst(2))
                _ = canvas?.press(
                    KeyEvent(
                        key: words[1], altKey: flags.contains("alt"), ctrlKey: flags.contains("ctrl"), metaKey: flags.contains("meta"),
                        shiftKey: flags.contains("shift")
                    ),
                    typing: (canvas?.superview as? BoardSurfaceView)?.isTyping ?? false
                )
            case "wait":
                if words.count >= 2, let ms = Double(words[1]) { RunLoop.current.run(until: Date().addingTimeInterval(ms / 1000)) }
            case "reset-perf":
                canvas?.resetStats()
            case "import":
                guard words.count >= 3 else { continue }
                if words[1] == "drop", words.count >= 5, let x = Double(words[2]), let y = Double(words[3]) {
                    session.importer.importFiles(words.dropFirst(4).compactMap(file), .drop(at: Point(x: x, y: y)))
                } else if words[1] == "paste" {
                    session.importer.importFiles(words.dropFirst(2).compactMap(file), .paste)
                }
            case "pasteboard":
                UIPasteboard.general.setItems(words.dropFirst().compactMap(file).map { [$0.type == "application/pdf" ? "com.adobe.pdf" : "public.png": $0.data] })
            case "pasteboard-text":
                UIPasteboard.general.string = words.dropFirst().joined(separator: " ")
            case "store":
                for item in words.dropFirst().compactMap(file) {
                    _ = try? session.files.put(item.data, format: item.type == "image/jpeg" ? .jpeg : .png, width: 1, height: 1)
                }
            case "seed":
                guard words.count >= 2, let board = seed(words[1]) else { continue }
                session.engine.applyRemote { _, _ in board }
            case "dblclick":
                // A pointer device's double-click: two clicks, then the event.
                guard words.count >= 3, let x = Double(words[1]), let y = Double(words[2]) else { continue }
                for count in 1...2 {
                    var event = PointerEvent(pointerId: 9, kind: .mouse, position: Point(x: x, y: y))
                    event.buttons = 1
                    event.detail = count
                    mount.pointerDown(event)
                    event.buttons = 0
                    mount.pointerUp(event)
                }
                mount.doubleClick(Point(x: x, y: y))
            case "strip-clipboard-text":
                // Leave only what another launch or device would get: the
                // board content in the app's own pasteboard type.
                if let data = UIPasteboard.general.data(forPasteboardType: BoardSurfaceView.selectionType) {
                    UIPasteboard.general.setItems([[BoardSurfaceView.selectionType: data]])
                }
            case "read-clipboard":
                // Only when asked: reading the pasteboard at other times
                // would bring up the system's paste alert in a later launch.
                clipboard = UIPasteboard.general.string ?? ""
            case "reset-peak":
                session.importer.resetPeak()
            case "mark":
                // Remember how many strokes there are now (timing checks).
                marks.append(session.engine.board.strokes.count)
            case "window":
                guard words.count >= 3, let width = Double(words[1]), let height = Double(words[2]) else { continue }
                resizeWindow(width: width, height: height)
            case "pasteboard-clear":
                UIPasteboard.general.items = []
            case "hover":
                guard words.count >= 2 else { continue }
                HoverOverride.shared.identifier = words[1] == "none" ? nil : words[1]
            case "camera":
                guard words.count >= 4, let x = Double(words[1]), let y = Double(words[2]), let percent = Double(words[3]) else { continue }
                session.engine.setCamera(Camera(x: x, y: y, zoom: percent / 100))
            case "zoom":
                guard words.count >= 4, let percent = Double(words[1]), let x = Double(words[2]), let y = Double(words[3]) else { continue }
                session.engine.zoomAt(Point(x: x, y: y), percent / 100)
            case "colours":
                // The quick colours and My colours (spec §9.3), comma separated.
                guard words.count >= 2 else { continue }
                let list = { (index: Int) in words.count > index ? words[index].split(separator: ",").map(String.init) : [] }
                MainActor.assumeIsolated { ColourPrefsModel.shared.set(ColourPrefs(custom: list(2), quick: list(1))) }
            default: break
            }
        }
    }
}

extension UITestBridge {
    /// Give the app's window a size of its own (0 × 0: the screen's again).
    static func resizeWindow(width: Double, height: Double) {
        guard let window = BoardCanvasFinder.find()?.window else { return }
        let screen = window.windowScene?.coordinateSpace.bounds ?? window.screen.bounds
        window.frame = width > 0 && height > 0 ? CGRect(x: 0, y: 0, width: width, height: height) : screen
        window.layoutIfNeeded()
    }

    /// What the views were drawn with, and what the app declares, as JSON.
    static func lookDump() -> String {
        var json: [String: Any] = LookProbe.notes
        let family = Tokens.Font.family
        let font = UIFont(name: family, size: Tokens.Font.Size.body)
        let window = BoardCanvasFinder.find()?.window
        json["app"] = [
            "declaredScheme": Bundle.main.object(forInfoDictionaryKey: "UIUserInterfaceStyle") as? String ?? "",
            "fontFamily": family,
            "fontResolved": font?.familyName ?? "",
            "fontFallback": UIFont.systemFont(ofSize: Tokens.Font.Size.body).familyName,
            "boardBackground": (BoardCanvasFinder.find()?.backgroundColor).map(cssColour) ?? "",
            "windowWidth": Double(window?.bounds.width ?? 0),
            "windowHeight": Double(window?.bounds.height ?? 0),
            "safeTop": Double(window?.safeAreaInsets.top ?? 0),
            "safeBottom": Double(window?.safeAreaInsets.bottom ?? 0),
            "safeLeft": Double(window?.safeAreaInsets.left ?? 0),
            "safeRight": Double(window?.safeAreaInsets.right ?? 0),
            "reduceMotion": Motion.reduced(UIAccessibility.isReduceMotionEnabled),
        ] as [String: Any]
        let data = (try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    private static func cssColour(_ colour: UIColor) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        colour.getRed(&r, green: &g, blue: &b, alpha: &a)
        return RGBA(red: Double(r), green: Double(g), blue: Double(b), alpha: Double(a)).css
    }

    /// "name|type|base64" from the launch environment.
    static func file(_ key: String) -> ImportFile? {
        guard let text = ProcessInfo.processInfo.environment["UITEST_FILE_\(key)"] else { return nil }
        let parts = text.split(separator: "|", maxSplits: 2).map(String.init)
        guard parts.count == 3, let data = Data(base64Encoded: parts[2]) else { return nil }
        return ImportFile(name: parts[0], type: parts[1], data: data)
    }

    /// A board of images and text boxes from JSON in the launch environment.
    static func seed(_ key: String) -> Board? {
        guard let text = ProcessInfo.processInfo.environment["UITEST_BOARD_\(key)"],
              let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
        else { return nil }
        func number(_ row: [String: Any], _ name: String) -> Double { (row[name] as? NSNumber)?.doubleValue ?? 0 }
        let images = (json["images"] as? [[String: Any]] ?? []).map { row in
            BoardImage(
                file: FileRef(
                    format: ImageFormat(rawValue: row["format"] as? String ?? "png") ?? .png, hash: row["hash"] as? String ?? "",
                    height: Int(number(row, "fileHeight")), width: Int(number(row, "fileWidth"))
                ),
                height: number(row, "height"), id: row["id"] as? String ?? "", layer: ImageLayer(rawValue: row["layer"] as? String ?? "behind") ?? .behind,
                order: number(row, "order"), width: number(row, "width"), x: number(row, "x"), y: number(row, "y")
            )
        }
        let texts = (json["texts"] as? [[String: Any]] ?? []).map { row in
            TextBox(
                color: row["color"] as? String ?? "#ffffff", fontSize: number(row, "fontSize"), height: number(row, "height"),
                id: row["id"] as? String ?? "", text: row["text"] as? String ?? "", width: number(row, "width"), x: number(row, "x"), y: number(row, "y")
            )
        }
        return Board(images: images, strokes: [], texts: texts)
    }

    /// The board and what is around it, as JSON.
    static func dump(_ session: BoardSession, progress: [String]) -> String {
        let engine = session.engine
        let board = engine.board
        let shown = Dictionary(uniqueKeysWithValues: engine.hitBoard.texts.map { ($0.id, $0.height) })
        func geometry(_ stroke: Stroke) -> [String: Any] {
            let box = geometryBounds(stroke.geometry)
            var out: [String: Any] = ["kind": stroke.geometry.kind.rawValue, "minX": box.minX, "minY": box.minY, "maxX": box.maxX, "maxY": box.maxY]
            switch stroke.geometry {
            case .square(let x, let y, let side): out.merge(["x": x, "y": y, "side": side]) { $1 }
            case .circle(let cx, let cy, let r): out.merge(["cx": cx, "cy": cy, "r": r]) { $1 }
            default: break
            }
            return out
        }
        let json: [String: Any] = [
            "strokes": board.strokes.map { ["id": $0.id, "fill": $0.fill ?? "", "color": $0.color, "width": $0.width, "precision": $0.precision ?? -1, "geometry": geometry($0)] as [String: Any] },
            "texts": board.texts.map {
                [
                    "id": $0.id, "x": $0.x, "y": $0.y, "width": $0.width, "height": $0.height, "fontSize": $0.fontSize, "color": $0.color,
                    "text": $0.text, "shown": shown[$0.id] ?? $0.height,
                ] as [String: Any]
            },
            "images": board.images.map {
                [
                    "id": $0.id, "x": $0.x, "y": $0.y, "width": $0.width, "height": $0.height, "layer": $0.layer.rawValue, "order": $0.order,
                    "format": $0.file.format.rawValue, "fileWidth": $0.file.width, "fileHeight": $0.file.height, "hash": $0.file.hash,
                ] as [String: Any]
            },
            "selection": engine.state.selection,
            // Others' strokes in progress (collaboration §6.3): kept, and drawn at the last tick.
            "ghosts": session.link.map { link in
                MainActor.assumeIsolated { link.live?.ghosts(link.id) ?? [] }.map { ["id": $0.id, "points": $0.points.count, "drawn": $0.stroke != nil] as [String: Any] }
            } ?? [],
            "clipboard": clipboard,
            "progress": progress,
            "marks": marks,
            "error": engine.state.importError ?? "",
            "warnings": engine.state.importWarnings,
            "filesKept": Set(engine.board.images.map(\.file.hash).filter { hash in engine.board.images.first { $0.file.hash == hash }.map { session.files.bytes($0.file) != nil } ?? false }).count,
            "peakFootprint": session.importer.peakFootprint,
            "footprint": Importer.footprint(),
        ]
        let data = (try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
}

/// **bridge-dump**: an element whose value is `UITestBridge.dump`, made when
/// it is read. It also remembers the progress messages that were shown.
final class BridgeDumpView: UIView {
    var session: BoardSession? {
        didSet {
            unsubscribe?()
            guard let session else { return }
            unsubscribe = session.engine.ui.subscribe { [weak self, weak session] in
                guard let self, let text = session?.engine.state.importProgress, self.progress.last != text, self.progress.count < 400 else { return }
                self.progress.append(text)
            }
        }
    }

    private var unsubscribe: (() -> Void)?
    private var progress: [String] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityIdentifier = "bridge-dump"
        accessibilityTraits = .staticText
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit { unsubscribe?() }

    override var accessibilityValue: String? {
        get { session.map { UITestBridge.dump($0, progress: progress) } }
        set {}
    }
}

/// **look-dump**: an element whose value is `UITestBridge.lookDump`, made
/// when it is read.
final class LookDumpView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityIdentifier = "look-dump"
        accessibilityTraits = .staticText
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var accessibilityValue: String? {
        get { UITestBridge.lookDump() }
        set {}
    }
}

private struct LookDump: UIViewRepresentable {
    func makeUIView(context: Context) -> LookDumpView { LookDumpView() }
    func updateUIView(_ view: LookDumpView, context: Context) {}
}

private struct BridgeDump: UIViewRepresentable {
    let session: BoardSession

    func makeUIView(context: Context) -> BridgeDumpView {
        let view = BridgeDumpView()
        view.session = session
        return view
    }

    func updateUIView(_ view: BridgeDumpView, context: Context) {}
}

struct UITestBridgeView: View {
    @ObservedObject var session: BoardSession
    @State private var script = ""
    @State private var asPen = false
    @State private var pencilActive = false
    @State private var runs = 0

    var body: some View {
        if UITestBridge.isQuiet { next } else { controls }
    }

    private var next: some View {
        // Nothing to see, but still a control: an invisible label, not an
        // invisible button (which takes no presses).
        Button {
            script = "step\(runs + 1)"
            run()
        } label: {
            Color.white.opacity(0.001).frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("bridge-next")
        .accessibilityValue("\(runs)")
        .padding(.trailing, 36)
        .padding(.bottom, 36)
    }

    private var controls: some View {
        HStack(spacing: 6) {
            Button(asPen ? "pen" : "finger") {
                asPen.toggle()
                session.palmGuard.forcedTouchKind = asPen ? .pen : nil
            }
            .frame(minWidth: 44, minHeight: 32)
            .contentShape(Rectangle())
            .accessibilityIdentifier("bridge-kind")
            .accessibilityValue(asPen ? "pen" : "finger")
            Button(pencilActive ? "active" : "idle") {
                pencilActive.toggle()
                session.palmGuard.pencilAlwaysActive = pencilActive
            }
            .frame(minWidth: 44, minHeight: 32)
            .contentShape(Rectangle())
            .accessibilityIdentifier("bridge-pencil-active")
            .accessibilityValue(pencilActive ? "on" : "off")
            TextField("script", text: $script)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .frame(width: 90, height: 32)
                .contentShape(Rectangle())
                .accessibilityIdentifier("bridge-script")
                .onSubmit { run() }
            Button("run") { run() }
                .frame(minWidth: 44, minHeight: 32)
                .contentShape(Rectangle())
                .accessibilityIdentifier("bridge-run")
                .accessibilityValue("\(runs)")
            BridgeDump(session: session).frame(width: 8, height: 32)
            LookDump().frame(width: 8, height: 32)
        }
        .font(.system(size: 11))
        .foregroundStyle(Color.white.opacity(0.5))
        .buttonStyle(.plain)
        .padding(.trailing, 36)
        .padding(.bottom, 36)
        .onAppear {
            if let name = UserDefaults.standard.string(forKey: "uiTestKind"), name == "pen" {
                asPen = true
                session.palmGuard.forcedTouchKind = .pen
            }
        }
    }

    private func run() {
        // A script named in the launch environment, or the text itself.
        let text = ProcessInfo.processInfo.environment["UITEST_SCRIPT_\(script)"] ?? script
        UITestBridge.run(text, on: session, canvas: BoardCanvasFinder.find())
        script = ""
        runs += 1
        // Keys go to the board again, unless the script opened a text box.
        let canvas = BoardCanvasFinder.find()
        if (canvas?.superview as? BoardSurfaceView)?.isTyping != true { canvas?.becomeFirstResponder() }
    }
}

enum BoardCanvasFinder {
    static func find() -> BoardCanvasView? {
        for scene in UIApplication.shared.connectedScenes {
            guard let windows = (scene as? UIWindowScene)?.windows else { continue }
            for window in windows {
                if let found = search(window) { return found }
            }
        }
        return nil
    }

    private static func search(_ view: UIView) -> BoardCanvasView? {
        if let canvas = view as? BoardCanvasView { return canvas }
        for child in view.subviews {
            if let found = search(child) { return found }
        }
        return nil
    }
}
#endif
