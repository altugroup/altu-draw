// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
@testable import CanvasStore

/// A Realtime server in memory for store tests. Channels on the same topic
/// receive each other's broadcasts (never their own: `self: false`) and
/// presence; joins, broadcasts and presence arrive on a later main-actor
/// turn, like a network would. `settle()` waits until nothing is in flight.
///
/// ```swift
/// let hub = FakeRealtimeHub()
/// let a = hub.transport(user: "anna"), b = hub.transport(user: "bo")
/// let ca = a.join(topic: t, presenceKey: "anna:d1", presence: nil, handlers: ...)
/// await hub.settle()            // both joined, onState(.joined) called
/// ca.send("patch", ["v": 1, "seq": 3])
/// await hub.settle()            // b's onMessage("patch", ...) has run
/// ```
@MainActor final class FakeRealtimeHub {
    /// Refuses a join (the channel becomes `.denied`). Asked on every join
    /// and on every rejoin after `reconnect(user:)`.
    var deny: (String, String) -> Bool = { _, _ in false }
    /// An empty token bucket for a user's event (user, event): the send is
    /// refused, as `BroadcastBucket` refuses a `live`, `laser` or `cursor`.
    /// A message that waits for a token (`BroadcastBucket.waits`) is never
    /// refused: the real transport queues it.
    var refuse: (String, String) -> Bool = { _, _ in false }
    /// Every broadcast a joined channel sent, in order.
    private(set) var sent: [(user: String, topic: String, event: String, payload: [String: Any])] = []
    /// Every token given to `refreshToken`, per user.
    private(set) var tokens: [String: [String]] = [:]

    fileprivate var channels: [FakeBoardChannel] = []
    private var queue: [() -> Void] = []
    private var flushScheduled = false

    func transport(user: String) -> FakeRealtimeTransport {
        FakeRealtimeTransport(hub: self, user: user)
    }

    /// The channels joined (or joining) on a topic, of every user.
    func channels(topic: String) -> [FakeBoardChannel] {
        channels.filter { $0.topic == topic }
    }

    /// A server-originated broadcast (`rotate`, …) to every joined channel
    /// on the topic.
    func serverSend(topic: String, event: String, payload: [String: Any]) {
        for channel in channels where channel.topic == topic {
            later { [weak channel] in
                guard let channel, channel.state == .joined else { return }
                channel.handlers.onMessage(event, payload)
            }
        }
    }

    /// The user's connection drops and comes back: each of their channels
    /// goes to `.joining` and is joined again (or denied, by `deny`).
    func reconnect(user: String) {
        for channel in channels where channel.user == user {
            channel.setState(.joining)
            presenceChanged(channel.topic)
            admit(channel)
        }
    }

    /// Waits until every queued delivery has run, including those that the
    /// handlers queue in turn.
    func settle() async {
        var idle = 0
        while idle < 3 {
            if queue.isEmpty {
                idle += 1
            } else {
                idle = 0
                flush()
            }
            await Task.yield()
        }
    }

    // ── For the fake transport and channels ──

    fileprivate func later(_ work: @escaping () -> Void) {
        queue.append(work)
        guard !flushScheduled else { return }
        flushScheduled = true
        Task { @MainActor [weak self] in self?.flush() }
    }

    private func flush() {
        flushScheduled = false
        while !queue.isEmpty {
            let work = queue.removeFirst()
            work()
        }
    }

    fileprivate func join(_ channel: FakeBoardChannel) {
        channels.append(channel)
        admit(channel)
    }

    private func admit(_ channel: FakeBoardChannel) {
        later { [weak self, weak channel] in
            guard let self, let channel, channel.state == .joining, self.channels.contains(where: { $0 === channel }) else { return }
            if self.deny(channel.user, channel.topic) {
                self.channels.removeAll { $0 === channel }
                channel.state = .denied
                channel.handlers.onState(.denied)
                self.presenceChanged(channel.topic)
                return
            }
            channel.setState(.joined)
            channel.handlers.onState(.joined)
            self.presenceChanged(channel.topic)
        }
    }

