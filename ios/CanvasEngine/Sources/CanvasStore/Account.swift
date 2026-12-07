// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import Foundation

/// One signed-in account on this device: its local database, the outbox and
/// the library, board, sticker and file stores built on them.
/// Mirrors web/src/app/_lib/store/account.ts (without the import of data from
/// before accounts, which is the web's alone: spec §17.6).

/// How often a visible app looks for other devices' changes.
public let CHECK_MS = 30_000.0

/// Why the paywall is asked for (web: `PaywallReason`).
public enum PaywallReason: String, Sendable {
    case canvases, bytes, settings
    /// The owner pressed Share without Plus (collaboration §3.1).
    case sharing
}

public enum SyncReason: Sendable {
    case start, front, timer
}

@MainActor
public final class Account {
    public let user: SessionUser
    public let db: DbQueue
    public let remote: Remote
    public let device: String
    public private(set) var outbox: Outbox!
    public let files: AccountFiles
    public private(set) var boards: BoardStore!
    public private(set) var library: LibraryStore!
    public private(set) var stickers: StickerStore!
    /// The account's quick colours and My colours (spec §9.3).
    public private(set) var preferences: PreferencesStore!
    public private(set) var billing: BillingStore!
    /// What other people share with this account (collaboration §1.9).
    public private(set) var shared: SharedStore!
    /// Pushed sync of the open board (collaboration §4).
    public private(set) var live: LiveSync!
    /// Comment pins of the open board (collaboration §7.6).
    public private(set) var comments: CommentsStore!
    /// `app_config`'s sharing switch and tuning; sharing UI shows only when enabled.
    public internal(set) var sharingConfig = SharingConfig()
    /// The account's own profile (collaboration §2.1); nil until known or when it has none.
    public internal(set) var profile: Profile?
    /// Whether the profile has been asked of the server (nil `profile` then means "none yet").
    public internal(set) var profileKnown = false
    /// Told of things the person should hear about (a refused change, a lost board).
    public var onNotice: ((ShareNotice) -> Void)?
    /// The people this account blocked, as last read (collaboration §13.2).
    public internal(set) var blockedIds: Set<String> = []
    /// Screens showing the library: it is reloaded on the 30 s timer for them.
    public var libraryWatchers = 0
    private var disposed = false
    private let onChange: () -> Void
    private let openPaywall: (PaywallReason) -> Void

