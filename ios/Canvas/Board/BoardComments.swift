// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import SwiftUI

/// Comment pins on the open board (collaboration §7.6.5), on every board,
/// shared or not: the Comment tool, the draft pin, the open thread and the
/// per-device switches Show comments / Show resolved comments. The twin of
/// the web's store/boardExtras.ts; the data is `CommentsStore`.
@MainActor
final class BoardComments: ObservableObject {
    static let showKey = "altu.showComments"
    static let resolvedKey = "altu.showResolvedComments"

    /// The Comment tool: the next press on the board places a draft pin.
    @Published private(set) var toolOn = false
    /// The draft pin's board point; the composer opens beside it.
    @Published private(set) var draft: Point?
    /// The root id of the thread open beside its pin.
    @Published private(set) var openThread: String?
    @Published private(set) var showComments: Bool
    @Published private(set) var showResolved: Bool
    /// Bumped when the threads, the names or the camera change.
    @Published private(set) var tick = 0
    /// The Comment tool or the Laser turned on or off: presence's `tool` changes.
    var onToolChanged: (() -> Void)?

    private(set) var store: CommentsStore?
    private weak var engine: BoardEngine?
    private var boardId: String?
    private var unsubscribe: [() -> Void] = []
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        showComments = defaults.object(forKey: Self.showKey) as? Bool ?? true
        showResolved = defaults.object(forKey: Self.resolvedKey) as? Bool ?? false
    }

    func attach(engine: BoardEngine, store: CommentsStore, boardId: String) {
        self.engine = engine
        self.store = store
        self.boardId = boardId
        store.open(boardId)
        unsubscribe.append(store.subscribe { [weak self] in MainActor.assumeIsolated { self?.threadsChanged() } })
        unsubscribe.append(engine.subscribeCamera { [weak self] in MainActor.assumeIsolated { self?.tick &+= 1 } })
        // Picking an engine tool or brush gives way (§7.6.5).
        var last = (engine.state.tool, engine.state.brush, engine.state.shape)
        unsubscribe.append(engine.ui.subscribe { [weak self, weak engine] in
            guard let self, let engine else { return }
            let next = (engine.state.tool, engine.state.brush, engine.state.shape)
            if next != last {
                last = next
                MainActor.assumeIsolated { if self.toolOn { self.setTool(false) } }
            }
        })
    }

    func detach() {
        unsubscribe.forEach { $0() }
        unsubscribe = []
        if let store, store.boardId == boardId { store.close() }
        draft = nil
        openThread = nil
        toolOn = false
    }

    private func threadsChanged() {
        // A thread deleted elsewhere, or resolved while resolved ones are hidden, closes.
        if let openThread {
            let thread = threads.first { $0.root.id == openThread }
            if thread == nil || (thread!.resolved && !showResolved) { self.openThread = nil }
        }
        tick &+= 1
    }

    var threads: [CommentThread] { store?.threads() ?? [] }

    /// The threads drawn: resolved ones only with Show resolved comments on.
    var shown: [CommentThread] { showComments ? threads.filter { showResolved || !$0.resolved } : [] }

    func setTool(_ on: Bool) {
        if toolOn == on { return }
        toolOn = on
        draft = nil
        onToolChanged?()
    }

    func setShowComments(_ on: Bool) {
        defaults.set(on, forKey: Self.showKey)
        showComments = on
        if !on {
            draft = nil
            openThread = nil
        }
    }

    func setShowResolved(_ on: Bool) {
        defaults.set(on, forKey: Self.resolvedKey)
        showResolved = on
        threadsChanged()
    }

    /// A draft pin at a board point; adding turns pins on (§7.6.5).
    func draftAt(_ at: Point?) {
        if at != nil && !showComments { setShowComments(true) }
        draft = at
        openThread = nil
    }

    func open(_ id: String?) {
        draft = nil
        openThread = openThread == id ? nil : id
    }

    /// Post the draft. False: the text is not allowed.
    func post(_ text: String) -> Bool {
        guard let draft, let store, store.add(draft, text) != nil else { return false }
        self.draft = nil
        setTool(false)
        return true
    }

    func cancelDraft() {
        draft = nil
        setTool(false)
    }

    // ── Names (§7.6.2) ──────────────────────────────────────────────────

    func name(_ author: AuthorShown) -> String {
        let strings = Strings.current
        switch author.kind {
        case .former: return strings.formerMember
        case .self: return author.name.flatMap { $0.isEmpty ? nil : $0 } ?? strings.you
        case .person: return author.name.flatMap { $0.isEmpty ? nil : $0 } ?? strings.formerMember
        }
    }

    func colour(_ author: AuthorShown) -> Color {
        switch author.kind {
        case .former: return Color(red: 0x8a / 255, green: 0x8d / 255, blue: 0x99 / 255)
        case .self: return Color(presenceColour(store?.selfColour ?? 0))
        case .person: return Color(presenceColour(author.colour ?? 0))
        }
    }

    /// The initials' colour on `colour(author)`: readable on the light presence colours.
    func ink(_ author: AuthorShown) -> Color {
        switch author.kind {
        case .former: return .white
        case .self: return Color(presenceInk(presenceColour(store?.selfColour ?? 0)))
        case .person: return Color(presenceInk(presenceColour(author.colour ?? 0)))
        }
    }

    func mark(_ author: AuthorShown) -> String {
        if author.kind == .former { return "?" }
        let text = initials(name(author))
        return text.isEmpty ? "?" : text
    }
}
