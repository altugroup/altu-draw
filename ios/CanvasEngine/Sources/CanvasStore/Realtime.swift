// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

// The live channel of a shared board (spec/collaboration.md §4): the
// interface the store talks to, and the pure parts of Supabase Realtime's
// Phoenix protocol (frames, topics, the client's token bucket). The socket
// itself is in RealtimePhoenix.swift; tests use FakeRealtime.swift.

// ── Constants (§4.8) ────────────────────────────────────────────────────

/// Broadcasts a device may send per second (the token bucket's rate).
public let CLIENT_MSG_PER_S: Double = 6
/// How many broadcasts a device may send at once (the token bucket's size).
public let CLIENT_MSG_BURST: Double = 10

// ── The interface (§4.7) ────────────────────────────────────────────────

/// Where a channel is. `denied`: the server refused the join (RLS); it is
/// not retried, the store asks `board_access` instead (§8.1).
public enum ChannelState: String, Sendable {
    case joining, joined, closed, denied
}

/// What a channel tells the store. All of it runs on the main actor.
public struct ChannelHandlers {
    /// A broadcast from another device or the server: its event name
    /// (`patch`, `live`, `cursor`, `kick`, `rotate`, …) and its payload.
    public var onMessage: @MainActor (String, [String: Any]) -> Void
    /// Everyone else's presence entry, one per presence key, after any change.
    public var onPresence: @MainActor ([[String: Any]]) -> Void
    /// The channel's new state. Called with `.joined` after every successful
    /// join and rejoin, so the store can catch up each time.
    public var onState: @MainActor (ChannelState) -> Void

    public init(
        onMessage: @escaping @MainActor (String, [String: Any]) -> Void,
        onPresence: @escaping @MainActor ([[String: Any]]) -> Void = { _ in },
        onState: @escaping @MainActor (ChannelState) -> Void = { _ in }
    ) {
        self.onMessage = onMessage
        self.onPresence = onPresence
        self.onState = onState
    }
}

/// One joined (or joining) board topic.
@MainActor public protocol BoardChannel: AnyObject {
    var state: ChannelState { get }
    /// Broadcasts `event` with `payload` to the other devices on the topic.
    /// Dropped unless joined. Goes through the device's one token bucket
    /// (§4.3, `BroadcastBucket`): `patch` and `kick` wait for a token,
    /// anything else is not sent when the bucket is empty. Returns whether
    /// it was sent or queued (false: not joined, or no token — a `live`
    /// batch then keeps its points for the next one).
    @discardableResult func send(_ event: String, _ payload: [String: Any]) -> Bool
    /// Replaces this device's presence entry. Kept and sent again on every
    /// rejoin; sent once joined when called before.
    func track(_ presence: [String: Any])
    /// Everyone else's presence entry, one per presence key.
    func peers() -> [[String: Any]]
    /// Gives the server a new access token for this channel.
    func refreshToken(_ token: String)
    /// Leaves the topic for good. Does not call `onState`.
    func leave()
}

/// How the apps reach the live channels: Supabase Realtime today, maybe a
/// relay later (§4.7).
@MainActor public protocol RealtimeTransport: AnyObject {
    /// Joins `topic` (`board:<uuid>:<epoch>`, without Realtime's `realtime:`
    /// prefix) with presence key `<userId>:<deviceId>`. `presence`, when
    /// given, is tracked as soon as the channel is joined.
    func join(topic: String, presenceKey: String, presence: [String: Any]?, handlers: ChannelHandlers) -> BoardChannel
    /// A new access token for every channel, joined now or later.
    func refreshToken(_ token: String)
}

// ── Topics (§4.1, §4.2) ─────────────────────────────────────────────────

/// `board:<lower-case uuid>:<epoch>`.
public func boardTopic(_ boardId: String, _ epoch: Int) -> String {
    "board:\(boardId.lowercased()):\(epoch)"
}

