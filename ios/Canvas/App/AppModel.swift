// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import Network
import Security
import SwiftUI
import UIKit
import WebKit

/// Where the app is: the library (a folder, or the Trash) or one board.
/// The twin of the web's routes `/app?folder=…`, `/app?trash=1` and `/c/<id>`.
enum Route: Equatable {
    case library(folder: String?, trash: Bool)
    case board(String)
    /// The Shared with me page, or a shared folder on it (collaboration §1.9;
    /// the web's `/app/shared?folder=…`).
    case shared(folder: String?)

    static let home = Route.library(folder: nil, trash: false)
}

/// Which part of Settings is asked for (the web's `SettingsSection`).
enum SettingsTab: Equatable {
    case account, export, delete
}

/// The app's one store (CanvasStore's `AppStore`) for SwiftUI: the account's
/// state as published values, where the app is, and the device-side pieces
/// the store is given — the Keychain for the session, the account's database
/// folder, the network, and the sign-out wipe.
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    let store: AppStore?
    let transport = AppTransport()
    @Published private(set) var state = AppState()
    /// Bumped when the library's data may have changed.
    @Published private(set) var libraryTick = 0
    /// Bumped when a board's stored copy changed (thumbnails).
    @Published private(set) var boardsVersion = 0
    @Published var route = Route.home
    /// The paywall is open, and why it was asked for.
    @Published var paywall: PaywallReason?
    /// Settings is open, at this part.
    @Published var settings: SettingsTab?
    /// The language of the texts that have one (Strings.swift). Changing it
    /// redraws the app.
    @Published private(set) var lang = Lang.current
    /// The web server's own routes (linking a purchase, account deletion).
    private(set) lazy var api = ApiClient(base: AppConfig.webBaseURL, transport: transport) { [weak self] in await self?.store?.auth.freshToken() }

    /// The ways the account is known to the server (emailed code, Apple,
    /// Google), read when Settings opens; nil until known.
    @Published private(set) var identities: [AuthIdentity]?
    private var identitiesOf: String?

    private var boardsOf: ObjectIdentifier?
    private var unsubscribeBoards: (() -> Void)?
    private let monitor = NWPathMonitor()
    private var online = true

    var account: Account? { store?.account }

    private init() {
        guard let url = AppConfig.supabaseURL, !AppConfig.supabaseAnonKey.isEmpty else {
            store = nil
            return
        }
        #if DEBUG
        DebugSession.adoptIfAsked()
        transport.offline = DebugSession.startsOffline
        #endif
        store = AppStore(AppStore.Config(
            url: url, anonKey: AppConfig.supabaseAnonKey, transport: transport, sessions: KeychainSessionStorage.shared,
            openDb: { AppModel.openDb($0) }, wipeDevice: { await AppModel.wipeDevice() },
            openPaywall: { reason in Task { @MainActor in AppModel.shared.openPaywall(reason) } }
        ))
        store?.auth.reviewSignInURL = AppConfig.reviewSignInURL
    }

    private var started = false

    func start() {
        guard let store, !started else { return }
        started = true
        _ = store.subscribe { [weak self] in self?.changed() }
        store.start()
        changed()
        // The network came back: send what is waiting and look for changes.
        monitor.pathUpdateHandler = { [weak self] path in
            let now = path.status == .satisfied
            Task { @MainActor in
                guard let self else { return }
                let cameBack = now && !self.online
                self.online = now
                if cameBack { self.store?.front() }
            }
        }
        monitor.start(queue: DispatchQueue(label: "se.altu.draw.network"))
    }

    private func changed() {
        guard let store else { return }
        let wasReady = state.accountReady
        if store.state != state { state = store.state }
        // An account opened on this device: what the App Store says it has
        // bought is handed to the server (docs/BILLING.md, "What the app must do").
        if state.accountReady, !wasReady { PurchaseStore.shared.accountOpened() }
        if state.user?.id != identitiesOf {
            identitiesOf = state.user?.id
            identities = nil
        }
        libraryTick &+= 1
        let boards = store.account?.boards
        let id = boards.map { ObjectIdentifier($0) }
        if id != boardsOf {
            unsubscribeBoards?()
            boardsOf = id
            unsubscribeBoards = boards?.subscribe { [weak self] in self?.boardsVersion &+= 1 }
            boardsVersion &+= 1
        }
        // The account's quick colours and My colours (spec §9.3).
        ColourPrefsModel.shared.attach(store.account?.preferences)
        // Shared boards: notices, and a link that waited for sign-in (collaboration §1.4).
        ShareModel.shared.accountChanged(store.account)
        // Signed out (here, or by the server): nothing of the account stays on screen.
        if state.user == nil, route != .home {
            route = .home
            paywall = nil
            settings = nil
        }
    }

    /// The app came to the front.
    func front() {
        store?.front()
        PurchaseStore.shared.front()
    }

    func setLang(_ next: Lang) {
        UserDefaults.standard.set(next.rawValue, forKey: Lang.storageKey)
        lang = next
    }

    /// The app left the front: the 30 s timer rests, and what is waiting is
    /// sent while the system still lets the app run (spec §17.4; the web
    /// hands its last patch to a keep-alive request instead). What is not
    /// sent in that time stays in the outbox for the next time in front.
    func back() {
        store?.visible = false
        guard let account else { return }
        let time = BackgroundTime()
        time.begin()
        let finish = { time.end() }
        Task { @MainActor in
            await account.boards.saveNow().value
            await account.library.lastCommit?.value
            await account.outbox.flush()
            finish()
        }
    }

    // ── Settings and the paywall ────────────────────────────────────────

    /// A plan limit stopped something (the server's PT402, or the app asking
    /// first), or the purchase was asked for. Never shown with billing off
    /// (a self-hosted server): there is nothing to buy.
    func openPaywall(_ reason: PaywallReason) {
        guard state.billing?.billing_enabled == true else { return }
        paywall = reason
    }

    func openSettings(_ tab: SettingsTab) {
        settings = tab
        // The plan may have changed elsewhere (bought on the web, on another device).
        Task { try? await account?.billing.refresh() }
        Task { await loadIdentities() }
    }

    /// Asks the server how the account signs in. What was known stays when
    /// the server is not reached.
    func loadIdentities() async {
        #if DEBUG
        if let given = DebugSocial.identities {
            identities = given
            return
        }
        #endif
        let user = state.user?.id
        guard let found = await store?.auth.identities(), state.user?.id == user else { return }
        identities = found
    }

    // ── The device ──────────────────────────────────────────────────────

    private static var support: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0] }
    private static var accounts: URL { support.appendingPathComponent("Accounts", isDirectory: true) }

    /// The account's database: Application Support/Accounts/<user id>. Any
    /// other account's folder still there (its session was ended by the
    /// server, not signed out of) is removed first: on a shared iPad the next
    /// person's sign-in leaves nothing of the previous one on the device.
    nonisolated static func openDb(_ userId: String) -> LocalDb {
        let files = FileManager.default
        let root = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Accounts", isDirectory: true)
        let name = userId.replacingOccurrences(of: "/", with: "_")
        for other in (try? files.contentsOfDirectory(atPath: root.path)) ?? [] where other != name {
            try? files.removeItem(at: root.appendingPathComponent(other))
        }
        let folder = root.appendingPathComponent(name, isDirectory: true)
        do {
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            let db = try SqliteDb(folder: folder)
            var marked = folder
            try? marked.setResourceValues(values)
            return db
        } catch {
            // The disk is full or the file is damaged: work in memory, so the
            // app still opens (nothing is kept between launches then).
            NSLog("Altu Draw: the account's database could not be opened: \(error)")
            return MemoryDb()
        }
    }

    /// Sign-out (docs/PLAN.md §5; the privacy rules of the iPad app): remove
    /// everything the app keeps on this device — every file it wrote
    /// (Application Support with the accounts' databases, Caches, tmp,
    /// Documents), every setting but Pencil only and the language, web data
    /// and URL caches, and the pasteboard if what is on it came from a board.
    /// The session itself is removed from the Keychain by `Auth.signOut`.
    nonisolated static func wipeDevice() async {
        // The system's own stores first (emptying them can make their
        // folders anew), then every file.
        URLCache.shared.removeAllCachedResponses()
        HTTPCookieStorage.shared.removeCookies(since: .distantPast)
        // WebKit's data store is main-thread only: asked from elsewhere, its answer can never come.
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async {
                WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) { done.resume() }
            }
        }
        let files = FileManager.default
        var folders = [FileManager.SearchPathDirectory.applicationSupportDirectory, .cachesDirectory, .documentDirectory]
            .flatMap { files.urls(for: $0, in: .userDomainMask) }
        folders.append(files.temporaryDirectory)
        for folder in folders {
            for name in (try? files.contentsOfDirectory(atPath: folder.path)) ?? [] {
                try? files.removeItem(at: folder.appendingPathComponent(name))
            }
        }
        let defaults = UserDefaults.standard
        if let domain = Bundle.main.bundleIdentifier {
            let kept = [PENCIL_ONLY_STORAGE_KEY, IMPORT_LAYOUT_STORAGE_KEY, Lang.storageKey, LastBackground.key]
            for key in (defaults.persistentDomain(forName: domain) ?? [:]).keys where !kept.contains(key) {
                defaults.removeObject(forKey: key)
            }
        }
        await MainActor.run {
            // Asking which types are there does not read the content (no paste alert).
            if UIPasteboard.general.contains(pasteboardTypes: [BoardSurfaceView.selectionType]) { UIPasteboard.general.items = [] }
        }
    }
}

