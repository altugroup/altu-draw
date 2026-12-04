// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

// Supabase Realtime over a WebSocket, by hand (spec/collaboration.md §4.7):
// Phoenix channel protocol 1.0.0, as realtime-js speaks it with
// `vsn: "1.0.0"`. One socket for all channels, opened on the first join and
// closed when the last channel is left.

// ── The socket ──────────────────────────────────────────────────────────

/// A text WebSocket. Counts as open once `connect()` is called (sends made
/// before the handshake completes wait for it); `onClose` reports a drop,
/// never a `close()` asked for.
@MainActor public protocol WebSocketConnection: AnyObject {
    var onText: ((String) -> Void)? { get set }
    var onClose: ((Error?) -> Void)? { get set }
    func connect()
    func send(_ text: String)
    func close()
}

/// `URLSessionWebSocketTask` on an ephemeral session.
@MainActor public final class URLSessionWebSocket: WebSocketConnection {
    public var onText: ((String) -> Void)?
    public var onClose: ((Error?) -> Void)?
    private let url: URL
    private let session: URLSession
    private var task: URLSessionWebSocketTask?

    public init(url: URL) {
        self.url = url
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration)
    }

    public func connect() {
        let task = session.webSocketTask(with: url)
        self.task = task
        task.resume()
        receive(task)
    }

    private func receive(_ task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            Task { @MainActor in
                guard let self, self.task === task else { return }
                switch result {
                case .success(.string(let text)):
                    self.onText?(text)
                    self.receive(task)
                case .success(.data(let data)):
                    if let text = String(data: data, encoding: .utf8) { self.onText?(text) }
                    self.receive(task)
                case .success:
                    self.receive(task)
                case .failure(let error):
                    self.failed(task, error)
                }
            }
        }
    }

    private func failed(_ task: URLSessionWebSocketTask, _ error: Error?) {
        guard self.task === task else { return }
        self.task = nil
        task.cancel()
        onClose?(error)
    }

    public func send(_ text: String) {
        guard let task else { return }
        task.send(.string(text)) { [weak self] error in
            guard let error else { return }
            Task { @MainActor in self?.failed(task, error) }
        }
    }

    public func close() {
        let task = self.task
        self.task = nil
        task?.cancel(with: .normalClosure, reason: nil)
    }
}

// ── The transport ───────────────────────────────────────────────────────

/// The Realtime client of the iPad app. All of it runs on the main actor;
/// the socket factory, clock and sleep are injectable for tests.
@MainActor public final class PhoenixRealtime: RealtimeTransport {
    public typealias SocketFactory = @MainActor (URL) -> WebSocketConnection

    /// Seconds between heartbeats; a heartbeat still unanswered when the
    /// next is due means the connection is gone.
    public static let heartbeatInterval: Double = 25
    /// Seconds to wait before reconnect attempt 1, 2, 3, 4, and then every
    /// later one (§4.7). Also used for rejoining one channel after an error.
    public static let reconnectSchedule: [Double] = [1, 2, 5, 10, 30]

    /// `wss://<project>/realtime/v1/websocket?apikey=…&vsn=1.0.0`.
    public let socketURL: URL
    private let tokenProvider: @Sendable () async -> String?
    private let makeSocket: SocketFactory
    private let now: @MainActor () -> Double
    private let sleep: @MainActor (Double) async -> Void

    private enum Phase { case idle, connecting, open, backingOff }
    private var phase = Phase.idle
    private var socket: WebSocketConnection?
    /// Bumped whenever the socket is replaced or closed, so work started for
    /// an older socket stops.
    private var generation = 0
    private var refCounter = 0
    private var pendingHeartbeat: String?
    private var attempts = 0
    private var accessToken: String?
    private var channels: [PhoenixChannel] = []
    /// The device's one bucket over every broadcast (§4.3).
    private var bucket = BroadcastBucket<(channel: PhoenixChannel, event: String, payload: [String: Any])>()
    private var draining = false
    /// The heartbeat loop and the reconnect wait, cancelled when no longer
    /// needed (the default sleep ends early on cancellation).
    private var heartbeatTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?

