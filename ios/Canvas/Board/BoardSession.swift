// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasRender
import CanvasStore
import SwiftUI
import UIKit

/// The toolbar's menus; at most one is open (spec §14.8).
enum ToolbarMenu: String {
    case shape, palette, stickers, more
    /// The account panel (§14.6), on an account's board.
    case account
}

/// Pencil-only for this device (spec §5.4): `UserDefaults` in place of the
/// web's localStorage, under the same key and in the same JSON form.
enum PencilOnlySettings {
    static let shared = PencilOnlyStore(
        load: { UserDefaults.standard.string(forKey: PENCIL_ONLY_STORAGE_KEY) },
        save: { UserDefaults.standard.set($0, forKey: PENCIL_ONLY_STORAGE_KEY) }
    )
}

/// The open board's hookup to the account's store (spec §17; the web's
/// `useBoardSync`): every history step goes to the store, which saves it, and
/// other devices' changes come back through `applyRemote`.
struct BoardLink {
    let boards: CanvasStore.BoardStore
    let id: String
}

/// One open board: the engine with its input layers, what the toolbar shows,
/// and saving. SwiftUI reads the published values; the canvas view drives
/// the engine directly.
final class BoardSession: ObservableObject {
    let title: String
    let engine: BoardEngine
    let mount: BoardMount
    let pencilOnly: PencilOnlyStore
    let images: ImageStore
    let palmGuard = PalmGuard()
    /// The account's image files and stickers (the device's own for a Debug sample board).
    let files: FileStore
    let stickers: StickerBackend
    let importer: Importer

    @Published private(set) var ui: BoardUiState
    @Published private(set) var pencil: PencilOnlyState
    @Published var openMenu: ToolbarMenu?
    @Published var confirmClear = false
    /// Read-only on the free plan (spec §17.8): see `setReadOnly`.
    @Published private(set) var readOnly = false
    @Published private(set) var stickerList: [Sticker] = []
    /// Counts board changes while a picture is active: the layer buttons'
    /// disabled states follow the board, not only the toolbar's state.
    @Published private(set) var layerTick = 0

    /// A picture the board shows became available: paint again.
    var onImagesChanged: () -> Void = {}
    /// Open the photo picker / the Files picker (the surface presents them).
    var presentPhotos: () -> Void = {}
    var presentFiles: () -> Void = {}
    private var loadingImages: Set<String> = []
    private let imageQueue = DispatchQueue(label: "se.altu.draw.images", qos: .userInitiated)

    /// The Debug scratch board's file.
    private let store: FileBoardStore?
    private let storeId: String
    /// The account's board this is, if it is one.
    let link: BoardLink?
    private var detach: (() -> Void)?
    private var unsubscribe: [() -> Void] = []
    private var saveScheduled = false
    private var savedBoard: Board
    private let saveQueue = DispatchQueue(label: "se.altu.draw.save", qos: .utility)
    /// What was active before the current brush, for the Pencil's
    /// "switch to previous" double-tap.
    private var previousBrush: BrushChoice = .eraser
    /// Saves finished, for tests.
    private(set) var saveCount = 0

    /// Save this long after the last change (the web's debounce).
    static let saveDelay = 0.4