/// Requests go out through `URLSessionTransport`. Debug builds can cut the
/// line (the UI tests' "offline"); Release builds have no such switch.
final class AppTransport: HTTPTransport, @unchecked Sendable {
    private let inner = URLSessionTransport()
    #if DEBUG
    private let lock = NSLock()
    private var cut = false
    var offline: Bool {
        get { lock.withLock { cut } }
        set { lock.withLock { cut = newValue } }
    }
    #endif

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        #if DEBUG
        if offline { throw URLError(.notConnectedToInternet) }
        // The UI tests' stand-in for Apple's part of an id-token sign-in (Debug/TestSocialProvider.swift).
        if let answer = DebugSocial.shared.intercept(request) { return answer }
        #endif
        return try await inner.send(request)
    }
}

/// The session in the Keychain: this device only, never in a backup or
/// iCloud Keychain, readable after the first unlock (so a save can finish
/// while the iPad is locked).
///
/// The Keychain outlives the app's deletion, so a mark in the app's settings
/// says the item is this installation's: without it (the app was deleted and
/// installed again) the item is removed unread.
final class KeychainSessionStorage: SessionStorage, @unchecked Sendable {
    static let shared = KeychainSessionStorage()
    private static let service = "se.altu.draw.session"
    private static let mark = "altu-draw.session"