    /// - Parameters:
    ///   - url: the Supabase project URL (`https://<ref>.supabase.co`).
    ///   - apiKey: the project's anon (publishable) key.
    ///   - token: a valid access token of the session, or nil; asked on every
    ///     (re)connect.
    ///   - makeSocket: the WebSocket for a URL.
    ///   - now: a clock in milliseconds that only goes forward.
    ///   - sleep: waits the given number of seconds.
    public init(
        url: URL,
        apiKey: String,
        token: @escaping @Sendable () async -> String?,
        makeSocket: @escaping SocketFactory = { URLSessionWebSocket(url: $0) },
        now: @escaping @MainActor () -> Double = { ProcessInfo.processInfo.systemUptime * 1000 },
        sleep: @escaping @MainActor (Double) async -> Void = { seconds in
            try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
        }
    ) {
        socketURL = Self.socketURL(url, apiKey: apiKey)
        tokenProvider = token
        self.makeSocket = makeSocket
        self.now = now
        self.sleep = sleep
    }

    /// The socket URL for a project URL: `ws` for `http`, `wss` otherwise.
    public static func socketURL(_ url: URL, apiKey: String) -> URL {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        components.scheme = components.scheme?.lowercased() == "http" ? "ws" : "wss"
        let base = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
        components.path = base + "/realtime/v1/websocket"
        components.queryItems = [URLQueryItem(name: "apikey", value: apiKey), URLQueryItem(name: "vsn", value: "1.0.0")]
        return components.url!
    }

    // ── RealtimeTransport ──

    public func join(topic: String, presenceKey: String, presence: [String: Any]?, handlers: ChannelHandlers) -> BoardChannel {
        let channel = PhoenixChannel(transport: self, topic: topic, presenceKey: presenceKey, presence: presence, handlers: handlers)
        channels.append(channel)
        switch phase {
        case .idle: connect()
        case .open: sendJoin(channel)
        case .connecting, .backingOff: break // joined once the socket is open
        }
        return channel
    }

    public func refreshToken(_ token: String) {
        guard token != accessToken else { return }
        accessToken = token
        for channel in channels where channel.state == .joined {
            sendAccessToken(channel, token)
        }
    }

    /// Reconnects at once if a reconnect is waiting (the app came to the
    /// front, or the device went online); on an open socket, checks it with
    /// a heartbeat.
    public func reconnectNow() {
        switch phase {
        case .backingOff:
            attempts = 0
            connect()
        case .open:
            if pendingHeartbeat != nil {
                dropped(generation)
            } else {
                sendHeartbeat()
            }
        case .idle, .connecting:
            break
        }
    }

    // ── The socket's life ──

    private func makeRef() -> String {
        refCounter += 1
        return String(refCounter)
    }

    private func push(_ frame: PhoenixFrame) {
        socket?.send(frame.encode())
    }

    private func connect() {
        reconnectTask?.cancel()
        reconnectTask = nil
        generation += 1
        let gen = generation
        phase = .connecting
        let socket = makeSocket(socketURL)
        self.socket = socket
        socket.onText = { [weak self] text in
            guard let self, gen == self.generation else { return }
            self.received(text)
        }
        socket.onClose = { [weak self] _ in
            self?.dropped(gen)
        }
        socket.connect()
        let provider = tokenProvider
        Task { [weak self] in
            let token = await provider()
            guard let self, gen == self.generation else { return }
            if let token { self.accessToken = token }
            self.phase = .open
            for channel in self.channels { self.sendJoin(channel) }
            self.heartbeat(gen)
        }
    }

    private func heartbeat(_ gen: Int) {
        heartbeatTask?.cancel()
        heartbeatTask = Task { [weak self] in
            while true {
                guard let sleep = self?.sleep else { return }
                await sleep(Self.heartbeatInterval)
                guard let self, gen == self.generation else { return }
                if self.pendingHeartbeat != nil {
                    self.dropped(gen)
                    return
                }
                self.sendHeartbeat()
            }
        }
    }

    private func sendHeartbeat() {
        let ref = makeRef()
        pendingHeartbeat = ref
        push(.heartbeat(ref: ref))
    }

    /// The connection is gone: every channel goes back to joining, and the
    /// socket is opened again after the back-off.
    private func dropped(_ gen: Int) {
        guard gen == generation, socket != nil else { return }
        teardownSocket()
        for channel in channels {
            channel.joinRef = nil
            channel.rejoinPending = false
            channel.clearPresence()
            channel.setState(.joining)
        }
        guard !channels.isEmpty else {
            phase = .idle
            return
        }
        phase = .backingOff
        attempts += 1
        let delay = Self.reconnectSchedule[min(attempts, Self.reconnectSchedule.count) - 1]
        let gen = generation
        let sleep = self.sleep
        reconnectTask = Task { [weak self] in
            await sleep(delay)
            guard let self, gen == self.generation, self.phase == .backingOff else { return }
            self.connect()
        }
    }

