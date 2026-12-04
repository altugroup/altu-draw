// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import CryptoKit
import XCTest

/// The local development stack (`pnpm db:start`): the same address and public
/// demo anon key as ios/Config.xcconfig. The account tests need it running;
/// they never touch any other server.
enum LocalStack {
    static let url = URL(string: "http://127.0.0.1:44321")!
    static let anonKey =
        "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZS1kZW1vIiwicm9sZSI6ImFub24iLCJleHAiOjE5ODM4MTI5OTZ9.CRXP1A7WOeoJeXxjNni43kdQwgnWNReilDMblYTn_I0"
    /// Mailpit, where the local stack's emails land.
    static let mail = URL(string: "http://127.0.0.1:44324")!

    static func get(_ url: URL) -> Any? {
        var out: Any?
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: url) { data, _, _ in
            out = data.flatMap { try? JSONSerialization.jsonObject(with: $0) }
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 10)
        return out
    }

    /// The newest email to an address not in `seen`: its id, subject and text.
    static func email(to address: String, not seen: Set<String> = [], timeout: TimeInterval = 15) -> (id: String, subject: String, text: String)? {
        let end = Date().addingTimeInterval(timeout)
        var query = URLComponents(url: mail.appendingPathComponent("api/v1/search"), resolvingAgainstBaseURL: false)!
        query.queryItems = [URLQueryItem(name: "query", value: "to:\(address)")]
        while Date() < end {
            let found = (get(query.url!) as? [String: Any])?["messages"] as? [[String: Any]] ?? []
            if let id = found.compactMap({ $0["ID"] as? String }).first(where: { !seen.contains($0) }),
               let message = get(mail.appendingPathComponent("api/v1/message/\(id)")) as? [String: Any] {
                return (id, message["Subject"] as? String ?? "", message["Text"] as? String ?? "")
            }
            Thread.sleep(forTimeInterval: 0.3)
        }
        return nil
    }

    static func code(in text: String) -> String? {
        text.range(of: #"\b\d{6}\b"#, options: .regularExpression).map { String(text[$0]) }
    }
}

/// Run main-actor work to its end from a test, which is on the main thread.
@discardableResult
func now<T>(_ timeout: TimeInterval = 30, file: StaticString = #filePath, line: UInt = #line, _ work: @escaping @MainActor () async throws -> T) -> T! {
    var result: Result<T, Error>?
    Task { @MainActor in
        do { result = .success(try await work()) } catch { result = .failure(error) }
    }
    let end = Date().addingTimeInterval(timeout)
    while result == nil, Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
    switch result {
    case .success(let value): return value
    case .failure(let error):
        XCTFail("\(error)", file: file, line: line)
        return nil
    case nil:
        XCTFail("timed out", file: file, line: line)
        return nil
    }
}

/// A second device of the account, in the test runner: the same store the
/// app uses (CanvasStore's `AppStore`) over the same local server, with its
/// data in memory. What the web's suite does with a second browser.
@MainActor
final class Device {
    let store: AppStore
    let sessions: MemorySessionStorage
    private(set) var board = Board()
    private(set) var boardId: String?
    private var release: (() -> Void)?
    private var detach: (() -> Void)?
    private var seenMail: Set<String> = []

    init(session: StoredSession? = nil) {
        let sessions = MemorySessionStorage(session)
        self.sessions = sessions
        store = AppStore(AppStore.Config(
            url: LocalStack.url, anonKey: LocalStack.anonKey, transport: URLSessionTransport(), sessions: sessions, openDb: { _ in MemoryDb() }
        ))
        store.start()
    }

    var account: Account { store.account! }
    var session: StoredSession { sessions.load()! }
    var items: [LibraryEntry] { account.library.getItems() }

