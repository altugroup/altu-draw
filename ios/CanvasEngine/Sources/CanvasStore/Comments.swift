// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import Foundation

/// A row of `comment_authors`: an author token on a board and whose it is.
public struct CommentAuthorRow: Equatable, Sendable {
    public var token: String
    public var userId: String
    public var displayName: String?
    public var colour: Int?

    public init(token: String, userId: String, displayName: String? = nil, colour: Int? = nil) {
        self.token = token
        self.userId = userId
        self.displayName = displayName
        self.colour = colour
    }
}

/// The name and colour shown for an author (§7.6.2).
public struct AuthorShown: Equatable, Sendable {
    public var colour: Int?
    public var kind: CommentAuthorKind
    public var name: String?

    public init(colour: Int?, kind: CommentAuthorKind, name: String?) {
        self.colour = colour
        self.kind = kind
        self.name = name
    }

    /// An author no one can name (no store, no token known).
    public static let former = AuthorShown(colour: nil, kind: .former, name: nil)
}

/// How long before asking `comment_authors` again for a token it did not resolve.
let AUTHORS_RETRY_MS = 5000.0

/// Comment pins of the open board (spec/collaboration.md §7.6): the threads
/// (from the board's records), writing and deleting comments through the
/// board store, this account's author token on the board, and the names
/// shown for authors (§7.6.2: token → account through `comment_authors`,
/// shown only while `node_people` still lists that account; else "Former
/// member"). Pins are free and work on every board. The twin of the web's
/// store/comments.ts.
@MainActor
public final class CommentsStore {
    public struct Deps {
        var boards: BoardStore
        var remote: Remote?
        var db: DbQueue?
        /// Whether anyone else is on the board (it is shared, or someone else's).
        var isShared: (String) -> Bool
        /// Whether this account owns the board.
        var isOwner: (String) -> Bool
        /// This account's display name, or nil without a profile.
        var selfName: () -> String?
        /// This account's presence colour index, or nil without a profile.
        var selfColour: () -> Int?
        var now: () -> Double
        var userId: String

        public init(
            boards: BoardStore, remote: Remote?, db: DbQueue?, isShared: @escaping (String) -> Bool, isOwner: @escaping (String) -> Bool,
            selfName: @escaping () -> String?, selfColour: @escaping () -> Int? = { nil }, now: @escaping () -> Double = { Date().timeIntervalSince1970 * 1000 }, userId: String
        ) {
            self.boards = boards
            self.remote = remote
            self.db = db
            self.isShared = isShared
            self.isOwner = isOwner
            self.selfName = selfName
            self.selfColour = selfColour
            self.now = now
            self.userId = userId
        }
    }

    public private(set) var boardId: String?
    public private(set) var token: String?
    private var authors: [String: CommentAuthorRow] = [:]
    private var people: [String: (colour: Int?, name: String)] = [:]
    private var authorsAt = -Double.infinity
    private var loading = false
    private var offBoards: (() -> Void)?
    private var listeners: [Int: () -> Void] = [:]
    private var nextListener = 0
    private var cache: (threads: [CommentThread], version: Int)?
    /// Bumped on every change.
    public private(set) var version = 0
    private let deps: Deps

    public init(_ deps: Deps) {
        self.deps = deps
    }

    public func subscribe(_ listener: @escaping () -> Void) -> () -> Void {
        nextListener += 1
        let id = nextListener
        listeners[id] = listener
        return { [weak self] in self?.listeners[id] = nil }
    }

    private func changed() {
        version += 1
        cache = nil
        for listener in listeners.values { listener() }
    }

    private func storageKey(_ boardId: String) -> String { "authorToken.\(boardId)" }

    /// The board opened: learn this account's token and the authors (online; offline later).
    public func open(_ boardId: String) {
        if self.boardId == boardId { return }
        close()
        self.boardId = boardId
        offBoards = deps.boards.subscribeComments { [weak self] in
            guard let self else { return }
            self.changed()
            // A token nobody has resolved yet (someone new commented): ask again.
            let unknown = self.threads().contains { thread in
                ([thread.root] + thread.replies).contains { !$0.d.author.isEmpty && $0.d.author != self.token && self.authors[$0.d.author] == nil }
            }
            if unknown { Task { await self.loadAuthors() } }
        }
        Task {
            if let db = deps.db, let stored = await db.get(String.self, .meta, storageKey(boardId)), self.boardId == boardId, token == nil {
                token = stored
                changed()
            }
            await ensureToken()
            await loadAuthors(force: true)
        }
        changed()
    }

    public func close() {
        offBoards?()
        offBoards = nil
        boardId = nil
        token = nil
        authors = [:]
        people = [:]
        authorsAt = -.infinity
        changed()
    }

    /// Ask for this account's token on the open board if it has none (needs edit access; failures pass).
    @discardableResult
    public func ensureToken() async -> String? {
        guard let boardId, token == nil, let remote = deps.remote else { return token }
        do {
            let next = try await remote.authorToken(boardId)
            guard self.boardId == boardId, !next.isEmpty else { return token }
            token = next
            try? await deps.db?.write([.put(.meta, storageKey(boardId), next)])
            changed()
        } catch {
            // A viewer, offline, or no account on the server yet: comments go without an author until it works.
        }
        return token
    }