    public init(
        user: SessionUser, db: DbQueue, remote: Remote, device: String, onChange: @escaping () -> Void,
        openPaywall: @escaping (PaywallReason) -> Void = { _ in }, realtime: RealtimeTransport? = nil
    ) {
        self.user = user
        self.db = db
        self.remote = remote
        self.device = device
        self.onChange = onChange
        self.openPaywall = openPaywall
        files = AccountFiles(userId: user.id, db: db.db, remote: remote)
        outbox = Outbox(
            db: db, send: { [weak self] op in try await self?.send(op) },
            onChange: { [weak self] in
                onChange()
                self?.shared?.outboxChanged()
            },
            onRejected: { [weak self] key, op, code in self?.refused(key, op, code) }
        )
        billing = BillingStore(db: db, remote: remote) { [weak self] previous, next in
            guard let self else { return }
            // Subscribed (or billing was switched off): what a plan limit held
            // back is sent now, and what was refused behind it.
            let freed = !next.billing_enabled || next.entitled
            if freed && self.outbox.state.failed > 0 {
                Task { await self.outbox.retryFailed { $0.code == PLAN_LIMIT_CODE || $0.code == READ_ONLY_CODE || $0.code == "P0002" } }
            } else if self.outbox.state.failed > 0 {
                // Still on the free plan, but a board stopped being read-only (the
                // account is down to the limit): what was refused for it is sent.
                let now = Set(next.read_only_canvases ?? [])
                let opened = Set(previous?.read_only_canvases ?? []).subtracting(now)
                if !opened.isEmpty {
                    Task {
                        await self.outbox.retryFailed { entry in
                            if entry.code == READ_ONLY_CODE, case .patch(let boardId, _, _) = entry.op { return opened.contains(boardId) }
                            return false
                        }
                    }
                }
            }
            if previous != next { onChange() }
        }
        boards = BoardStore(BoardStore.Deps(
            db: db, device: device, files: files, isDeleted: { [weak self] in self?.library.isDeleted($0) ?? false },
            isReadOnly: { [weak self] in self?.isReadOnlyBoard($0) ?? false }, outbox: outbox, remote: remote,
            isOwn: { [weak self] in !(self?.shared.isShared($0) ?? false) }
        ))
        library = LibraryStore(LibraryStore.Deps(
            boards: boards, db: db, isReadOnly: { [weak self] in self?.billing.isReadOnly($0) ?? false }, onChange: onChange, outbox: outbox,
            remote: remote, userId: user.id, onForeignRows: { [weak self] rows in await self?.shared.ingest(rows) }
        ))
        shared = SharedStore(SharedStore.Deps(userId: user.id, db: db, boards: boards, outbox: outbox, remote: remote, onChange: onChange))
        live = LiveSync(LiveSync.Deps(
            transport: realtime, userId: user.id, device: device, boards: boards,
            access: { [weak self] id in await self?.checkAccess(id) },
            isShared: { [weak self] id in self?.boardIsShared(id) ?? false },
            tuning: { [weak self] in self?.sharingConfig.tuning ?? RealtimeTuning() },
            profile: { [weak self] in self?.profile },
            people: { [weak self] id in try? await self?.remote.nodePeople(id) },
            maxLiveEditors: { [weak self] in self?.sharingConfig.shareMaxLiveEditors },
            limitChanged: { [weak self] in self?.publishChange() }
        ))
        // While others are on the board's channel its patches go after LIVE_UPLOAD_MS (collaboration §4.5).
        boards.uploadDelay = { [weak self] id in
            guard let self, self.live.othersPresent(id) else { return UPLOAD_MS }
            return self.sharingConfig.tuning.liveUploadMs
        }
        comments = CommentsStore(CommentsStore.Deps(
            boards: boards, remote: remote, db: db,
            isShared: { [weak self] id in self?.boardIsShared(id) ?? false },
            isOwner: { [weak self] id in !(self?.shared.isShared(id) ?? false) },
            selfName: { [weak self] in self?.profile?.displayName },
            selfColour: { [weak self] in self?.profile?.colour },
            userId: user.id
        ))
        stickers = StickerStore(db: db, remote: remote, outbox: outbox)
        preferences = PreferencesStore(db: db, remote: remote, outbox: outbox)
    }

    public func load() async {
        await outbox.load()
        await shared.load()
        sharingConfig = await db.get(SharingConfig.self, .meta, "sharingConfig") ?? SharingConfig()
        profile = await db.get(Profile.self, .meta, "profile")
        profileKnown = profile != nil
        await library.load()
        await stickers.load()
        await preferences.load()
        await billing.load()
    }

    /// The server refused a change for good. A plan limit shows the paywall:
    /// a new board stays on this device, held until there is room for it; a
    /// restore from the Trash is undone.
    private func refused(_ key: String, _ op: OutboxOp, _ code: String?) {
        if sharingRefused(key, op, code) { return }
        if code == READ_ONLY_CODE {
            // The board is read-only on the free plan and this device did not
            // know (the change was made offline, or just before the plan ended).
            // A save stays on this device: the board's copy here keeps it, the
            // entry is set aside, and both are sent if the account subscribes
            // (or gets down to the limit). A rename is taken back.
            if case .nodeUpdate = op {
                Task {
                    await self.outbox.discard(key: key)
                    try? await self.library.refresh()
                }
            }
            Task { try? await self.billing.refresh() }
            return
        }
        if code != PLAN_LIMIT_CODE { return }
        if case .nodeUpdate(let id, let patch) = op, patch.deleted == false {
            library.undoRestore(id)
            Task { await self.outbox.discard(key: key) }
        }
        Task { try? await self.billing.refresh() }
        if case .file = op { openPaywall(.bytes) } else { openPaywall(.canvases) }
    }

    /// Whether the board has saves the server refused because it is
    /// read-only: they exist on this device only.
    public func unsyncedReadOnly(_ id: String) -> Bool {
        outbox.failedEntries().contains { entry in
            if entry.code == READ_ONLY_CODE, case .patch(let boardId, _, _) = entry.op { return boardId == id }
            return false
        }
    }