    fileprivate func broadcast(_ from: FakeBoardChannel, _ event: String, _ payload: [String: Any]) -> Bool {
        guard from.state == .joined else { return false }
        if refuse(from.user, event) && !BroadcastBucket<Any>.waits(event, payload) { return false }
        defer { deliver(from, event, payload) }
        return true
    }

    private func deliver(_ from: FakeBoardChannel, _ event: String, _ payload: [String: Any]) {
        sent.append((user: from.user, topic: from.topic, event: event, payload: payload))
        for channel in channels where channel !== from && channel.topic == from.topic {
            later { [weak channel] in
                guard let channel, channel.state == .joined else { return }
                channel.handlers.onMessage(event, payload)
            }
        }
    }

    fileprivate func leave(_ channel: FakeBoardChannel) {
        channels.removeAll { $0 === channel }
        presenceChanged(channel.topic)
    }

    fileprivate func refreshToken(user: String, _ token: String) {
        tokens[user, default: []].append(token)
    }

    /// Tells every joined channel on the topic about the others' presence.
    fileprivate func presenceChanged(_ topic: String) {
        later { [weak self] in
            guard let self else { return }
            for channel in self.channels where channel.topic == topic && channel.state == .joined {
                channel.handlers.onPresence(channel.peers())
            }
        }
    }

    /// Presence entries of joined channels on the topic, but `exceptKey`.
    fileprivate func peers(topic: String, exceptKey: String) -> [[String: Any]] {
        channels
            .filter { $0.topic == topic && $0.state == .joined && $0.presenceKey != exceptKey }
            .sorted { $0.presenceKey < $1.presenceKey }
            .compactMap(\.presence)
    }
}

@MainActor final class FakeRealtimeTransport: RealtimeTransport {
    let hub: FakeRealtimeHub
    let user: String
    /// The channels this transport joined, in order (left ones included).
    private(set) var joined: [FakeBoardChannel] = []

    fileprivate init(hub: FakeRealtimeHub, user: String) {
        self.hub = hub
        self.user = user
    }

    func join(topic: String, presenceKey: String, presence: [String: Any]?, handlers: ChannelHandlers) -> BoardChannel {
        let channel = FakeBoardChannel(hub: hub, user: user, topic: topic, presenceKey: presenceKey, presence: presence, handlers: handlers)
        joined.append(channel)
        hub.join(channel)
        return channel
    }

    func refreshToken(_ token: String) {
        hub.refreshToken(user: user, token)
    }
}

@MainActor final class FakeBoardChannel: BoardChannel {
    private weak var hub: FakeRealtimeHub?
    let user: String
    let topic: String
    let presenceKey: String
    let handlers: ChannelHandlers
    fileprivate(set) var presence: [String: Any]?
    fileprivate(set) var state = ChannelState.joining

    fileprivate init(hub: FakeRealtimeHub, user: String, topic: String, presenceKey: String, presence: [String: Any]?, handlers: ChannelHandlers) {
        self.hub = hub
        self.user = user
        self.topic = topic
        self.presenceKey = presenceKey
        self.presence = presence
        self.handlers = handlers
    }

    fileprivate func setState(_ next: ChannelState) {
        guard state != next else { return }
        state = next
        if next == .joining { handlers.onState(.joining) }
    }

    @discardableResult func send(_ event: String, _ payload: [String: Any]) -> Bool {
        hub?.broadcast(self, event, payload) ?? false
    }

    func track(_ presence: [String: Any]) {
        self.presence = presence
        if state == .joined { hub?.presenceChanged(topic) }
    }

    func peers() -> [[String: Any]] {
        hub?.peers(topic: topic, exceptKey: presenceKey) ?? []
    }

    func refreshToken(_ token: String) {
        hub?.refreshToken(user: user, token)
    }

    func leave() {
        guard state != .closed, state != .denied else { return }
        state = .closed
        hub?.leave(self)
    }
}