    /// Read `comment_authors` (and, on a shared board, `node_people`) again, at most every 5 s unless forced.
    public func loadAuthors(force: Bool = false) async {
        guard let boardId, let remote = deps.remote, !loading else { return }
        if !force && deps.now() - authorsAt < AUTHORS_RETRY_MS { return }
        loading = true
        authorsAt = deps.now()
        defer { loading = false }
        do {
            let shared = deps.isShared(boardId)
            async let rows = remote.commentAuthors(boardId)
            async let listed = shared ? remote.nodePeople(boardId) : []
            let (authorRows, people) = try await (rows, listed)
            guard self.boardId == boardId else { return }
            authors = Dictionary(authorRows.map { ($0.token, $0) }, uniquingKeysWith: { $1 })
            self.people = [:]
            for row in people {
                guard let userId = row.userId, row.status == "member" || row.role == .owner else { continue }
                self.people[userId] = (row.colour, row.displayName ?? "")
            }
            changed()
        } catch {
            // Offline: names come later.
        }
    }

    /// The threads of the open board (§7.6.3).
    public func threads() -> [CommentThread] {
        if let cache, cache.version == version { return cache.threads }
        let threads = boardId.map { threadsOf(deps.boards.commentRecords($0)) } ?? []
        cache = (threads, version)
        return threads
    }

    /// The name and colour shown for an author token (§7.6.2).
    public func author(_ token: String) -> AuthorShown {
        let shared = boardId.map(deps.isShared) ?? false
        if !token.isEmpty && token == self.token { return AuthorShown(colour: nil, kind: .self, name: deps.selfName()) }
        let row = token.isEmpty ? nil : authors[token]
        if let row, row.userId == deps.userId { return AuthorShown(colour: nil, kind: .self, name: deps.selfName()) }

        var listed: [String: String] = [:]
        var colour: Int?
        if let row, shared, let person = people[row.userId] {
            listed[token] = person.name
            colour = person.colour ?? row.colour
        }
        let shown = commentAuthorName(token, selfToken: self.token, selfName: deps.selfName(), shared: shared, people: listed)
        return AuthorShown(colour: shown.kind == .person ? colour : nil, kind: shown.kind, name: shown.name)
    }

    /// Whether this device may do `action` on a comment by `author` (§7.6.4).
    public func allowed(_ action: CommentAction, writable: Bool, author: String? = nil) -> Bool {
        guard let boardId else { return false }
        // A token the server resolves to this account counts as its own (a token from another device's cache, say).
        let own = author.map { !$0.isEmpty && authors[$0]?.userId == deps.userId } ?? false
        return commentAllowed(
            action: action, author: author, owner: deps.isOwner(boardId), selfToken: own ? author : token, shared: deps.isShared(boardId),
            writable: writable
        )
    }

    /// Whether the open board has other people on it (Report comment, collaboration §13.1).
    public var boardShared: Bool { boardId.map(deps.isShared) ?? false }

    /// The account an author token resolves to, unless it is this one (§7.6.2; a claim, §12).
    public func authorUserId(_ token: String) -> String? {
        guard !token.isEmpty, token != self.token, let row = authors[token], row.userId != deps.userId else { return nil }
        return row.userId
    }

    /// Report comment… is offered (collaboration §13.1): a shared board, and a comment not by this account.
    public func canReport(author token: String) -> Bool {
        boardShared && author(token).kind != .self
    }

    /// This account's presence colour (its own pins and the draft pin).
    public var selfColour: Int? { deps.selfColour() }

    public func record(_ id: String) -> CommentRecord? {
        for thread in threads() {
            if thread.root.id == id { return thread.root }
            if let reply = thread.replies.first(where: { $0.id == id }) { return reply }
        }
        return nil
    }

    private var at: Int { Int(deps.now().rounded()) }

    /// Post a new pin at a board point. Returns its id, or nil (text not allowed, no board).
    @discardableResult
    public func add(_ anchor: Point, _ text: String) -> String? {
        guard let boardId, let value = validCommentText(text) else { return nil }
        let id = randomId()
        let comment = BoardComment(anchor: anchor, at: at, author: token ?? "", edited: false, id: id, resolved: false, root: nil, text: value)
        return deps.boards.putComment(boardId, comment) ? id : nil
    }

    @discardableResult
    public func reply(_ rootId: String, _ text: String) -> String? {
        guard let boardId, let value = validCommentText(text), record(rootId) != nil else { return nil }
        let id = randomId()
        let comment = BoardComment(anchor: nil, at: at, author: token ?? "", edited: false, id: id, resolved: false, root: rootId, text: value)
        return deps.boards.putComment(boardId, comment) ? id : nil
    }

    @discardableResult
    public func edit(_ id: String, _ text: String) -> Bool {
        guard let boardId, let record = record(id), let value = validCommentText(text) else { return false }
        if value == record.d.text { return true }
        var next = record.d
        next.edited = true
        next.text = value
        return deps.boards.putComment(boardId, next)
    }

    @discardableResult
    public func setResolved(_ rootId: String, _ resolved: Bool) -> Bool {
        guard let boardId, let record = record(rootId), record.d.root == nil, record.d.resolved != resolved else { return false }
        var next = record.d
        next.resolved = resolved
        return deps.boards.putComment(boardId, next)
    }

    /// Delete a reply, or a whole thread when `id` is a root.
    @discardableResult
    public func remove(_ id: String) -> Bool {
        guard let boardId, let record = record(id) else { return false }
        let ids = record.d.root == nil ? threadIds(id, deps.boards.commentRecords(boardId)) : [id]
        return deps.boards.deleteComments(boardId, ids)
    }
}
