// SPDX-License-Identifier: AGPL-3.0-or-later

/// The board's state and the operations on it, independent of the view and
/// of the event plumbing (which lives in `CanvasInput`, `SurfaceInput` and
/// `KeyboardInput`). Mirrors web/src/app/_lib/board/engine/BoardEngine.ts.
///
/// - `board` is the live board. It equals the current history step except
///   while an action is changing it in place (an eraser sweep).
/// - Every history step is handed to the store (`sync.commit`); content
///   changes outside history ask it to save soon.
/// - The camera is a plain field, so every write builds on the latest value
///   (spec §2.1) — two writes in one event see each other.

/// What the board tells whatever stores it (spec §17; PLAN §5).
public struct SyncPort {
    /// A new history step (including undo and redo).
    public var commit: (Board) -> Void = { _ in }
    /// This device's stroke in progress ended: stored (`true`) or dropped
    /// (a palm, a cancelled touch, a tap that stores nothing; collaboration §4.3).
    public var endLive: (_ committed: Bool) -> Void = { _ in }
    /// Content changed outside history: save soon.
    public var saveSoon: () -> Void = {}
    /// This device's stroke in progress changed.
    public var sendLive: (Stroke) -> Void = { _ in }

    public init() {}
}

public let PENCIL_NOTICE =
    "Pencil detected — a finger now pans the board instead of drawing. "
    + "Turn “Pencil only” off in the toolbar to go back."
private let NOTICE_MS = 8000.0
/// A typing session (or a run of size changes) commits after this much quiet.
public let IDLE_COMMIT_MS = 1000.0
/// While a change group is open (typing, a font-size drag), the live board
/// is handed to `sync.commit` at most this often. (On the web that is how
/// peers saw text as it was typed; here it bounds how stale a save can be.)
public let LIVE_GROUP_SEND_MS = 150.0

public final class BoardEngine {
    public let ui = UiStore()
    public var renderer: RendererPort = NoRenderer()
    public private(set) var preview: BrushPreview!
    /// Strokes committed lately, for double-taps and click specks (§8).
    public var recent = RecentStrokes()

    public var sync = SyncPort()
    /// Last pointer position over the board, in board units (spec §15).
    public var lastPointer: Point?
    /// The next canvas press is only consumed (spec §8.4).
    public var pressConsumed = false

    public let clock: EngineClock
    /// Where new item ids come from.
    public let createId: IdSource

    private var live: Board
    private var history: History
    private var cameraValue = INITIAL_CAMERA
    private var viewSize: (height: Double, width: Double)?
    public private(set) var localLive: Stroke?
    private var readOnlyValue = false
    private var noticeTimer: Int?
    private var tools: [ToolMode: ToolPressHandler] = [:]
    /// Called before history jumps so an open action can be wrapped up.
    private var interruptOpen: () -> Void = {}
    private var boardListeners: [Int: () -> Void] = [:]
    /// Open handle drags, cancelled by undo, redo and clear.
    private var interrupts: [Int: () -> Void] = [:]
    private var cameraListeners: [Int: () -> Void] = [:]
    private var nextListener = 1

    /// A change that keeps going (typing, a size drag while editing) lands on
    /// the live board at once and becomes one undo step: committed after 1 s
    /// of quiet or when something else happens, and amended while the same
    /// group continues and nothing else was recorded in between.
    private var group: (dirty: Bool, key: String, version: Int?)?
    private var groupTimer: Int?
    /// The box this device last typed in, and when (collaboration §6.2, the race).
    private var typed: (at: Double, id: String)?
    /// Text boxes created or edited on this device (empty-box cleanup).
    private var localTexts: Set<String> = []
    private var liveSendTimer: Int?
    private var liveSendAt = 0.0
    /// Heights text boxes are shown at when that is more than their stored
    /// height (rendered LaTeX can be taller than the source was), in board
    /// units. Display-only: hit-testing and the selection frame use it, the
    /// board data does not change.
    private var shownHeights: [String: Double] = [:]
    public private(set) var shownVersion = 0
    private var shownListeners: [Int: () -> Void] = [:]