    private var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: KeychainSessionStorage.service, kSecAttrAccount: "session"]
    }

    func load() -> StoredSession? {
        guard UserDefaults.standard.bool(forKey: KeychainSessionStorage.mark) else {
            SecItemDelete(query as CFDictionary)
            return nil
        }
        var search = query
        search[kSecReturnData] = true
        search[kSecMatchLimit] = kSecMatchLimitOne
        var found: CFTypeRef?
        guard SecItemCopyMatching(search as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return try? JSONDecoder().decode(StoredSession.self, from: data)
    }

    func save(_ session: StoredSession?) {
        SecItemDelete(query as CFDictionary)
        guard let session, let data = try? JSONEncoder().encode(session) else {
            UserDefaults.standard.removeObject(forKey: KeychainSessionStorage.mark)
            return
        }
        var item = query
        item[kSecValueData] = data
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        item[kSecAttrSynchronizable] = false
        let status = SecItemAdd(item as CFDictionary, nil)
        if status != errSecSuccess { NSLog("Altu Draw: the session could not be kept (\(status)).") }
        UserDefaults.standard.set(true, forKey: KeychainSessionStorage.mark)
    }
}

/// Time the system grants after the app leaves the front, given back once.
@MainActor
private final class BackgroundTime {
    private var task = UIBackgroundTaskIdentifier.invalid

    func begin() {
        task = UIApplication.shared.beginBackgroundTask(withName: "Altu Draw: sending changes") { [weak self] in
            Task { @MainActor in self?.end() }
        }
    }

    func end() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
}