/// The board and epoch of a topic, with the server's rule (`board_topic` in
/// the collaboration migration): a canonical lower-case uuid and a decimal
/// epoch without leading zeros. Nil for anything else.
public func parseBoardTopic(_ topic: String) -> (boardId: String, epoch: Int)? {
    let parts = topic.split(separator: ":", omittingEmptySubsequences: false)
    guard parts.count == 3, parts[0] == "board" else { return nil }
    let id = parts[1], epochText = parts[2]
    let groups = id.split(separator: "-", omittingEmptySubsequences: false).map(\.count)
    guard groups == [8, 4, 4, 4, 12] else { return nil }
    let hex = Set("0123456789abcdef")
    guard id.allSatisfy({ $0 == "-" || hex.contains($0) }) else { return nil }
    guard (1...18).contains(epochText.count), epochText.allSatisfy({ $0 >= "0" && $0 <= "9" }) else { return nil }
    if epochText.count > 1 && epochText.first == "0" { return nil }
    guard let epoch = Int(epochText) else { return nil }
    return (String(id), epoch)
}

// ── Frames (Phoenix protocol 1.0.0) ─────────────────────────────────────

/// Realtime's prefix on every channel topic.
public let REALTIME_TOPIC_PREFIX = "realtime:"

/// One message on the socket, as protocol 1.0.0 sends it: a JSON object
/// `{"topic", "event", "payload", "ref", "join_ref"}` (realtime-js with
/// `vsn: "1.0.0"` is `JSON.stringify` of exactly that).
public struct PhoenixFrame: Equatable {
    public var topic: String
    public var event: String
    /// A JSON object (strings, numbers, booleans, NSNull, arrays, objects).
    public var payload: [String: Any]
    public var ref: String?
    public var joinRef: String?

    public init(topic: String, event: String, payload: [String: Any] = [:], ref: String? = nil, joinRef: String? = nil) {
        self.topic = topic
        self.event = event
        self.payload = payload
        self.ref = ref
        self.joinRef = joinRef
    }

    public static func == (a: PhoenixFrame, b: PhoenixFrame) -> Bool {
        a.topic == b.topic && a.event == b.event && a.ref == b.ref && a.joinRef == b.joinRef
            && NSDictionary(dictionary: a.payload).isEqual(to: b.payload)
    }