    public init(_ initial: Board, clock: EngineClock = SystemClock(), createId: @escaping IdSource = createItemId) {
        live = initial
        history = History(initial)
        self.clock = clock
        self.createId = createId
        ui.set { $0.grid = backgroundOf(initial).grid }
        preview = BrushPreview { [unowned self] in
            let state = self.ui.get()
            let color = shownInk(state.color, isLightColor(self.background.color))
            return PreviewLook(brush: state.brush, color: color, opacity: state.opacity, size: state.size, zoom: self.cameraValue.zoom)
        }
    }

    public var state: BoardUiState { ui.get() }

    private func listen(_ list: ReferenceWritableKeyPath<BoardEngine, [Int: () -> Void]>, _ listener: @escaping () -> Void) -> () -> Void {
        let id = nextListener
        nextListener += 1
        self[keyPath: list][id] = listener
        return { [weak self] in self?[keyPath: list][id] = nil }
    }

    private func notify(_ list: [Int: () -> Void]) {
        for (_, listener) in list.sorted(by: { $0.key < $1.key }) { listener() }
    }

    // ── Board and history ──────────────────────────────────────────────

    public var board: Board { live }

    /// The board as of the current history step (no in-place changes).
    public var committedBoard: Board { history.current }

    /// Where the undo list stands: the current step and how many there are.
    public var historyPosition: (index: Int, length: Int) { (history.index, history.steps.count) }

    /// Board changes (live board replaced), for the view's layers.
    @discardableResult
    public func subscribeBoard(_ listener: @escaping () -> Void) -> () -> Void { listen(\.boardListeners, listener) }

    private func setLive(_ next: Board) {
        if next == live { return }
        let repaintLive = next.background != live.background
        live = next
        // The Grid tile shows the board's own setting (spec §14.4).
        let grid = backgroundOf(next).grid
        if ui.get().grid != grid { ui.set { $0.grid = grid } }
        renderer.invalidate(repaintLive ? [.board, .front, .live] : [.board, .front])
        notify(boardListeners)
    }

    /// Make the board read-only or editable again (spec §17.8). Going
    /// read-only first wraps up whatever is in progress, so nothing is lost;
    /// from then on every change from this device is refused here, whichever
    /// tool, key or paste asked for it. Changes from other devices still land.
    public func setReadOnly(_ readOnly: Bool) {
        if readOnlyValue == readOnly { return }
        if readOnly {
            interruptAll()
            endGroup()
            setLocalLive(nil)
            preview.hide(true)
            ui.set {
                $0.activeImageId = nil
                $0.editingTextId = nil
                $0.marquee = nil
                $0.selection = []
            }
        }
        readOnlyValue = readOnly
    }

    /// The board can be looked at, panned and zoomed; nothing on it changes.
    public var readOnly: Bool { readOnlyValue }

    /// Change the live board without a history step (e.g. mid-sweep).
    public func setLiveBoard(_ next: Board) {
        if readOnly { return }
        if next == live { return }
        setLive(next)
        sync.saveSoon()
    }

    /// Make `next` the live board and a new undo step, and hand it to the
    /// store. An action that changed nothing records no step. Returns whether
    /// a step was recorded. A pending typing session is recorded first, as
    /// its own step.
    @discardableResult
    public func commit(_ next: Board) -> Bool {
        if readOnly { return false }
        flushGroup()
        let pushed = history.push(next)
        if !sameBoard(next, live) { setLive(next) }
        if pushed {
            sync.commit(live)
            syncHistoryFlags()
        }
        return pushed
    }

    /// Put `next` on the live board as part of the change group `key` (see
    /// `group`). A different key first records the previous group.
    public func changeLive(_ next: Board, _ key: String) {
        if readOnly { return }
        if group?.key != key {
            flushGroup()
            group = (false, key, nil)
        }
        if next == live { return }
        if key.hasPrefix("text:") { typed = (clock.now, String(key.dropFirst(5))) }
        group?.dirty = true
        setLive(next)
        sync.saveSoon()
        sendGroupLive()
        if let groupTimer { clock.clearTimeout(groupTimer) }
        groupTimer = clock.setTimeout(IDLE_COMMIT_MS) { [weak self] in self?.flushGroup() }
    }

    /// Hand the live board to the store, throttled (see LIVE_GROUP_SEND_MS).
    private func sendGroupLive() {
        if liveSendTimer != nil { return }
        let send = { [weak self] in
            guard let self else { return }
            self.liveSendTimer = nil
            if self.group?.dirty != true { return }
            self.liveSendAt = self.clock.now
            self.sync.commit(self.live)
        }
        let wait = LIVE_GROUP_SEND_MS - (clock.now - liveSendAt)
        if wait <= 0 { send() } else { liveSendTimer = clock.setTimeout(wait, send) }
    }