    /// Carry out one outbox entry.
    private func send(_ op: OutboxOp) async throws {
        switch op {
        case .nodeInsert(let row):
            try await remote.insertNode(row)
        case .nodeUpdate(let id, let patch):
            try await remote.updateNode(id, patch)
        case .nodePurge(let id, let kind):
            if kind == .canvas {
                let unused = try await remote.unusedBoardFiles(id, [])
                try await remote.removeFiles(unused.map(\.path))
            }
            try await remote.deleteNode(id)
        case .file(let boardId, let ext, let hash):
            // A shared board's files are in its owner's folder (collaboration §2.12).
            try await files.ensureRemote(boardId, hash, ext, owner: shared.isShared(boardId) ? shared.ownerOf(boardId) : nil)
        case .sticker(let row):
            try await remote.upsertSticker(row)
        case .preferences(let row):
            try await remote.upsertPreferences(row)
        case .patch(let boardId, let body, let patchId):
            let packed = try deflateMessage([UInt8](body))
            let seq = try await remote.appendPatch(boardId, patchId, packed)
            Task {
                // Only a patch stored just now is announced to the others (collaboration §4.3).
                if await self.boards.patchSent(boardId, seq, packed.count) { self.live.patchStored(boardId, seq, packed) }
            }
        }
    }

    /// Catch up with the server: send what is queued, look for changes to the
    /// open board, and reload the library and stickers. Called when the app
    /// starts, comes back to the front or goes online, and every 30 s while it
    /// is visible (then the library is only reloaded if it is on screen).
    public func sync(_ reason: SyncReason) async {
        if disposed { return }
        await outbox.flush()
        if disposed { return }
        if reason != .timer { await syncSharing(redeem: true) }
        if disposed { return }
        let checkBoard = boards.activeId != nil && reason != .start && live.dueForCheck()
        let reload = reason != .timer || libraryWatchers > 0
        await withTaskGroup(of: Void.self) { group in
            if checkBoard { group.addTask { await self.checkOpenBoard() } }
            if reload {
                if self.sharingConfig.sharingEnabled || self.shared.synced {
                    group.addTask { try? await self.shared.refresh() }
                }
                group.addTask { try? await self.library.refresh() }
                group.addTask { try? await self.stickers.refresh() }
                group.addTask { try? await self.preferences.refresh() }
                group.addTask { try? await self.billing.refresh() }
            }
        }
    }

    public func dispose() {
        disposed = true
        live.closeAll()
        outbox.stop()
    }
}

// ── The app's one store ─────────────────────────────────────────────────

public struct AppState: Equatable, Sendable {
    /// The account's data has been read from the device.
    public var accountReady = false
    /// The last attempt to reach the server failed.
    public var blocked: RemoteFailure?
    /// The account's plan (Billing.swift); nil until known.
    public var billing: BillingState?
    /// Changes the server refused, set aside in the outbox.
    public var failed = 0
    /// Changes waiting to be sent.
    public var pending = 0
    /// The first look at stored sessions has happened.
    public var ready = false
    /// The server ended the session; signing in again resumes it.
    public var sessionEnded = false
    public var user: SessionUser?

    public init() {}
}

@MainActor
public final class AppStore {
    public struct Config {
        public var url: URL
        public var anonKey: String
        public var transport: HTTPTransport
        public var sessions: SessionStorage
        /// The account's database on this device.
        public var openDb: (_ userId: String) -> LocalDb
        /// Remove everything the app keeps on this device (see `signOut`).
        public var wipeDevice: () async -> Void
        /// The server refused a change because of a plan limit (Phase 7b: the paywall).
        public var openPaywall: (PaywallReason) -> Void
        /// Whether to open live channels (collaboration §4; off in tests).
        public var realtime: Bool

        public init(
            url: URL, anonKey: String, transport: HTTPTransport, sessions: SessionStorage, openDb: @escaping (String) -> LocalDb,
            wipeDevice: @escaping () async -> Void = {}, openPaywall: @escaping (PaywallReason) -> Void = { _ in }, realtime: Bool = true
        ) {
            self.realtime = realtime
            self.url = url
            self.anonKey = anonKey
            self.transport = transport
            self.sessions = sessions
            self.openDb = openDb
            self.wipeDevice = wipeDevice
            self.openPaywall = openPaywall
        }
    }

