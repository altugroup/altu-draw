// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// The pure rules of presence (spec/collaboration.md §4.3 `cursor`, §4.6,
/// §6.1, §6.2): reading and ranking presence entries, the live-editor
/// limit, the text-box soft lock, the avatar stack, and when this device
/// sends `track` and `cursor`. Mirrors the web's sync/presence.ts; vectors
/// under fixtures/logic/presence.

// ── Presence entries (§4.6) ─────────────────────────────────────────────

/// One device on a board's channel, as its presence payload says. The
/// fields are not authenticated (§12): names and colours shown come from
/// `node_people` (`PresencePeople`), never from here once that is read.
public struct PresenceEntry: Equatable, Sendable {
    public var userId: String
    public var deviceId: String
    public var displayName: String
    public var colourIndex: Int
    public var device: String
    public var role: ShareRole
    public var editingTextId: String?
    public var tool: String
    public var since: Double
    public var following: String?

    public init(
        userId: String, deviceId: String, displayName: String = "", colourIndex: Int = 0, device: String = "ipad", role: ShareRole = .editor,
        editingTextId: String? = nil, tool: String = "draw", since: Double = 0, following: String? = nil
    ) {
        self.userId = userId
        self.deviceId = deviceId
        self.displayName = displayName
        self.colourIndex = colourIndex
        self.device = device
        self.role = role
        self.editingTextId = editingTextId
        self.tool = tool
        self.since = since
        self.following = following
    }

    /// The presence key: `<userId>:<deviceId>` (§4.1).
    public var key: String { "\(userId):\(deviceId)" }

    /// An entry from a payload: `v: 1`, a `userId` and a `deviceId`; the
    /// rest falls back to harmless values. Nil for anything else.
    public init?(json: [String: Any]) {
        guard (json["v"] as? NSNumber)?.intValue == 1, let user = json["userId"] as? String, !user.isEmpty,
              let device = json["deviceId"] as? String, !device.isEmpty
        else { return nil }
        userId = user
        deviceId = device
        displayName = json["displayName"] as? String ?? ""
        let colour = (json["colourIndex"] as? NSNumber)?.intValue ?? 0
        colourIndex = (0...7).contains(colour) ? colour : 0
        self.device = json["device"] as? String ?? "web"
        role = ShareRole(rawValue: json["role"] as? String ?? "") ?? .viewer
        let editing = json["editingTextId"] as? String
        editingTextId = editing.flatMap { $0.isEmpty ? nil : $0 }
        tool = json["tool"] as? String ?? "draw"
        // As the web: a missing or non-finite `since` ranks last.
        let since = (json["since"] as? NSNumber)?.doubleValue ?? .nan
        self.since = since.isFinite ? since : 9_007_199_254_740_991
        following = json["following"] as? String
    }

    /// The payload this device tracks (§4.6), with every field present.
    public var json: [String: Any] {
        [
            "v": 1, "userId": userId, "deviceId": deviceId, "displayName": displayName, "colourIndex": colourIndex, "device": device,
            "role": role.rawValue, "editingTextId": editingTextId ?? NSNull(), "tool": tool, "since": since, "following": following ?? NSNull(),
        ]
    }
}

/// Presence `tool` for the toolbar's tool and brush (§4.6).
public func presenceTool(tool: String, brush: String, shape: String) -> String {
    switch tool {
    case "draw":
        if brush == "eraser" { return "eraser" }
        if brush == "highlighter" { return "highlighter" }
        return shape == "freehand" ? "draw" : "shape"
    case "select", "fill", "text": return tool
    default: return "draw"
    }
}

/// Orders entries by `since`, then by presence key as bytes (§6.1).
private func earlier(_ a: PresenceEntry, _ b: PresenceEntry) -> Bool {
    if a.since != b.since { return a.since < b.since }
    return Array(a.key.utf8).lexicographicallyPrecedes(Array(b.key.utf8))
}

// ── Who is shown: node_people over presence (§4.6) ──────────────────────

/// A person on the board as shown: one per `userId`.
public struct PresencePerson: Equatable, Sendable, Identifiable {
    public var userId: String
    public var displayName: String
    public var colour: Int
    public var role: ShareRole
    /// The person's earliest `since` on the channel.
    public var since: Double
    /// Their devices' presence keys, earliest first.
    public var keys: [String]

    public var id: String { userId }
}

/// Names, colours and roles by `userId` from `node_people`, or nil until it
/// has been read (then the presence payload is used).
public typealias PresencePeople = [String: (displayName: String?, colour: Int?, role: ShareRole)]

/// Applies the trust rule of §4.6 to entries: with `people` read, an entry
/// whose `userId` it does not list is dropped, and the others take their
/// name, colour and role from it.
public func trustedEntries(_ entries: [PresenceEntry], people: PresencePeople?) -> [PresenceEntry] {
    guard let people else { return entries }
    return entries.compactMap { entry in
        guard let person = people[entry.userId] else { return nil }
        var out = entry
        if let name = person.displayName, !name.isEmpty { out.displayName = name }
        if let colour = person.colour { out.colourIndex = colour }
        out.role = person.role
        return out
    }
}