    /// The open change group's key, if any.
    public var groupKey: String? { group?.key }

    /// Record the pending change group now (it stays open for amending).
    public func flushGroup() {
        if let groupTimer { clock.clearTimeout(groupTimer) }
        groupTimer = nil
        if let liveSendTimer { clock.clearTimeout(liveSendTimer) }
        liveSendTimer = nil
        guard let current = group, current.dirty else { return }
        group?.dirty = false
        let amending = current.version != nil && current.version == history.version
        let recorded: Bool
        if amending {
            let outcome = history.amend(live)
            recorded = outcome != .unchanged
            // Folded back into the step before: the next change starts a new step.
            group?.version = outcome == .removed ? nil : history.version
        } else {
            recorded = history.push(live)
            if recorded { group?.version = history.version }
        }
        if recorded {
            sync.commit(live)
            syncHistoryFlags()
        }
    }

    /// Record the pending group and close it: the next change is a new step.
    public func endGroup() {
        flushGroup()
        group = nil
    }

    /// Whether another device has written the item since this one did
    /// (collaboration §5.2: its current record has another `p`). Set by the
    /// store's hookup; undo and redo leave such items as the other device left them.
    public var isForeign: (String) -> Bool = { _ in false }

    /// Whether someone else is typing in a text box (collaboration §6.2,
    /// from presence): the toast to show instead of opening it, or nil when
    /// free. Set by the app on a shared board.
    public var textLock: (String) -> String? = { _ in nil }

    /// Someone else is typing in the box (collaboration §6.2): say so and
    /// return true; it is not opened. Moving, resizing, recolouring and
    /// deleting it stay allowed.
    public func refuseLockedText(_ id: String) -> Bool {
        guard let toast = textLock(id) else { return false }
        showNotice(toast)
        return true
    }

    /// Undo this device's last step on the live board (item-scoped, spec §12).
    public func undo() {
        jump { self.history.undo(self.live, isForeign: self.isForeign) }
    }

    public func redo() {
        jump { self.history.redo(self.live, isForeign: self.isForeign) }
    }

    private func jump(_ step: () -> Board?) {
        if readOnly { return }
        interruptAll()
        endGroup()
        guard let board = step() else { return }
        setLive(board)
        ui.set {
            $0.activeImageId = nil
            $0.editingTextId = nil
            $0.marquee = nil
            $0.selection = []
        }
        syncHistoryFlags()
        sync.commit(board)
    }

    /// Remove all strokes, text and images as one undo step.
    public func clearBoard() {
        if readOnly { return }
        interruptAll()
        endGroup()
        var next = live
        next.images = []
        next.strokes = []
        next.texts = []
        commit(next)
        ui.set {
            $0.activeImageId = nil
            $0.editingTextId = nil
            $0.marquee = nil
            $0.selection = []
        }
    }

    /// A change from outside this device's own edits (another device, spec
    /// §12): applied to the live board and folded into history
    /// (collaboration §5.3: the items it touched leave every undo step, and
    /// steps left empty go), and items it removed are no longer active.
    /// `apply` is called with `current` true for every board.
    public func applyRemote(_ apply: (Board, Bool) -> Board) {
        var next = apply(live, true)
        // Two people typing in one box (collaboration §6.2): while this person
        // keeps typing (within the last second), the open editor keeps their
        // text over a remote record that won, and it is written again on the
        // next turn. Moves, resizes and colours from the remote stay.
        let editing = ui.get().editingTextId
        var keep = false
        if let editing, let mine = live.texts.first(where: { $0.id == editing }),
           var theirs = next.texts.first(where: { $0.id == editing }), theirs.text != mine.text,
           let typed, typed.id == editing, clock.now - typed.at < IDLE_COMMIT_MS {
            theirs.text = mine.text
            next = replaceText(next, theirs)
            keep = true
        }
        history.fold({ apply($0, true) }, live: next)
        setLive(next)
        if keep, let editing {
            let key = "text:\(editing)"
            if group?.key != key { group = (false, key, nil) }
            group?.dirty = true
            // Not from inside the store's merge: on the next turn.
            _ = clock.setTimeout(0) { [weak self] in
                guard let self, self.group?.dirty == true else { return }
                self.sync.saveSoon()
                self.sendGroupLive()
            }
        }
        syncHistoryFlags()
        let state = ui.get()
        var ids = Set<String>()
        for item in live.strokes { ids.insert(item.id) }
        for item in live.texts { ids.insert(item.id) }
        for item in live.images { ids.insert(item.id) }
        ui.set {
            $0.activeImageId = state.activeImageId.flatMap { ids.contains($0) ? $0 : nil }
            $0.editingTextId = state.editingTextId.flatMap { ids.contains($0) ? $0 : nil }
            $0.selection = state.selection.filter { ids.contains($0) }
        }
    }