    /// The frame as the text the socket sends. `ref` and `join_ref` are
    /// always present (null when absent): the server's V1 serializer
    /// requires `ref`. Keys are sorted, so the text is stable.
    public func encode() -> String {
        let object: [String: Any] = [
            "topic": topic,
            "event": event,
            "payload": payload,
            "ref": ref ?? NSNull(),
            "join_ref": joinRef ?? NSNull(),
        ]
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8)
        else { return "{}" }
        return text
    }

    /// A frame from the socket's text, or nil when it is not one. Refs may
    /// come as strings or numbers; a missing or null payload is `{}`.
    public static func decode(_ text: String) -> PhoenixFrame? {
        guard let data = text.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let topic = object["topic"] as? String,
              let event = object["event"] as? String
        else { return nil }
        func refText(_ value: Any?) -> String? {
            switch value {
            case let s as String: return s
            case let n as NSNumber: return n.stringValue
            default: return nil
            }
        }
        let payload = object["payload"] as? [String: Any] ?? [:]
        return PhoenixFrame(topic: topic, event: event, payload: payload, ref: refText(object["ref"]), joinRef: refText(object["join_ref"]))
    }

    // ── Builders: what the client sends ──

    /// `phx_join` for a private board channel, as realtime-js's
    /// `subscribe()` builds it: broadcast without self or ack, presence on
    /// with the key, no Postgres changes, and the access token.
    public static func join(topic: String, presenceKey: String, accessToken: String?, ref: String) -> PhoenixFrame {
        var payload: [String: Any] = [
            "config": [
                "broadcast": ["ack": false, "self": false],
                // No key: a topic without presence (the audience topic, §7.5).
                "presence": ["key": presenceKey, "enabled": !presenceKey.isEmpty],
                "postgres_changes": [Any](),
                "private": true,
            ] as [String: Any],
        ]
        if let accessToken { payload["access_token"] = accessToken }
        return PhoenixFrame(topic: REALTIME_TOPIC_PREFIX + topic, event: "phx_join", payload: payload, ref: ref, joinRef: ref)
    }

    public static func leave(topic: String, ref: String, joinRef: String) -> PhoenixFrame {
        PhoenixFrame(topic: REALTIME_TOPIC_PREFIX + topic, event: "phx_leave", payload: [:], ref: ref, joinRef: joinRef)
    }

    /// The socket's keep-alive, on topic `phoenix`, without a join ref.
    public static func heartbeat(ref: String) -> PhoenixFrame {
        PhoenixFrame(topic: "phoenix", event: "heartbeat", payload: [:], ref: ref, joinRef: nil)
    }

    /// A broadcast push: event `broadcast`, the app's event inside.
    public static func broadcast(topic: String, event: String, payload: [String: Any], ref: String, joinRef: String) -> PhoenixFrame {
        PhoenixFrame(
            topic: REALTIME_TOPIC_PREFIX + topic, event: "broadcast",
            payload: ["type": "broadcast", "event": event, "payload": payload],
            ref: ref, joinRef: joinRef
        )
    }

    /// Presence `track`: event `presence`, `{type, event: "track", payload}`.
    public static func presenceTrack(topic: String, presence: [String: Any], ref: String, joinRef: String) -> PhoenixFrame {
        PhoenixFrame(
            topic: REALTIME_TOPIC_PREFIX + topic, event: "presence",
            payload: ["type": "presence", "event": "track", "payload": presence],
            ref: ref, joinRef: joinRef
        )
    }

    /// A refreshed token for a joined channel (`setAuth` in realtime-js).
    public static func accessToken(topic: String, token: String, ref: String, joinRef: String) -> PhoenixFrame {
        PhoenixFrame(topic: REALTIME_TOPIC_PREFIX + topic, event: "access_token", payload: ["access_token": token], ref: ref, joinRef: joinRef)
    }

    // ── Reading what the server sends ──

    /// The topic without `realtime:`, or the topic as is.
    public var channelTopic: String {
        topic.hasPrefix(REALTIME_TOPIC_PREFIX) ? String(topic.dropFirst(REALTIME_TOPIC_PREFIX.count)) : topic
    }

    /// For `phx_reply`: `ok`, `error`, …
    public var replyStatus: String? { payload["status"] as? String }

    /// For `phx_reply`: the `response` object.
    public var replyResponse: [String: Any] { payload["response"] as? [String: Any] ?? [:] }

    /// For an incoming `broadcast`: the app's event and payload.
    public var broadcastMessage: (event: String, payload: [String: Any])? {
        guard event == "broadcast", let name = payload["event"] as? String else { return nil }
        return (name, payload["payload"] as? [String: Any] ?? [:])
    }

    /// Any text the server gave as the reason of an error (`reason` or
    /// `message` in a reply's response, or a `system` payload's `message`).
    public var errorText: String {
        let response = replyResponse
        let parts: [Any?] = [response["reason"], response["message"], payload["message"], payload["reason"]]
        return parts.compactMap { $0 as? String }.joined(separator: " ")
    }

    /// Whether an error says the server's policies refused this client
    /// (Realtime: "Unauthorized: You do not have permissions to read from
    /// this Channel topic: …").
    public var isAuthorisationError: Bool {
        let text = errorText.lowercased()
        return text.contains("unauthorized") || text.contains("permission")
    }
}

// ── Presence state (Phoenix Presence) ───────────────────────────────────

/// The presence entries on a channel, kept the way Phoenix Presence keeps
/// them: per key a list of metas (`phx_ref` names each), replaced by
/// `presence_state` and changed by `presence_diff`'s joins and leaves.
public struct PresenceTable {
    public private(set) var metas: [String: [[String: Any]]] = [:]

    public init() {}

    /// A `presence_state` payload: `{ key: { metas: [...] } }`.
    public mutating func applyState(_ payload: [String: Any]) {
        metas = [:]
        for (key, value) in payload { metas[key] = Self.metaList(value) }
    }

    /// A `presence_diff` payload: `{ joins: {...}, leaves: {...} }`.
    public mutating func applyDiff(_ payload: [String: Any]) {
        for (key, value) in payload["joins"] as? [String: Any] ?? [:] {
            let joined = Self.metaList(value)
            let joinedRefs = Set(joined.compactMap { $0["phx_ref"] as? String })
            let kept = (metas[key] ?? []).filter { meta in
                guard let ref = meta["phx_ref"] as? String else { return false }
                return !joinedRefs.contains(ref)
            }
            metas[key] = kept + joined
        }
        for (key, value) in payload["leaves"] as? [String: Any] ?? [:] {
            let leftRefs = Set(Self.metaList(value).compactMap { $0["phx_ref"] as? String })
            let kept = (metas[key] ?? []).filter { meta in
                guard let ref = meta["phx_ref"] as? String else { return false }
                return !leftRefs.contains(ref)
            }
            metas[key] = kept.isEmpty ? nil : kept
        }
    }