    private func until(_ what: String, _ timeout: TimeInterval = 20, _ condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > end { throw Failure(what: "timed out waiting for \(what)") }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    struct Failure: Error, CustomStringConvertible {
        let what: String
        var description: String { what }
    }

    func ready() async throws {
        try await until("the account") { self.store.state.accountReady }
        try await until("the library") { self.account.library.synced }
    }

    /// Sign in with the emailed code, as a person would.
    func signIn(_ email: String) async throws {
        if let problem = await store.auth.sendCode(email) { throw Failure(what: "sendCode: \(problem)") }
        guard let mail = await Task.detached(operation: { [seenMail] in LocalStack.email(to: email, not: seenMail) }).value,
              let code = LocalStack.code(in: mail.text)
        else { throw Failure(what: "no sign-in email for \(email)") }
        seenMail.insert(mail.id)
        if let problem = await store.auth.verifyCode(email, code) { throw Failure(what: "verifyCode: \(problem)") }
        try await ready()
    }

    /// What coming to the front does: send, look for changes, reload.
    func sync() async {
        await account.boards.saveNow().value
        await account.sync(.front)
    }

    func sent() async {
        await account.library.lastCommit?.value
        await account.boards.saveNow().value
        await account.outbox.flush()
    }

    func open(_ id: String) async throws {
        close()
        let opened = account.boards.open(id)
        board = try await opened.board.value
        release = opened.release
        boardId = id
        detach = account.boards.attach(id, ActiveBoardHandlers(
            applyRemote: { [weak self] apply in
                guard let self else { return }
                self.board = apply(self.board, true)
            },
            getBoard: { [weak self] in self?.board ?? Board() }
        ))
        // `boards.open` answers with the device's own copy and asks the server
        // in the background. A board B already has a copy of (one it made)
        // would otherwise be read before that check lands: wait for what the
        // server has, as the page does once its first check is in.
        await account.boards.checkActive()
    }

    func close() {
        detach?()
        release?()
        detach = nil
        release = nil
        boardId = nil
    }

    /// One history step on the open board, saved and sent.
    func change(_ edit: (inout Board) -> Void) async {
        edit(&board)
        account.boards.commitLocal(boardId!, board)
        await sent()
    }

    func line(_ x: Double, _ y: Double, to x2: Double, _ y2: Double) -> Stroke {
        Stroke(color: "#ffffff", geometry: .line(from: Point(x: x, y: y), to: Point(x: x2, y: y2)), id: randomId(), width: 4, precision: 3)
    }

    // ── The server, as this account sees it ─────────────────────────────

    func request(_ path: String, method: String = "GET", body: Any? = nil) async -> (status: Int, json: Any?, data: Data) {
        var request = URLRequest(url: URL(string: LocalStack.url.absoluteString + path)!)
        request.httpMethod = method
        request.setValue(LocalStack.anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(await store.auth.freshToken() ?? "")", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        guard let (data, response) = try? await URLSession.shared.data(for: request) else { return (0, nil, Data()) }
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, try? JSONSerialization.jsonObject(with: data), data)
    }

    func rows(_ path: String) async -> [[String: Any]] {
        await request(path).json as? [[String: Any]] ?? []
    }
}

/// The app as one device of an account, and `Device`s beside it.
@MainActor
class AccountTestCase: BoardTestCase {
    /// A fresh address per run, so the local stack's old accounts do not matter.
    static func address(_ name: String) -> String { "ipad-\(name)-\(UUID().uuidString.prefix(8).lowercased())@e2e.test" }

    /// The settings that outlive a sign-out: Pencil only, the language, the
    /// page layout for imports and the last background (spec §17), which are
    /// the device's and not the account's, and StoreKit's own note
    /// of when it last looked for transactions (the system writes it).
    static let keptSettings: Set<String> = [PENCIL_ONLY_STORAGE_KEY, "altu-draw.lang", "SKTransactionUpdatesLastChecked", "canvas.lastBackground", "canvas.importLayout"]

    /// Further launch environment for every launch of this test (the plan tests' App Store).
    var environment: [String: String] = [:]