    private func teardownSocket() {
        generation += 1
        heartbeatTask?.cancel()
        heartbeatTask = nil
        pendingHeartbeat = nil
        bucket.removeWaiting { _ in true }
        socket?.onText = nil
        socket?.onClose = nil
        socket?.close()
        socket = nil
    }

    /// Closes the socket once no channel is left.
    private func closeIfUnused() {
        guard channels.isEmpty else { return }
        teardownSocket()
        phase = .idle
        attempts = 0
    }

    // ── Channels ──

    fileprivate func sendJoin(_ channel: PhoenixChannel) {
        guard phase == .open, channel.isActive else { return }
        let ref = makeRef()
        channel.joinRef = ref
        channel.rejoinPending = false
        channel.setState(.joining)
        push(.join(topic: channel.topic, presenceKey: channel.presenceKey, accessToken: accessToken, ref: ref))
    }

    fileprivate func sendAccessToken(_ channel: PhoenixChannel, _ token: String) {
        guard phase == .open, channel.state == .joined, let joinRef = channel.joinRef else { return }
        push(.accessToken(topic: channel.topic, token: token, ref: makeRef(), joinRef: joinRef))
    }

    fileprivate func channelToken(_ channel: PhoenixChannel, _ token: String) {
        accessToken = token
        sendAccessToken(channel, token)
    }

    fileprivate func sendTrack(_ channel: PhoenixChannel) {
        guard phase == .open, channel.state == .joined, let joinRef = channel.joinRef, let presence = channel.presence else { return }
        push(.presenceTrack(topic: channel.topic, presence: presence, ref: makeRef(), joinRef: joinRef))
    }

    /// A broadcast through the device's bucket (§4.3).
    fileprivate func send(_ channel: PhoenixChannel, _ event: String, _ payload: [String: Any]) -> Bool {
        guard phase == .open, channel.state == .joined else { return false }
        if BroadcastBucket<Any>.waits(event, payload) {
            // In order: at once when nothing waits and a token is there.
            if bucket.waiting.isEmpty && bucket.now(now()) {
                pushBroadcast(channel, event, payload)
            } else {
                bucket.queue((channel, event, payload))
                drain()
            }
            return true
        }
        guard bucket.now(now()) else { return false }
        pushBroadcast(channel, event, payload)
        return true
    }

    private func pushBroadcast(_ channel: PhoenixChannel, _ event: String, _ payload: [String: Any]) {
        guard let joinRef = channel.joinRef else { return }
        push(.broadcast(topic: channel.topic, event: event, payload: payload, ref: makeRef(), joinRef: joinRef))
    }

    /// Sends the waiting `patch` and `kick` messages as tokens come back.
    private func drain() {
        guard !draining else { return }
        draining = true
        let sleep = self.sleep
        Task { [weak self] in
            while let self, let wait = self.bucket.waitMs(now: self.now()) {
                if wait > 0 { await sleep(wait / 1000) }
                guard let next = self.bucket.release(now: self.now()) else { continue }
                if self.phase == .open, next.channel.state == .joined {
                    self.pushBroadcast(next.channel, next.event, next.payload)
                }
            }
            self?.draining = false
        }
    }

    fileprivate func leave(_ channel: PhoenixChannel) {
        guard channel.isActive else { return }
        if phase == .open, let joinRef = channel.joinRef {
            push(.leave(topic: channel.topic, ref: makeRef(), joinRef: joinRef))
        }
        forget(channel)
        channel.state = .closed
        closeIfUnused()
    }

    private func forget(_ channel: PhoenixChannel) {
        channel.isActive = false
        channel.joinRef = nil
        channels.removeAll { $0 === channel }
        bucket.removeWaiting { $0.channel === channel }
    }

    // ── What the server sends ──