    public mutating func removeAll() { metas = [:] }

    /// One entry per key but `exceptKey` (the newest meta, without Phoenix's
    /// `phx_ref` / `phx_ref_prev`), sorted by key so the order is stable.
    public func peers(exceptKey: String) -> [[String: Any]] {
        metas.keys.sorted().compactMap { key in
            guard key != exceptKey, var meta = metas[key]?.last else { return nil }
            meta["phx_ref"] = nil
            meta["phx_ref_prev"] = nil
            return meta
        }
    }

    private static func metaList(_ value: Any) -> [[String: Any]] {
        (value as? [String: Any])?["metas"] as? [[String: Any]] ?? []
    }
}

// ── The client's rate limit (§4.3) ──────────────────────────────────────

/// A token bucket: `burst` tokens, refilled at `rate` per second, full at
/// the start. Times are in milliseconds on any clock that only goes forward.
public struct TokenBucket {
    public let rate: Double
    public let burst: Double
    public private(set) var tokens: Double
    private var last: Double?

    public init(rate: Double = CLIENT_MSG_PER_S, burst: Double = CLIENT_MSG_BURST) {
        self.rate = rate
        self.burst = burst
        self.tokens = burst
    }

    private mutating func refill(_ now: Double) {
        if let last, now > last {
            tokens = min(burst, tokens + (now - last) * rate / 1000)
        }
        if last == nil || now > last! { last = now }
    }

    /// Takes a token if there is one.
    public mutating func take(now: Double) -> Bool {
        refill(now)
        guard tokens >= 1 - Self.epsilon else { return false }
        tokens = max(0, tokens - 1)
        return true
    }

    /// Whole milliseconds until a token is there (0 when one is there now), as the web's `waitMs`.
    public mutating func wait(now: Double) -> Double {
        refill(now)
        return tokens >= 1 - Self.epsilon ? 0 : ((1 - tokens) * 1000 / rate).rounded(.up)
    }

    /// Rounding slack, so waiting exactly `wait(now:)` always yields a token.
    private static let epsilon = 1e-9
}

/// The device's one token bucket over every broadcast it sends — patches,
/// kicks, cursors and live batches alike (§4.3; the twin of the web's
/// `DeviceSends`, vector realtime.tokenBucket): CLIENT_MSG_PER_S a second,
/// bursts of CLIENT_MSG_BURST. A `cursor` or a `live` batch goes only if a
/// token is there now (a cursor is then dropped, a batch's points wait for
/// the next); a `patch`, a `kick` and a live stream's end batch wait for a
/// token, in order.
public struct BroadcastBucket<Item> {
    public private(set) var bucket: TokenBucket
    /// Messages waiting for a token, oldest first.
    public private(set) var waiting: [Item] = []

    public init(rate: Double = CLIENT_MSG_PER_S, burst: Double = CLIENT_MSG_BURST) {
        bucket = TokenBucket(rate: rate, burst: burst)
    }

    /// Whether a broadcast waits for a token rather than going now or not at all.
    public static func waits(_ event: String, _ payload: [String: Any]) -> Bool {
        if event == "patch" || event == "kick" || event == "summon" { return true }
        return (event == "live" || event == "laser") && payload["end"] is String
    }

    /// Takes a token for a message that goes now; false: none there (nothing sent).
    public mutating func now(_ at: Double) -> Bool { bucket.take(now: at) }

    /// Queues a message that waits for a token, after whatever already waits.
    public mutating func queue(_ item: Item) { waiting.append(item) }

    /// Milliseconds until the oldest queued message may go (nil: none waits).
    public mutating func waitMs(now: Double) -> Double? {
        waiting.isEmpty ? nil : bucket.wait(now: now)
    }

    /// Whole milliseconds until a token is there, taking none (0: one is there now).
    public mutating func tokenWaitMs(now: Double) -> Double { bucket.wait(now: now) }

    /// The oldest queued message, when a token is there for it.
    public mutating func release(now: Double) -> Item? {
        guard !waiting.isEmpty, bucket.take(now: now) else { return nil }
        return waiting.removeFirst()
    }

    /// Forgets queued messages (the socket closed, or their channel was left).
    public mutating func removeWaiting(where drop: (Item) -> Bool) {
        waiting.removeAll(where: drop)
    }
}