    public let auth: Auth
    public let remote: Remote
    /// The live channels of shared boards (collaboration §4.7), one socket.
    public let realtime: RealtimeTransport?
    public private(set) var account: Account?
    public private(set) var state = AppState()
    private var listeners: [Int: () -> Void] = [:]
    private var nextListener = 0
    private var opening: String?
    private var timer: Task<Void, Never>?
    /// Whether the app is in the foreground (the 30 s timer runs only then).
    public var visible = true {
        didSet { if !visible { account?.live.hidden() } }
    }
    private let config: Config

    public init(_ config: Config) {
        self.config = config
        let auth = Auth(url: config.url, anonKey: config.anonKey, transport: config.transport, storage: config.sessions)
        self.auth = auth
        remote = SupabaseRemote(url: config.url, anonKey: config.anonKey, transport: config.transport) { await auth.freshToken() }
        if config.realtime {
            let realtime = PhoenixRealtime(url: config.url, apiKey: config.anonKey) { await auth.freshToken() }
            self.realtime = realtime
            auth.onToken = { [weak realtime] token in realtime?.refreshToken(token) }
        } else {
            realtime = nil
        }
    }

    public func start() {
        _ = auth.subscribe { [weak self] in
            guard let self else { return }
            Task { await self.onAuth() }
        }
        auth.start()
        publish()
        timer = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(CHECK_MS * 1_000_000))
                guard let self else { return }
                if self.visible { await self.account?.sync(.timer) }
            }
        }
    }

    public func subscribe(_ listener: @escaping () -> Void) -> () -> Void {
        nextListener += 1
        let id = nextListener
        listeners[id] = listener
        return { [weak self] in self?.listeners[id] = nil }
    }

    private func publish() {
        var next = AppState()
        next.accountReady = account != nil
        next.billing = account?.billing.state
        next.blocked = account?.outbox.blocked
        next.failed = account?.outbox.state.failed ?? 0
        next.pending = account?.outbox.state.pending ?? 0
        next.ready = auth.state.ready
        next.sessionEnded = auth.state.ended
        next.user = auth.state.user
        if next != state { state = next }
        // Library changes come through here too; listeners read their own data.
        for listener in listeners.values { listener() }
    }

    private func onAuth() async {
        let user = auth.state.user
        if let user, account?.user.id == user.id || opening == user.id {
            publish()
            return
        }
        closeAccount()
        publish()
        guard let user else { return }
        opening = user.id
        let db = DbQueue(config.openDb(user.id))
        let device = await acquireDeviceId(db)
        let account = Account(
            user: user, db: db, remote: remote, device: device, onChange: { [weak self] in self?.publish() },
            openPaywall: config.openPaywall, realtime: realtime
        )
        await account.load()
        if opening != user.id {
            account.dispose()
            return
        }
        opening = nil
        self.account = account
        publish()
        await account.sync(.start)
    }

    private func closeAccount() {
        opening = nil
        account?.dispose()
        account = nil
    }

    /// The app came to the front, or the network came back.
    public func front() {
        visible = true
        (realtime as? PhoenixRealtime)?.reconnectNow()
        account?.live.front()
        Task { await account?.sync(.front) }
    }

    /// Before sign-out: saves and sends what can be sent, then answers how
    /// many changes this device still holds that the account does not have
    /// (waiting, or refused and set aside). They would be lost with the
    /// device's copy.
    public func unsavedBeforeSignOut() async -> Int {
        guard let account else { return 0 }
        await account.boards.saveNow().value
        await account.outbox.flush()
        return account.outbox.state.pending + account.outbox.state.failed
    }

    /// Sign out. First sends what is waiting; what cannot be sent is lost with
    /// the device's copy, so the caller asks first (`unsavedBeforeSignOut`).
    ///
    /// Afterwards nothing of the account is left on the device (a shared
    /// iPad): its database with the library, boards, stickers, cached picture
    /// bytes, the outbox and the device id, and whatever `wipeDevice` removes
    /// (caches, the pasteboard, settings other than Pencil only and language).
    public func signOut() async {
        if let account {
            await account.boards.saveNow().value
            await account.outbox.flush()
        }
        await forgetAccount()
        await auth.signOut()
        publish()
    }

    /// The account was deleted on the server: drop the device's copy and the session.
    public func accountDeleted() async {
        await forgetAccount()
        await auth.signOut()
        publish()
    }

    private func forgetAccount() async {
        let account = self.account
        closeAccount()
        await account?.library.lastCommit?.value
        await account?.db.destroy()
        await config.wipeDevice()
    }
}
