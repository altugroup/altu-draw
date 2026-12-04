// SPDX-License-Identifier: AGPL-3.0-or-later

/// Comment pins (spec/collaboration.md §7.6, spec/board-format.md §6.5).
///
/// Every comment is its own board item of kind 5: a root carries the pin's
/// anchor, a reply names its root. Under per-item last writer wins, replies
/// written at the same moment are separate items, so none is ever lost.
/// Comments are not in the engine's lists: no undo, eraser, selection,
/// export or copy ever sees them. Vectors: `fixtures/logic/comments/`.
/// The twin of web/src/app/_lib/board/comments.ts.
public struct BoardComment: Equatable, Sendable {
    /// The pinned board point (a root); nil on a reply.
    public var anchor: Point?
    /// Ms since the Unix epoch on the author's device, when first written.
    public var at: Int
    /// The writer's author token on this board (a lower-case uuid, never an account id; §7.6.2), or "" for none.
    public var author: String
    public var edited: Bool
    public var id: String
    /// The thread is resolved; always false on a reply.
    public var resolved: Bool
    /// A reply's root id; nil on a root.
    public var root: String?
    public var text: String

    public init(anchor: Point?, at: Int, author: String, edited: Bool, id: String, resolved: Bool, root: String?, text: String) {
        self.anchor = anchor
        self.at = at
        self.author = author
        self.edited = edited
        self.id = id
        self.resolved = resolved
        self.root = root
        self.text = text
    }
}

/// A live comment item with its stamps.
public struct CommentRecord: Equatable, Sendable {
    public var record: LiveRecord
    public var d: BoardComment
    public var id: String { record.id }
}

public func commentRecord(_ record: BoardRecord?) -> CommentRecord? {
    guard case .live(let live)? = record, case .comment(let d, _) = live.item else { return nil }
    return CommentRecord(record: live, d: d)
}

/// The most characters (Unicode scalar values) a comment holds (§7.6.4).
public let COMMENT_MAX_CHARS = 2000

private func trimmed(_ text: String) -> String {
    // JavaScript's String.prototype.trim: white space and line terminators.
    let scalars = Array(text.unicodeScalars)
    func space(_ s: Unicode.Scalar) -> Bool {
        switch s.value {
        case 0x09...0x0d, 0x20, 0xa0, 0x1680, 0x2000...0x200a, 0x2028, 0x2029, 0x202f, 0x205f, 0x3000, 0xfeff: return true
        default: return false
        }
    }
    guard let start = scalars.firstIndex(where: { !space($0) }), let end = scalars.lastIndex(where: { !space($0) }) else { return "" }
    var out = String.UnicodeScalarView()
    out.append(contentsOf: scalars[start...end])
    return String(out)
}

/// The text stored for what was typed: trimmed, 1 … 2000 characters; nil when not allowed.
public func validCommentText(_ text: String) -> String? {
    let t = trimmed(text)
    let length = t.unicodeScalars.count
    return length >= 1 && length <= COMMENT_MAX_CHARS ? t : nil
}

/// How many characters over the limit (0 when within).
public func commentCharsOver(_ text: String) -> Int {
    max(0, trimmed(text).unicodeScalars.count - COMMENT_MAX_CHARS)
}

public struct CommentThread: Equatable, Sendable {
    public var replies: [CommentRecord]
    public var resolved: Bool
    public var root: CommentRecord
}

/// `(at, oc, op, id)`: wall clock first, the creation stamp breaks ties.
private func byTime(_ a: CommentRecord, _ b: CommentRecord) -> Bool {
    if a.d.at != b.d.at { return a.d.at < b.d.at }
    return byCreation(a.record, b.record)
}

/// The threads of a board (§7.6.3): one per live root, its live replies in
/// time order; threads by the root's time; orphan replies (root missing,
/// deleted or not a root) left out.
public func threadsOf<S: Sequence>(_ records: S) -> [CommentThread] where S.Element == BoardRecord {
    var roots: [String: CommentRecord] = [:]
    var replies: [CommentRecord] = []
    for record in records {
        guard let comment = commentRecord(record) else { continue }
        if comment.d.root == nil, comment.d.anchor != nil { roots[comment.id] = comment }
        else if comment.d.root != nil { replies.append(comment) }
    }
    var byRoot: [String: [CommentRecord]] = [:]
    for reply in replies where roots[reply.d.root!] != nil { byRoot[reply.d.root!, default: []].append(reply) }
    return roots.values.sorted(by: byTime).map { root in
        CommentThread(replies: (byRoot[root.id] ?? []).sorted(by: byTime), resolved: root.d.resolved, root: root)
    }
}

public enum CommentAction: String, Sendable {
    case add, reply, resolve, edit, delete
}

/// Who may do what (§7.6.4). `writable`: this device may change the board
/// now. `author`: the comment's author token ("" for none); `selfToken`: this
/// device's own author token on the board (nil: none yet, or signed out);
/// `owner`: whether this account owns the board; `shared`: whether anyone
/// else is on the board. `delete` of a root is Delete thread.
public func commentAllowed(action: CommentAction, author: String?, owner: Bool, selfToken: String?, shared: Bool, writable: Bool) -> Bool {
    if !writable { return false }
    switch action {
    case .add, .reply, .resolve: return true
    case .edit, .delete:
        var own = false
        if let author { own = author.isEmpty ? !shared : (selfToken != nil && author == selfToken) }
        return action == .edit ? own : own || owner
    }
}

/// Deleting a thread: the root's tombstone and every live reply to it (§7.6.1), ids in the order written.
public func threadIds<S: Sequence>(_ rootId: String, _ records: S) -> [String] where S.Element == BoardRecord {
    var replies: [String] = []
    for record in records {
        if let comment = commentRecord(record), comment.d.root == rootId, comment.id != rootId { replies.append(comment.id) }
    }
    return [rootId] + replies.sorted()
}

public enum CommentAuthorKind: String, Sendable {
    case `self`, person, former
}

/// The name shown for an author (§7.6.2).
public func commentAuthorName(_ author: String, selfToken: String?, selfName: String?, shared: Bool, people: [String: String]) -> (kind: CommentAuthorKind, name: String?) {
    if !author.isEmpty && author == selfToken { return (.self, selfName) }
    if author.isEmpty && !shared { return (.self, selfName) }
    if !author.isEmpty, let name = people[author] { return (.person, name) }
    return (.former, nil)
}