    private func received(_ text: String) {
        guard let frame = PhoenixFrame.decode(text) else { return }
        attempts = 0 // the connection works
        if frame.topic == "phoenix" {
            if frame.event == "phx_reply", frame.ref != nil, frame.ref == pendingHeartbeat { pendingHeartbeat = nil }
            return
        }
        let topic = frame.channelTopic
        let members = channels.filter { $0.topic == topic && (frame.joinRef == nil || frame.joinRef == $0.joinRef) }
        for channel in members where channel.isActive {
            handle(frame, channel)
        }
    }

    private func handle(_ frame: PhoenixFrame, _ channel: PhoenixChannel) {
        switch frame.event {
        case "phx_reply":
            guard frame.ref != nil, frame.ref == channel.joinRef, channel.state == .joining else { return }
            if frame.replyStatus == "ok" {
                channel.attempts = 0
                channel.setState(.joined)
                sendTrack(channel)
                channel.handlers.onState(.joined)
            } else {
                failed(channel, frame)
            }
        case "phx_error", "phx_close":
            failed(channel, frame)
        case "system":
            if (frame.payload["status"] as? String) == "error" { failed(channel, frame) }
        case "presence_state":
            channel.table.applyState(frame.payload)
            channel.handlers.onPresence(channel.peers())
        case "presence_diff":
            channel.table.applyDiff(frame.payload)
            channel.handlers.onPresence(channel.peers())
        case "broadcast":
            guard channel.state == .joined, let message = frame.broadcastMessage else { return }
            channel.handlers.onMessage(message.event, message.payload)
        default:
            break
        }
    }

    /// The server refused or closed one channel. A refusal by its policies
    /// is final (`denied`); anything else rejoins after the back-off, with
    /// a fresh token.
    private func failed(_ channel: PhoenixChannel, _ frame: PhoenixFrame) {
        if frame.isAuthorisationError {
            forget(channel)
            channel.clearPresence()
            channel.state = .denied
            channel.handlers.onState(.denied)
            closeIfUnused()
            return
        }
        guard !channel.rejoinPending else { return }
        channel.rejoinPending = true
        channel.joinRef = nil
        channel.clearPresence()
        channel.setState(.joining)
        channel.attempts += 1
        let delay = Self.reconnectSchedule[min(channel.attempts, Self.reconnectSchedule.count) - 1]
        let gen = generation
        let sleep = self.sleep
        let provider = tokenProvider
        Task { [weak self, weak channel] in
            await sleep(delay)
            guard let self, let channel, gen == self.generation, channel.isActive, channel.rejoinPending else { return }
            if let token = await provider() { self.accessToken = token }
            guard gen == self.generation, channel.isActive, channel.rejoinPending else { return }
            self.sendJoin(channel)
        }
    }
}

// ── One channel ─────────────────────────────────────────────────────────

@MainActor final class PhoenixChannel: BoardChannel {
    private weak var transport: PhoenixRealtime?
    let topic: String
    let presenceKey: String
    let handlers: ChannelHandlers
    fileprivate(set) var presence: [String: Any]?
    fileprivate(set) var state = ChannelState.joining
    fileprivate var joinRef: String?
    fileprivate var table = PresenceTable()
    fileprivate var attempts = 0
    fileprivate var rejoinPending = false
    /// False once left or denied: never joined again.
    fileprivate var isActive = true

    fileprivate init(transport: PhoenixRealtime, topic: String, presenceKey: String, presence: [String: Any]?, handlers: ChannelHandlers) {
        self.transport = transport
        self.topic = topic
        self.presenceKey = presenceKey
        self.presence = presence
        self.handlers = handlers
    }

    /// Sets the state, telling the store when it changed (`.joined` is told
    /// by the caller, after every join).
    fileprivate func setState(_ next: ChannelState) {
        guard state != next else { return }
        state = next
        if next != .joined { handlers.onState(next) }
    }

    fileprivate func clearPresence() {
        guard !table.metas.isEmpty else { return }
        table.removeAll()
        handlers.onPresence([])
    }

    @discardableResult func send(_ event: String, _ payload: [String: Any]) -> Bool {
        transport?.send(self, event, payload) ?? false
    }

    func track(_ presence: [String: Any]) {
        self.presence = presence
        transport?.sendTrack(self)
    }

    func peers() -> [[String: Any]] {
        table.peers(exceptKey: presenceKey)
    }

    func refreshToken(_ token: String) {
        transport?.channelToken(self, token)
    }

    func leave() {
        transport?.leave(self)
    }
}