    /// Launch the app on the library, signed in with `session` (nil: signed out).
    func launchApp(
        session: StoredSession?, reset: Bool = true, offline: Bool = false, scripts: [String: String] = [:], files: [String: String] = [:],
        arguments: [String] = []
    ) {
        app = XCUIApplication()
        app.launchArguments = ["-uiTestBridge", "YES", "-uiTestReset", reset ? "YES" : "NO"] + arguments
        if let session, let data = try? JSONEncoder().encode(session) { app.launchEnvironment["UITEST_SESSION"] = String(decoding: data, as: UTF8.self) }
        if offline { app.launchEnvironment["UITEST_OFFLINE"] = "1" }
        for (name, value) in environment { app.launchEnvironment[name] = value }
        for (name, script) in scripts { app.launchEnvironment["UITEST_SCRIPT_\(name)"] = script }
        for (name, file) in files { app.launchEnvironment["UITEST_FILE_\(name)"] = file }
        app.launch()
        XCTAssertTrue(element("account-run").waitForExistence(timeout: 20), "the app did not start")
        if session != nil { until("the library") { self.exists("library-page") && self.state["accountReady"] as? Bool == true } }
    }

    /// The app's account state (the bridge's account dump).
    var state: Row {
        let text = element("account-dump").value as? String ?? "{}"
        return (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? Row ?? [:]
    }

    var appItems: [Row] { state["items"] as? [Row] ?? [] }

    func until(_ what: String, timeout: TimeInterval = 15, file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        }
        XCTFail("timed out waiting for \(what); account: \(element("account-dump").value as? String ?? "?")", file: file, line: line)
    }

    /// Run account-bridge ops (`offline on`, `sync`, `open <id>`, …).
    func account(_ script: String) {
        let before = Int(element("account-run").value as? String ?? "") ?? 0
        let field = element("account-script")
        field.tap()
        let end = Date().addingTimeInterval(5)
        while (field.value(forKey: "hasKeyboardFocus") as? Bool) != true, Date() < end {
            settle(0.3)
            if (field.value(forKey: "hasKeyboardFocus") as? Bool) != true { field.tap() }
        }
        field.typeText(script + "\n")
        typedSinceKey = true
        until("the account script \(script)") { (Int(self.element("account-run").value as? String ?? "") ?? 0) > before }
    }

    /// Everything the app has to send has been sent.
    func appSent(timeout: TimeInterval = 20, file: StaticString = #filePath, line: UInt = #line) {
        settle(0.6)
        until("the app's changes to be sent", timeout: timeout, file: file, line: line) {
            let state = self.state
            return state["pending"] as? Int == 0 && state["unsaved"] as? Bool == false
        }
    }

    /// Open a board of the library by id, and wait for its canvas.
    func openBoard(_ id: String) {
        account("open \(id)")
        XCTAssertTrue(canvas.waitForExistence(timeout: 15), "the board did not open")
        waitFor("the first paint") { self.int("paints") >= 1 }
    }

    var strokeIds: [String] { strokes.map { self.str($0, "id") } }

    // ── Accounts for the tests ──────────────────────────────────────────

    private static var seenMail: Set<String> = []

    /// A session of its own for `email` (a new account the first time),
    /// through the emailed code.
    static func session(_ email: String) async throws -> StoredSession {
        let storage = MemorySessionStorage()
        let auth = Auth(url: LocalStack.url, anonKey: LocalStack.anonKey, transport: URLSessionTransport(), storage: storage)
        auth.start()
        // One code per address per second (supabase/config.toml).
        try await Task.sleep(nanoseconds: 1_200_000_000)
        if let problem = await auth.sendCode(email) { throw Device.Failure(what: "sendCode: \(problem)") }
        let seen = seenMail
        guard let mail = await Task.detached(operation: { LocalStack.email(to: email, not: seen) }).value, let code = LocalStack.code(in: mail.text)
        else { throw Device.Failure(what: "no sign-in email for \(email)") }
        seenMail.insert(mail.id)
        if let problem = await auth.verifyCode(email, code) { throw Device.Failure(what: "verifyCode: \(problem)") }
        guard let session = storage.load() else { throw Device.Failure(what: "no session") }
        return session
    }

    /// A second device of the account, signed in and caught up.
    static func device(_ email: String) async throws -> Device {
        let device = Device(session: try await session(email))
        try await device.ready()
        return device
    }

    static func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
}