/// Entries grouped by person: the owner first, then by earliest `since`
/// (ties: presence key as bytes).
public func presencePeople(_ entries: [PresenceEntry]) -> [PresencePerson] {
    var people: [String: PresencePerson] = [:]
    for entry in entries.sorted(by: earlier) {
        if var person = people[entry.userId] {
            person.keys.append(entry.key)
            if entry.role > person.role { person.role = entry.role }
            people[entry.userId] = person
        } else {
            people[entry.userId] = PresencePerson(
                userId: entry.userId, displayName: entry.displayName, colour: entry.colourIndex, role: entry.role, since: entry.since, keys: [entry.key]
            )
        }
    }
    return people.values.sorted { a, b in
        if (a.role == .owner) != (b.role == .owner) { return a.role == .owner }
        if a.since != b.since { return a.since < b.since }
        return Array(a.keys[0].utf8).lexicographicallyPrecedes(Array(b.keys[0].utf8))
    }
}

/// The avatar stack (§6.1): everyone but this device's own person, at most
/// `max` circles, and how many more ("+n").
public func avatarStack(_ entries: [PresenceEntry], selfUserId: String, max: Int = 5) -> (shown: [PresencePerson], more: Int) {
    let people = presencePeople(entries).filter { $0.userId != selfUserId }
    let shown = Array(people.prefix(Swift.max(0, max)))
    return (shown, people.count - shown.count)
}

// ── The live-editor limit (§6.1) ────────────────────────────────────────

/// The people allowed to edit now: among entries with role owner or editor
/// (this device's own included), grouped by `userId`, the owner first, then
/// by earliest `since` (ties: presence key as bytes), at most `max` (nil:
/// no limit).
public func liveEditors(_ entries: [PresenceEntry], max: Int?) -> [String] {
    let editors = presencePeople(entries.filter { $0.role == .owner || $0.role == .editor })
    let ids = editors.map(\.userId)
    guard let max else { return ids }
    return Array(ids.prefix(Swift.max(0, max)))
}

/// Whether `userId` must watch (`pastEditorLimit`): it has an entry with
/// role owner or editor and is not among the live editors. Nil `max`: no limit.
public func overLiveEditorLimit(_ entries: [PresenceEntry], userId: String, max: Int?) -> Bool {
    guard let max, entries.contains(where: { $0.userId == userId && ($0.role == .editor || $0.role == .owner) }) else { return false }
    return !liveEditors(entries, max: max).contains(userId)
}

/// How many people are editing (owner and editors, one per person): the
/// `{n}` of the limit's notice.
public func editingPeople(_ entries: [PresenceEntry]) -> Int {
    Set(entries.filter { $0.role == .owner || $0.role == .editor }.map(\.userId)).count
}

// ── The soft lock (§6.2) ────────────────────────────────────────────────

/// Who holds text box `textId`: another presence entry (another person, or
/// this person on another device) with `editingTextId == textId`; the
/// earliest by `since` when several do. Nil: free.
public func softLock(_ entries: [PresenceEntry], textId: String, selfKey: String) -> PresenceEntry? {
    entries.filter { $0.key != selfKey && $0.editingTextId == textId }.sorted(by: earlier).first
}

/// Every locked box: text id → the holder (as `softLock`).
public func softLocks(_ entries: [PresenceEntry], selfKey: String) -> [String: PresenceEntry] {
    var out: [String: PresenceEntry] = [:]
    for entry in entries.sorted(by: earlier).reversed() where entry.key != selfKey {
        if let id = entry.editingTextId { out[id] = entry }
    }
    return out
}

// ── Tracking (§4.6) ─────────────────────────────────────────────────────

/// `track` only when a field changes, at most once per PRESENCE_MIN_MS:
/// the first change goes at once, later ones within the interval fold into
/// one call at the mark.
public struct PresenceThrottle {
    public var minMs: Double
    public private(set) var lastSent: Double?
    public private(set) var sent: [String: Any]?
    public private(set) var waiting: [String: Any]?

    public init(minMs: Double = 2000) {
        self.minMs = minMs
    }

    /// This device's entry is now `presence`: what to track now (nil: nothing, or wait for `due`).
    public mutating func change(_ presence: [String: Any], now: Double) -> [String: Any]? {
        if let sent, NSDictionary(dictionary: sent).isEqual(to: presence) {
            waiting = nil
            return nil
        }
        if let lastSent, now - lastSent < minMs {
            waiting = presence
            return nil
        }
        waiting = nil
        lastSent = now
        sent = presence
        return presence
    }

    public var due: Double? {
        guard waiting != nil else { return nil }
        return (lastSent ?? 0) + minMs
    }

    /// At or after `due`: what to track.
    public mutating func flush(now: Double) -> [String: Any]? {
        guard let due, now >= due, let waiting else { return nil }
        self.waiting = nil
        lastSent = now
        sent = waiting
        return waiting
    }

    /// A new join tracks the entry again (it is sent with the join).
    public mutating func rejoined(_ presence: [String: Any], now: Double) {
        lastSent = now
        sent = presence
        waiting = nil
    }
}
