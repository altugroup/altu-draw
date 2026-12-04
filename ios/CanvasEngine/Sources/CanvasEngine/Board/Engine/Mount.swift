// SPDX-License-Identifier: AGPL-3.0-or-later

/// An engine connected to its input layers: canvas input and press policy,
/// surface gestures, wheel, keyboard and the content tools.
/// Mirrors web/src/app/_lib/board/engine/mount.ts — where the web attaches
/// DOM listeners, this has one entry point per kind of event, the same ones
/// the session vectors drive (fixtures/logic/README.md § Sessions). A UIKit
/// view maps `UITouch`, `UIKey` and scroll gestures onto them.
public final class BoardMount {
    public let engine: BoardEngine
    public let gestures: GestureTracker
    public let input: CanvasInput
    public let pencilOnly: PencilOnlyStore
    public let clipboard: BoardClipboard
    /// The stickers number keys place (spec §11).
    public var stickers: () -> [Sticker] = { [] }
    /// With a menu open, Escape only closes the menu (spec §14.8).
    public var isAnyMenuOpen: () -> Bool = { false } {
        didSet { keyboard.isAnyMenuOpen = isAnyMenuOpen }
    }

    private let surface: SurfaceInput
    private let keyboard: KeyboardInput
    private let clipboardInput: ClipboardInput
    private let digits: StickerDigits
    private var mounted = true

    /// - Parameter touchscreen: the device has a touchscreen, so a pen is
    ///   captured where it landed like a touch (true on an iPad).
    public init(
        _ engine: BoardEngine, pencilOnly: PencilOnlyStore, clipboard: BoardClipboard = BoardClipboard(), touchscreen: Bool,
        keyExtensions: @escaping () -> KeyExtensions = { KeyExtensions() }
    ) {
        self.engine = engine
        self.pencilOnly = pencilOnly
        self.clipboard = clipboard

        let box = InputBox()
        gestures = GestureTracker(GestureHost(
            abortFingerAction: { box.input?.abortFingerAction() },
            getCamera: { [unowned engine] in engine.camera },
            hasNonFingerAction: { box.input?.hasNonFingerAction() ?? false },
            isClaimed: { box.input?.isClaimed($0) ?? false },
            setCamera: { [unowned engine] in engine.setCamera($0) }
        ))
        let input = CanvasInput(engine, gestures, pencilOnly, touchscreen: touchscreen)
        box.input = input
        self.input = input

        engine.preview.attach(true)
        engine.setInterruptHandler { [weak input] in input?.interrupt() }

        let providers = StickerBox()
        let content = installContent(engine, stickers: { providers.list() })
        digits = content.digits
        surface = SurfaceInput(engine, gestures, touchscreen: touchscreen)
        keyboard = KeyboardInput(engine) {
            var keys = content.keys
            let more = keyExtensions()
            if let value = more.deleteSelection { keys.deleteSelection = value }
            if let value = more.digit { keys.digit = value }
            if let value = more.layer { keys.layer = value }
            if let value = more.newText { keys.newText = value }
            return keys
        }
        clipboardInput = ClipboardInput(engine, clipboard)
        providers.list = { [weak self] in self?.stickers() ?? [] }
    }

    private final class InputBox {
        weak var input: CanvasInput?
    }

    private final class StickerBox {
        var list: () -> [Sticker] = { [] }
    }

    // ── Pointers: the canvas first, then the surface (spec §3.5) ───────

    public func pointerDown(_ event: PointerEvent) {
        guard mounted else { return }
        input.down(event)
        surface.down(event)
    }

    public func pointerMove(_ event: PointerEvent) {
        guard mounted else { return }
        input.move(event)
        surface.move(event)
    }

    public func pointerUp(_ event: PointerEvent) {
        guard mounted else { return }
        input.finish(event, .up(at: event.position))
        surface.up(event)
    }

    public func pointerCancel(_ event: PointerEvent) {
        guard mounted else { return }
        input.finish(event, .cancel)
        surface.end(event)
    }

    /// The pointer left the surface (a mouse; or a hovering Pencil going away).
    public func pointerLeave(_ event: PointerEvent) {
        guard mounted else { return }
        input.leave(event)
        surface.leave(event)
    }