    private func syncHistoryFlags() {
        ui.set {
            $0.canRedo = self.history.canRedo
            $0.canUndo = self.history.canUndo
        }
    }

    /// Register a drag to cancel if undo, redo or clear jumps the board.
    @discardableResult
    public func onInterrupt(_ cancel: @escaping () -> Void) -> () -> Void { listen(\.interrupts, cancel) }

    private func interruptAll() {
        interruptOpen()
        notify(interrupts)
    }

    /// Lets the input layer finish its open action before undo/redo/clear.
    public func setInterruptHandler(_ handler: @escaping () -> Void) {
        interruptOpen = handler
    }

    /// Wrap up whatever is in progress: an open stroke or sweep is committed,
    /// a handle drag is cancelled and a typing session is recorded. Used when
    /// the canvas is left, before the store saves and lets go of the board.
    public func finishOpenActions() {
        interruptAll()
        endGroup()
    }

    // ── Shown text sizes ───────────────────────────────────────────────

    /// A text box is shown `height` board units tall (see `shownHeights`).
    public func noteShownHeight(_ id: String, _ height: Double) {
        let box = live.texts.first { $0.id == id }
        let extra = box.map { height > $0.height + 0.5 } ?? false
        let previous = shownHeights[id]
        if extra ? (previous.map { abs($0 - height) < 0.5 } ?? false) : previous == nil { return }
        if extra { shownHeights[id] = height } else { shownHeights[id] = nil }
        shownVersion += 1
        notify(shownListeners)
    }

    /// A box stopped being shown (removed, or now being edited).
    public func forgetShownHeight(_ id: String) {
        if shownHeights.removeValue(forKey: id) == nil { return }
        shownVersion += 1
        notify(shownListeners)
    }

    @discardableResult
    public func subscribeShown(_ listener: @escaping () -> Void) -> () -> Void { listen(\.shownListeners, listener) }

    /// The live board with text boxes at the size they are shown, for
    /// hit-testing, marquees and the selection frame. Never stored.
    public var hitBoard: Board {
        if shownHeights.isEmpty { return live }
        var result = live
        result.texts = live.texts.map { box in
            guard let shown = shownHeights[box.id], shown > box.height else { return box }
            var taller = box
            taller.height = shown
            return taller
        }
        return result
    }

    // ── Live strokes ───────────────────────────────────────────────────

    /// This device's stroke in progress: painted at once.
    public func setLocalLive(_ stroke: Stroke?) {
        localLive = readOnly ? nil : stroke
        renderer.paintLiveNow()
        if let localLive { sync.sendLive(localLive) }
    }

    // ── Camera ─────────────────────────────────────────────────────────

    public var camera: Camera { cameraValue }

    /// Camera changes, for the layers that follow the board.
    @discardableResult
    public func subscribeCamera(_ listener: @escaping () -> Void) -> () -> Void { listen(\.cameraListeners, listener) }

    /// Centre the view on a board point, keeping the zoom.
    public func centerOn(_ point: Point) {
        let center = viewCenterScreen()
        let zoom = cameraValue.zoom
        setCamera(Camera(x: center.x - point.x * zoom, y: center.y - point.y * zoom, zoom: zoom))
    }

    public func setCamera(_ next: Camera) {
        let zoom = clampZoom(next.zoom)
        let camera = Camera(x: next.x, y: next.y, zoom: zoom)
        if camera.x == cameraValue.x && camera.y == cameraValue.y && camera.zoom == cameraValue.zoom { return }
        cameraValue = camera
        renderer.invalidateAll()
        notify(cameraListeners)
        if ui.get().zoom != zoom {
            ui.set { $0.zoom = zoom }
            preview.update()
        }
    }