    init(title: String, board: Board, images: ImageStore = ImageStore(), store: FileBoardStore? = nil, storeId: String = "",
         pencilOnly: PencilOnlyStore = PencilOnlySettings.shared, files: FileStore = DeviceFileStore.shared,
         stickers: StickerBackend = DeviceStickerStore.shared, link: BoardLink? = nil) {
        self.title = title
        self.images = images
        self.files = files
        self.stickers = stickers
        self.store = store
        self.storeId = storeId
        self.link = link
        self.pencilOnly = pencilOnly
        engine = BoardEngine(board)
        savedBoard = board
        mount = mountBoard(engine, pencilOnly: pencilOnly, touchscreen: true)
        ui = engine.state
        pencil = pencilOnly.getSnapshot()
        importer = Importer(engine: engine, files: files, images: images)
        mount.isAnyMenuOpen = { [weak self] in self?.openMenu != nil }
        mount.stickers = { [weak stickers] in stickers?.list() ?? [] }
        stickerList = stickers.list()
        unsubscribe.append(stickers.subscribe { [weak self] in
            guard let self else { return }
            self.stickerList = self.stickers.list()
        })
        unsubscribe.append(engine.subscribeBoard { [weak self] in
            guard let self else { return }
            self.loadMissingImages()
            if self.engine.state.activeImageId != nil { self.layerTick &+= 1 }
        })
        loadMissingImages()
        unsubscribe.append(engine.ui.subscribe { [weak self] in
            guard let self else { return }
            let next = self.engine.state
            if next.brush != self.ui.brush { self.previousBrush = self.ui.brush }
            if next != self.ui { self.ui = next }
        })
        unsubscribe.append(pencilOnly.subscribe { [weak self] in
            guard let self else { return }
            self.pencil = self.pencilOnly.getSnapshot()
        })
        unsubscribe.append(engine.subscribeBoard { [weak self] in self?.saveSoon() })
        if let link {
            // What the board tells the store. Strokes in progress stay on this device.
            engine.sync.commit = { board in MainActor.assumeIsolated { link.boards.commitLocal(link.id, board) } }
            engine.sync.saveSoon = { MainActor.assumeIsolated { link.boards.saveSoon() } }
            // What the store can ask of the board. Deferred a tick, so the
            // board is mounted before other devices' changes land on it.
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.closed else { return }
                self.detach = MainActor.assumeIsolated {
                    link.boards.attach(link.id, ActiveBoardHandlers(
                        applyRemote: { [weak self] apply in self?.engine.applyRemote(apply) },
                        getBoard: { [weak self] in self?.engine.board ?? Board() }
                    ))
                }
            }
        }
    }

    private var closed = false

    /// Leaving the board (spec §17): an open stroke is committed, the board is
    /// saved at once and the store lets go of it.
    func close() {
        if closed { return }
        saveNow()
        closed = true
        detach?()
        detach = nil
    }

    deinit {
        unsubscribe.forEach { $0() }
        mount.unmount()
        engine.dispose()
    }

    // ── Read-only (spec §17.8) ─────────────────────────────────────────

    /// Make the board read-only or editable again; the plan can change
    /// while the board is open. The engine wraps up what is in progress and
    /// from then on refuses every change from this device
    /// (`BoardEngine.setReadOnly`); what the toolbar no longer shows closes.
    func setReadOnly(_ next: Bool) {
        engine.setReadOnly(next)
        if readOnly == next { return }
        readOnly = next
        if next {
            confirmClear = false
            if let openMenu, openMenu != .more, openMenu != .account { self.openMenu = nil }
        }
    }

    // ── Toolbar input, behind the palm guard (spec §4.5) ───────────────

    /// Run a toolbar or menu action unless a resting hand caused it.
    func guarded(_ action: () -> Void) {
        if palmGuard.blocksCurrentInput { return }
        action()
    }

    func toggleMenu(_ menu: ToolbarMenu) {
        guarded { openMenu = openMenu == menu ? nil : menu }
    }

    func closeMenus() {
        if openMenu != nil { openMenu = nil }
    }

    /// A toolbar control that is not a menu's trigger: a press on it is a
    /// press outside the open menu, which closes (§14.8), and then it acts.
    func toolbar(_ action: () -> Void) {
        guarded {
            closeMenus()
            action()
        }
    }

    // ── Pictures (spec §10) ────────────────────────────────────────────

    /// Read the pictures the board shows and this session has not decoded
    /// yet from the device's files. (Phase 7: else from the server.)
    private func loadMissingImages() {
        let missing = engine.board.images.map(\.file).filter { !images.isReady($0.hash) && !loadingImages.contains($0.hash) }
        if missing.isEmpty { return }
        for file in missing { loadingImages.insert(file.hash) }
        let store = files
        let decoded = images
        imageQueue.async { [weak self] in
            var loaded = false
            for file in missing {
                if let data = store.bytes(file), decoded.add(data, for: file.hash) { loaded = true }
            }
            let absent = missing.filter { !decoded.isReady($0.hash) }
            DispatchQueue.main.async {
                guard let self else { return }
                if loaded { self.onImagesChanged() }
                // What this device does not have comes from the server, once,
                // and is kept on the device from then on.
                for file in absent {
                    Task { @MainActor [weak self] in
                        let data = await store.load(file)
                        guard let self else { return }
                        if let data, decoded.add(data, for: file.hash) {
                            self.onImagesChanged()
                        } else {
                            // Not reachable now: asked for again when the board next changes.
                            self.loadingImages.remove(file.hash)
                        }
                    }
                }
            }
        }
    }

    // ── Stickers (spec §11) ────────────────────────────────────────────

    /// Save the selection as a sticker under the lowest free number.
    func saveSelectionAsSticker() {
        if engine.readOnly { return }
        let ids = engine.state.selection
        let free = lowestFreeNumber(stickers.list().map(\.number))
        guard let sticker = stickerOfSelection(engine, number: free) else { return }
        let number = stickers.add(sticker)
        engine.ui.set { $0.savedSticker = SavedSticker(key: selectionKey(ids), number: number) }
    }

    /// Place a sticker from the drawer: centred in the view; the drawer closes.
    func placeFromDrawer(_ sticker: Sticker) {
        if engine.readOnly { return }
        placeSticker(engine, sticker, toBoard(engine.camera, engine.viewCenterScreen()))
        closeMenus()
    }

    func setPencilOnly(_ on: Bool) {
        pencilOnly.setByUser(on)
    }

    // ── Apple Pencil double-tap and squeeze (spec §8.2, platforms.md) ──

    /// The Pencil's barrel was double-tapped or squeezed. `hover` is where
    /// its tip is hovering, in the canvas, when the Pencil reports it.
    func pencilBarrelAction(_ action: UIPencilPreferredAction, hover: CGPoint?) {
        // "Off" in Settings › Apple Pencil is the user's choice.
        if action == .ignore { return }
        // A read-only board (spec §17.8): nothing is activated and no tool
        // is picked (as the web's tool keys); only the "⋯" menu is there to show.
        if engine.readOnly {
            if action == .showInkAttributes { openMenu = openMenu == .more ? nil : .more }
            return
        }
        // Over a text box or picture: activate it, like a double-tap with the tip.
        if let hover, activateAt(engine, toBoard(engine.camera, Point(x: Double(hover.x), y: Double(hover.y))), nil) { return }
        switch action {
        case .switchEraser:
            engine.setBrush(ui.brush == .eraser ? (previousBrush == .eraser ? .pen : previousBrush) : .eraser)
        case .switchPrevious:
            engine.setBrush(previousBrush)
        case .showColorPalette:
            openMenu = openMenu == .palette ? nil : .palette
        case .showInkAttributes:
            openMenu = openMenu == .more ? nil : .more
        default:
            // A system shortcut or the system's own palette: nothing of ours.
            if #available(iOS 17.5, *), action == .showContextualPalette { openMenu = openMenu == .palette ? nil : .palette }
        }
    }

    // ── Saving ─────────────────────────────────────────────────────────

    private func saveSoon() {
        guard store != nil, !saveScheduled else { return }
        saveScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + BoardSession.saveDelay) { [weak self] in
            guard let self else { return }
            self.saveScheduled = false
            self.save(wait: false)
        }
    }

    /// Save now. Leaving the board or the app: an open stroke is finished
    /// first, so it is in the save (spec §17.4), and the write is waited for.
    func saveNow() {
        if closed { return }
        engine.finishOpenActions()
        engine.flushGroup()
        if let link {
            // The local write and the upload go on after the app has left the
            // foreground, for as long as the system allows (spec §17.4; the web
            // hands the patch to the browser as a keep-alive request).
            MainActor.assumeIsolated {
                let saving = link.boards.saveNow()
                var task = UIBackgroundTaskIdentifier.invalid
                task = UIApplication.shared.beginBackgroundTask(withName: "save-board") {
                    UIApplication.shared.endBackgroundTask(task)
                    task = .invalid
                }
                Task { @MainActor in
                    await saving.value
                    if task != .invalid { UIApplication.shared.endBackgroundTask(task) }
                }
            }
            return
        }
        save(wait: true)
    }

    private func save(wait: Bool) {
        guard let store else { return }
        let board = engine.board
        if board == savedBoard { return }
        savedBoard = board
        let id = storeId
        let write = { [weak self] in
            do {
                try store.save(id, board)
            } catch {
                NSLog("Altu Draw: saving the board failed: \(error)")
            }
            DispatchQueue.main.async { self?.saveCount += 1 }
        }
        if wait { saveQueue.sync(execute: write) } else { saveQueue.async(execute: write) }
    }
}