    /// A pointer device's double-click at `position` in the surface.
    public func doubleClick(_ position: Point) {
        guard mounted else { return }
        input.doubleClick(position)
    }

    public func wheel(_ event: WheelEvent) {
        guard mounted else { return }
        surface.wheel(event)
    }

    // ── Pan momentum (spec §2.2.1) ─────────────────────────────────────

    /// The system's Reduce Motion setting, asked when a finger lifts: no glide while it is on.
    public var reduceMotion: () -> Bool {
        get { surface.reduceMotion }
        set { surface.reduceMotion = newValue }
    }

    /// A finger pan lifted while moving and the board glides on: call
    /// `glideFrame(at:)` on every display frame until it returns false.
    /// Without a handler the board never glides (the session vectors).
    public var onGlide: (() -> Void)? {
        get { surface.onGlide }
        set { surface.onGlide = newValue }
    }

    public var isGliding: Bool { surface.isGliding }

    /// Advance a glide to `ms` (the touches' `timestamp` × 1000 time base).
    /// Returns whether it goes on.
    @discardableResult
    public func glideFrame(at ms: Double) -> Bool {
        guard mounted else { return false }
        return surface.glideFrame(ms)
    }

    /// Stop a glide now (a press the board does not see, a menu…).
    public func stopGlide() {
        surface.stopGlide()
    }

    // ── Keys ───────────────────────────────────────────────────────────

    /// A key press. `typing`: keyboard focus is in a field that takes
    /// typing. Returns whether the board used the key.
    @discardableResult
    public func keyDown(_ event: KeyEvent, typing: Bool = false) -> Bool {
        guard mounted else { return false }
        clipboardInput.keyDown(event, typing: typing)
        return keyboard.keyDown(event, typing: typing)
    }

    public func keyUp(_ event: KeyEvent) {
        guard mounted else { return }
        surface.keyUp(event)
    }

    /// Run a board command directly (a menu item, a `UIKeyCommand`).
    @discardableResult
    public func run(_ command: KeyCommand) -> Bool {
        guard mounted else { return false }
        return keyboard.run(command)
    }

    // ── Clipboard ──────────────────────────────────────────────────────

    /// Copy or cut the selection (the Edit menu; ⌘C / ⌘X go through
    /// `keyDown`). Returns whether there was something to copy.
    @discardableResult
    public func copy(cut: Bool = false) -> Bool {
        guard mounted, engine.state.tool == .select, !engine.state.selection.isEmpty else { return false }
        return clipboardInput.copyNow(cut: cut)
    }

    /// The marker text the last copy left for the system clipboard, once.
    public func takeClipboardText() -> String? { clipboardInput.takePending() }

    /// Paste the system clipboard's text. Returns whether board content was placed.
    @discardableResult
    public func paste(_ text: String, typing: Bool = false) -> Bool {
        guard mounted else { return false }
        return clipboardInput.paste(text, typing: typing)
    }

    // ── Window ─────────────────────────────────────────────────────────

    /// The app or window lost focus.
    public func blur() {
        guard mounted else { return }
        surface.blur()
    }

    /// The surface was measured (first layout and every size change).
    public func resize(width: Double, height: Double, dpr: Double) {
        guard mounted else { return }
        engine.resize(width, height, dpr)
    }

    /// Disconnect: an open action is wrapped up and nothing reaches the
    /// engine through this mount again.
    public func unmount() {
        guard mounted else { return }
        mounted = false
        surface.stopGlide()
        digits.reset()
        input.interrupt()
        engine.setInterruptHandler {}
        engine.preview.attach(false)
    }
}

/// Connect an engine to its input layers.
public func mountBoard(
    _ engine: BoardEngine, pencilOnly: PencilOnlyStore, clipboard: BoardClipboard = BoardClipboard(), touchscreen: Bool,
    keyExtensions: @escaping () -> KeyExtensions = { KeyExtensions() }
) -> BoardMount {
    BoardMount(engine, pencilOnly: pencilOnly, clipboard: clipboard, touchscreen: touchscreen, keyExtensions: keyExtensions)
}