    /// "Back to start": the initial camera.
    public func resetCamera() {
        setCamera(INITIAL_CAMERA)
    }

    public func zoomAt(_ anchor: Point, _ zoom: Double) {
        setCamera(zoomAround(cameraValue, anchor, zoom))
    }

    /// The zoom slider: zoom around the centre of the view.
    public func zoomAtCenter(_ zoom: Double) {
        zoomAt(viewCenterScreen(), zoom)
    }

    public func viewCenterScreen() -> Point {
        let size = viewSize ?? (0, 0)
        return Point(x: size.width / 2, y: size.height / 2)
    }

    /// Where T, paste and stickers go: the last pointer, or the view centre.
    public func placementPoint() -> Point {
        lastPointer ?? toBoard(cameraValue, viewCenterScreen())
    }

    public var viewport: (height: Double, width: Double)? { viewSize }

    /// The view was measured; later size changes keep the view centred.
    public func resize(_ width: Double, _ height: Double, _ dpr: Double) {
        let previous = viewSize
        viewSize = (height, width)
        if let previous {
            let dw = width - previous.width
            let dh = height - previous.height
            if dw != 0 || dh != 0 { setCamera(afterResize(cameraValue, dw, dh)) }
        }
        renderer.resize(Viewport(dpr: dpr, height: height, width: width))
    }

    // ── Toolbar settings ───────────────────────────────────────────────

    public func setTool(_ tool: ToolMode) {
        setToolAndBrush(nil, tool)
    }

    /// Picking a brush also switches to Draw.
    public func setBrush(_ brush: BrushChoice) {
        setToolAndBrush(brush, .draw)
    }

    /// One tool and/or brush change. It may switch the colour/size/opacity
    /// slot (spec §9.4), which saves the old slot's values and loads the new.
    private func setToolAndBrush(_ brush: BrushChoice?, _ tool: ToolMode) {
        let patch = switchStyleSlot(ui.get(), brush: brush, tool: tool)
        // Draw deactivates the active text box or image.
        if tool == .draw { setEditingText(nil) }
        ui.set {
            patch.apply(&$0)
            // Any tool but Select clears the selection and any marquee.
            if tool != .select {
                $0.selection = []
                $0.marquee = nil
            }
            if tool == .draw { $0.activeImageId = nil }
        }
        preview.hide(true)
    }

    /// Picking a shape also switches to Draw.
    public func setShape(_ shape: ShapeChoice) {
        ui.set { $0.shape = shape }
        setTool(.draw)
    }

    /// The active colour; a box being edited is recoloured as one step.
    public func setColor(_ color: String) {
        ui.set { $0.color = color }
        preview.update()
        if var box = editingBox(), box.color != color {
            box.color = color
            commit(replaceText(live, box))
        }
    }

    /// The brush size; a box being edited takes the matching font size.
    public func setSize(_ size: Double) {
        let clamped = clampSize(size)
        ui.set { $0.size = clamped }
        preview.update()
        if var box = editingBox() {
            let fontSize = fontSizePx(clamped) / cameraValue.zoom
            if fontSize != box.fontSize {
                // A slider drag is many changes: one step, recorded on release.
                box.fontSize = fontSize
                changeLive(replaceText(live, box), "font:\(box.id)")
            }
        }
    }

    public func setOpacity(_ opacity: Double) {
        ui.set { $0.opacity = clampOpacity(opacity) }
        preview.update()
    }

    /// The board's background and paper (spec §13).
    public var background: BoardBackground { backgroundOf(live) }

    /// Change the background. It belongs to the board (saved and synced) but
    /// is not an undo step: every step of the history takes it, so undo and
    /// redo never change it. Refused on a read-only board.
    @discardableResult
    public func setBackground(_ background: BoardBackground) -> Bool {
        if readOnly { return false }
        if sameBackground(background, self.background) { return false }
        endGroup()
        let atStep = history.current == live
        history.rebase { board, _ in
            var next = board
            next.background = background
            return next
        }
        if atStep {
            setLive(history.current)
        } else {
            var next = live
            next.background = background
            setLive(next)
        }
        sync.commit(live)
        return true
    }

    /// The Grid tile: the pattern on or off (Blank), kept with the board.
    public func toggleGrid() {
        var next = background
        next.grid.toggle()
        setBackground(next)
    }

    public func toggleLatex() {
        ui.set { $0.latex.toggle() }
    }

    public func toggleHints() {
        ui.set { $0.hints.toggle() }
    }

    /// Show the Size/Opacity preview at the view centre while dragging.
    public func setSliderPreview(_ active: Bool) {
        preview.setPinned(active, viewCenterScreen())
        if !active, group?.key.hasPrefix("font:") == true { endGroup() }
    }

    // ── Active items ───────────────────────────────────────────────────

    public func deactivateImage() {
        ui.set { $0.activeImageId = nil }
    }

    /// The text box being edited, if it still exists.
    public func editingBox() -> TextBox? {
        guard let id = ui.get().editingTextId else { return nil }
        return live.texts.first { $0.id == id }
    }

    /// Start editing a box, or stop (nil). The open typing session is
    /// recorded first; then every other empty box this device made is removed
    /// as part of the current step, not a step of its own (spec §9.6).
    public func setEditingText(_ id: String?) {
        if id != nil && readOnly { return }
        if ui.get().editingTextId == id { return }
        if let id, refuseLockedText(id) { return }
        endGroup()
        if let id { localTexts.insert(id) }
        ui.set { $0.editingTextId = id }
        removeBlankTexts(keep: id)
    }

    /// Remember a box made here, so it is cleaned up if left empty.
    public func noteLocalText(_ id: String) {
        localTexts.insert(id)
    }

    private func removeBlankTexts(keep: String?) {
        if readOnly { return }
        let blank = Set(live.texts.filter { $0.id != keep && localTexts.contains($0.id) && isBlankText($0) }.map(\.id))
        if blank.isEmpty { return }
        func strip(_ board: Board) -> Board {
            guard board.texts.contains(where: { blank.contains($0.id) && isBlankText($0) }) else { return board }
            var next = board
            next.texts = board.texts.filter { !(blank.contains($0.id) && isBlankText($0)) }
            return next
        }
        let atStep = history.current == live
        history.rewriteAll(strip)
        setLive(atStep ? history.current : strip(live))
        for id in blank { localTexts.remove(id) }
        sync.commit(live)
        syncHistoryFlags()
    }

    /// Escape: the active text box or image first, else the selection.
    public func escape() {
        let state = ui.get()
        if state.activeImageId != nil || state.editingTextId != nil {
            ui.set { $0.activeImageId = nil }
            setEditingText(nil)
        } else if !state.selection.isEmpty {
            ui.set { $0.selection = [] }
        }
    }

    /// Select these items (switches nothing; the caller picks the tool).
    public func select(_ ids: [String]) {
        if readOnly { return }
        ui.set { $0.selection = existingIds(self.live, ids) }
    }

    /// Delete the active image as one undo step.
    public func deleteActiveImage() {
        guard let id = ui.get().activeImageId else { return }
        var next = live
        next.images = live.images.filter { $0.id != id }
        commit(next)
        ui.set { $0.activeImageId = nil }
    }

    // ── Tools registry ─────────────────────────────────────────────────

    /// Install the press handler for Select, Fill or Text.
    public func registerTool(_ tool: ToolMode, _ handler: @escaping ToolPressHandler) {
        tools[tool] = handler
    }

    public func toolHandler(_ tool: ToolMode) -> ToolPressHandler? { tools[tool] }

    // ── Notices ────────────────────────────────────────────────────────

    /// Show the board notice; it hides itself after 8 s (restarted on show).
    public func showNotice(_ text: String) {
        if let noticeTimer { clock.clearTimeout(noticeTimer) }
        ui.set { $0.notice = text }
        noticeTimer = clock.setTimeout(NOTICE_MS) { [weak self] in self?.dismissNotice() }
    }

    public func dismissNotice() {
        if let noticeTimer { clock.clearTimeout(noticeTimer) }
        noticeTimer = nil
        ui.set { $0.notice = nil }
    }

    public func dispose() {
        if let noticeTimer { clock.clearTimeout(noticeTimer) }
        if let liveSendTimer { clock.clearTimeout(liveSendTimer) }
        endGroup()
        renderer = NoRenderer()
    }
}

/// The board with one text box replaced (matched by id).
public func replaceText(_ board: Board, _ box: TextBox) -> Board {
    var next = board
    next.texts = board.texts.map { $0.id == box.id ? box : $0 }
    return next
}
