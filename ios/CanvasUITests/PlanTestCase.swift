// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import XCTest

/// What the plan tests do to the local stack that no account may do: switch
/// billing on and off, give an account a subscription, set when a board was
/// last edited, and look at what is left after an account is deleted. The
/// web's suite does the same (web/e2e/plan.mjs, `service`).
///
/// The local stack's service-role key comes from the environment
/// (`TEST_RUNNER_SERVICE_KEY`, set by `node ios/e2e-plan.mjs`, which reads it
/// from `supabase status`). It is never written to a file; without it the
/// plan tests are skipped. It is the key of the local development stack and
/// of nothing else.
enum Service {
    static var key: String? {
        let value = ProcessInfo.processInfo.environment["SERVICE_KEY"] ?? ""
        return value.isEmpty ? nil : value
    }

    /// The web server with the local stack's keys (`node web/e2e/server.mjs`):
    /// its routes link a purchase to the account and delete an account.
    static let web = URL(string: ProcessInfo.processInfo.environment["PLAN_WEB_URL"] ?? "http://127.0.0.1:3011")!

    struct Answer {
        var status: Int
        var json: Any?
        var data = Data()

        var rows: [[String: Any]] { json as? [[String: Any]] ?? [] }
        var row: [String: Any] { json as? [String: Any] ?? [:] }
    }

    static func send(_ request: URLRequest, timeout: TimeInterval = 20) -> Answer {
        var out = Answer(status: 0, json: nil)
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: request) { data, response, _ in
            out = Answer(
                status: (response as? HTTPURLResponse)?.statusCode ?? 0, json: data.flatMap { try? JSONSerialization.jsonObject(with: $0, options: [.fragmentsAllowed]) },
                data: data ?? Data()
            )
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + timeout)
        return out
    }

    private static func request(_ path: String, key: String, token: String, method: String, body: Any?, prefer: String?) -> URLRequest {
        var request = URLRequest(url: URL(string: LocalStack.url.absoluteString + path)!)
        request.httpMethod = method
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let prefer { request.setValue(prefer, forHTTPHeaderField: "Prefer") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        return request
    }

    /// REST with the service role.
    @discardableResult
    static func call(_ path: String, method: String = "GET", body: Any? = nil, prefer: String? = nil) -> Answer {
        send(request(path, key: key ?? "", token: key ?? "", method: method, body: body, prefer: prefer))
    }

    /// REST as the account itself.
    @discardableResult
    static func rest(_ session: StoredSession, _ path: String, method: String = "GET", body: Any? = nil, prefer: String? = nil) -> Answer {
        send(request(path, key: LocalStack.anonKey, token: session.accessToken, method: method, body: body, prefer: prefer))
    }

    static func setBilling(_ on: Bool) {
        call("/rest/v1/app_config?id=eq.true", method: "PATCH", body: ["billing_enabled": on, "free_max_canvases": 3])
    }

    static func iso(_ secondsFromNow: TimeInterval) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: Date().addingTimeInterval(secondsFromNow))
    }

    /// A subscription row for the account, as a provider's webhook would write it.
    static func subscribe(_ user: String, _ row: [String: Any] = [:]) {
        var body: [String: Any] = [
            "environment": "test", "external_id": "e2e-\(user)", "product_id": "se.altu.draw.plus.yearly", "source": "manual", "status": "active",
            "user_id": user, "will_renew": true, "current_period_end": iso(30 * 86400),
        ]
        for (name, value) in row { body[name] = value }
        let answer = call("/rest/v1/subscriptions?on_conflict=source,external_id", method: "POST", body: body, prefer: "resolution=merge-duplicates")
        XCTAssertTrue((200..<300).contains(answer.status), "subscribe: \(answer.status) \(String(decoding: answer.data, as: UTF8.self))")
    }

    static func unsubscribe(_ user: String) {
        call("/rest/v1/subscriptions?user_id=eq.\(user)", method: "DELETE")
    }

    /// Plus ended some time ago.
    static func lapse(_ user: String, ago: TimeInterval = 3600) {
        call("/rest/v1/subscriptions?user_id=eq.\(user)", method: "PATCH", body: ["current_period_end": iso(-ago), "status": "expired", "will_renew": false])
    }

    static func objects(_ user: String) -> [String] {
        (call("/storage/v1/object/list/files", method: "POST", body: ["limit": 1000, "prefix": user]).rows).compactMap { $0["name"] as? String }.sorted()
    }

    static func removeUser(_ user: String) {
        call("/auth/v1/admin/users/\(user)", method: "DELETE")
    }

    /// Ids of the emails to an address so far.
    static func mailIds(_ address: String) -> Set<String> {
        var query = URLComponents(url: LocalStack.mail.appendingPathComponent("api/v1/search"), resolvingAgainstBaseURL: false)!
        query.queryItems = [URLQueryItem(name: "query", value: "to:\(address)")]
        let found = (LocalStack.get(query.url!) as? [String: Any])?["messages"] as? [[String: Any]] ?? []
        return Set(found.compactMap { $0["ID"] as? String })
    }
}

/// The entries of a zip, read from its central directory (as web/e2e/plan.mjs reads them).
func unzip(_ data: Data) -> [String: [UInt8]] {
    let bytes = [UInt8](data)
    guard bytes.count >= 22 else { return [:] }
    func u16(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 }
    func u32(_ at: Int) -> Int { u16(at) | u16(at + 2) << 16 }
    let end = bytes.count - 22
    let count = u16(end + 10)
    var at = u32(end + 16)
    var out: [String: [UInt8]] = [:]
    for _ in 0..<count {
        let method = u16(at + 10)
        let packed = u32(at + 20)
        let size = u32(at + 24)
        let nameLength = u16(at + 28)
        let local = u32(at + 42)
        let name = String(decoding: bytes[(at + 46)..<(at + 46 + nameLength)], as: UTF8.self)
        let dataAt = local + 30 + u16(local + 26) + u16(local + 28)
        let raw = Array(bytes[dataAt..<(dataAt + packed)])
        out[name] = method == 8 ? (inflateRaw(raw, limit: size) ?? []) : raw
        at += 46 + nameLength + u16(at + 30) + u16(at + 32)
    }
    return out
}

/// The plan tests' base: accounts with a session of their own, the server
/// as each account and as the service role, the App Store as a StoreKit test
/// session, and the screens of Settings and the paywall.
@MainActor
class PlanTestCase: AccountTestCase {
    static let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==")!

    private var users: [String] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        try XCTSkipIf(Service.key == nil, "the plan tests need the local stack's service-role key: run them with `node ios/e2e-plan.mjs`")
        // The App Store of the tests (Canvas/Debug/TestStorefront.swift): the
        // two Plus products of the StoreKit configuration, and what this
        // "Apple Account" has bought, kept in a file of this test's own.
        environment["UITEST_STOREKIT"] = Bundle(for: PlanTestCase.self).path(forResource: "AltuDrawPlus", ofType: "storekit") ?? ""
        XCTAssertFalse(environment["UITEST_STOREKIT"]!.isEmpty, "the StoreKit configuration is not in the test bundle")
        let purchases = FileManager.default.temporaryDirectory.appendingPathComponent("altu-draw-test-store-\(UUID().uuidString).json")
        environment["UITEST_STOREKIT_STATE"] = purchases.path
        addTeardownBlock { try? FileManager.default.removeItem(at: purchases) }
    }

    override func tearDown() {
        // The local stack as the other suites expect it, and no test account left behind.
        if Service.key != nil {
            Service.setBilling(false)
            for user in users { Service.removeUser(user) }
        }
        super.tearDown()
    }

    /// A new account, signed in: the session the app is launched with, which
    /// the test also uses to speak to the server as the account.
    func newUser(_ name: String) -> (session: StoredSession, id: String, email: String) {
        let email = AccountTestCase.address(name)
        guard let session = now(60, { try await AccountTestCase.session(email) }) else { fatalError("could not sign in on the local stack (is `pnpm db:start` running?)") }
        users.append(session.user.id)
        return (session, session.user.id, email)
    }

    /// A canvas made on the server as the account (another device made it).
    @discardableResult
    func addCanvas(_ session: StoredSession, _ name: String) -> (id: String, answer: Service.Answer) {
        let id = UUID().uuidString.lowercased()
        return (id, Service.rest(session, "/rest/v1/library_nodes", method: "POST", body: ["id": id, "kind": "canvas", "name": name]))
    }

    /// A picture in Storage as the account, recorded for a board.
    @discardableResult
    func addFile(_ session: StoredSession, _ board: String, _ bytes: Data) -> String {
        let hash = AccountTestCase.sha256(bytes)
        var upload = URLRequest(url: URL(string: "\(LocalStack.url.absoluteString)/storage/v1/object/files/\(session.user.id)/\(hash).png")!)
        upload.httpMethod = "POST"
        upload.setValue(LocalStack.anonKey, forHTTPHeaderField: "apikey")
        upload.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        upload.setValue("image/png", forHTTPHeaderField: "Content-Type")
        upload.setValue("false", forHTTPHeaderField: "x-upsert")
        upload.httpBody = bytes
        let uploaded = Service.send(upload)
        XCTAssertTrue([200, 400, 409].contains(uploaded.status), "upload: \(uploaded.status)")
        Service.rest(session, "/rest/v1/board_files?on_conflict=board_id,hash", method: "POST", body: ["board_id": board, "byte_size": bytes.count, "ext": "png", "hash": hash])
        return hash
    }

    func editedAt(_ board: String, minutesAgo: Double) {
        let answer = Service.call("/rest/v1/boards?id=eq.\(board)", method: "PATCH", body: ["edited_at": Service.iso(-minutesAgo * 60)])
        XCTAssertTrue((200..<300).contains(answer.status), "edited_at: \(answer.status)")
    }

    func serverPatches(_ session: StoredSession, _ board: String) -> Int {
        Service.rest(session, "/rest/v1/board_patches?board_id=eq.\(board)&select=seq").rows.count
    }

    /// The server's read-only boards of the account, as their names put together ("AB").
    func serverReadOnly(_ session: StoredSession, _ names: [String: String]) -> String {
        Service.rest(session, "/rest/v1/boards?select=id,read_only&read_only=is.true").rows
            .compactMap { row in names.first { $0.value == row["id"] as? String }?.key }.sorted().joined()
    }

    // ── The app ─────────────────────────────────────────────────────────

    var billing: Row { state["billing"] as? Row ?? [:] }

    /// The plan as the app knows it, after asking the server again.
    func plan(_ what: String, timeout: TimeInterval = 20, file: StaticString = #filePath, line: UInt = #line, _ condition: @escaping (Row) -> Bool) {
        account("sync")
        var asked = Date()
        until(what, timeout: timeout, file: file, line: line) {
            if condition(self.billing) { return true }
            if Date().timeIntervalSince(asked) > 3 {
                self.account("billing")
                asked = Date()
            }
            return false
        }
    }

    func label(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) -> String {
        let found = element(identifier)
        XCTAssertTrue(found.waitForExistence(timeout: 8), "no \(identifier)", file: file, line: line)
        return found.label
    }

    func value(_ identifier: String) -> String { element(identifier).value as? String ?? "" }

    func labels(_ identifier: String) -> [String] {
        app.descendants(matching: .any).matching(identifier: identifier).allElementsBoundByIndex.map(\.label)
    }

    func typeIn(_ identifier: String, _ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let field = element(identifier)
        XCTAssertTrue(field.waitForExistence(timeout: 8), "no \(identifier)", file: file, line: line)
        if (field.value(forKey: "hasKeyboardFocus") as? Bool) != true { field.tap() }
        let end = Date().addingTimeInterval(5)
        while (field.value(forKey: "hasKeyboardFocus") as? Bool) != true, Date() < end { settle(0.3) }
        field.typeText(text)
        typedSinceKey = true
    }

    func press(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        let found = element(identifier)
        XCTAssertTrue(found.waitForExistence(timeout: 8), "no \(identifier)", file: file, line: line)
        // A dialog moves when the keyboard comes or goes: tap once it rests.
        let end = Date().addingTimeInterval(8)
        var last = CGRect.null
        while Date() < end {
            let frame = found.frame
            if found.isEnabled, found.isHittable, frame == last { break }
            last = frame
            settle(0.35)
        }
        XCTAssertTrue(found.isEnabled, "\(identifier) is disabled", file: file, line: line)
        if !found.isHittable {
            // iPadOS shows the number pad as a floating panel over the window;
            // while it is up nothing else counts as hittable. A tap where the
            // button is puts the panel away, as a person's first tap does.
            let frame = found.frame
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
            settle(0.8)
            guard found.exists, found.isEnabled else { return }
        }
        XCTAssertTrue(found.isHittable, "\(identifier) cannot be tapped (frame \(found.frame))", file: file, line: line)
        found.tap()
    }

    /// Launch signed in, in English whatever an earlier test left.
    func launchPlan(_ session: StoredSession, reset: Bool = true, scripts: [String: String] = [:], files: [String: String] = [:]) {
        launchApp(session: session, reset: reset, scripts: scripts, files: files)
        if state["lang"] as? String != "en" { account("lang en") }
    }

    /// Tap outside a menu or the account panel.
    func dismiss() {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.92)).tap()
        settle(0.3)
    }

    var badges: Int { app.descendants(matching: .any).matching(identifier: "read-only-badge").count }

    /// The names of the boards the app knows as read-only, put together ("AB").
    func appReadOnly(_ names: [String: String]) -> String {
        (billing["readOnly"] as? [String] ?? []).compactMap { id in names.first { $0.value == id }?.key }.sorted().joined()
    }

    /// The trash row's button for a name.
    func trashButton(_ identifier: String, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element("trash").waitForExistence(timeout: 8), "no Trash", file: file, line: line)
        until("\(name) in the Trash", file: file, line: line) { self.labels("trash-name").contains(name) }
        guard let index = labels("trash-name").firstIndex(of: name) else { return }
        app.descendants(matching: .any).matching(identifier: identifier).element(boundBy: index).tap()
    }

    func acbCount(_ files: [String: [UInt8]]) -> Int {
        files.keys.filter { $0.range(of: #"^boards/.+\.acb$"#, options: .regularExpression) != nil }.count
    }

    func openSettings(file: StaticString = #filePath, line: UInt = #line) {
        press("account-button", file: file, line: line)
        press("open-settings", file: file, line: line)
        XCTAssertTrue(element("settings").waitForExistence(timeout: 8), "Settings did not open", file: file, line: line)
    }

    func closeSettings() {
        press("settings-close")
        until("Settings to close") { !self.exists("settings") }
    }

    func closePaywall() {
        press("paywall-not-now")
        until("the paywall to close") { !self.exists("paywall") }
    }

    /// The paywall's prices come from the App Store: wait for them.
    func paywallOpen(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element("paywall").waitForExistence(timeout: 10), "no paywall", file: file, line: line)
    }

    func pricesShown(file: StaticString = #filePath, line: UInt = #line) {
        until("the App Store's prices", timeout: 20, file: file, line: line) { self.exists("plan-yearly-price") && self.exists("plan-monthly-price") }
    }

    func toLibrary() {
        account("home")
        until("the library") { self.exists("library-page") }
    }

    func card(_ name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "card-menu").matching(NSPredicate(format: "value == %@", name)).firstMatch
    }

    func cardMenu(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let menu = card(name)
        XCTAssertTrue(menu.waitForExistence(timeout: 8), "no card \(name)", file: file, line: line)
        menu.tap()
        XCTAssertTrue(element("item-menu").waitForExistence(timeout: 5), "no menu for \(name)", file: file, line: line)
    }

    func deleteFromLibrary(_ name: String) {
        cardMenu(name)
        press("menu-delete")
        press("delete-confirm")
        appSent()
    }

    /// Settings → Export → Export everything; the archive's entries. In the
    /// tests the file stays where the app wrote it and no share sheet opens.
    func exportEverything(file: StaticString = #filePath, line: UInt = #line) -> (name: String, files: [String: [UInt8]]) {
        press("export-run", file: file, line: line)
        XCTAssertTrue(element("export-done").waitForExistence(timeout: 30), "the export did not finish", file: file, line: line)
        return lastExport(file: file, line: line)
    }

    func lastExport(file: StaticString = #filePath, line: UInt = #line) -> (name: String, files: [String: [UInt8]]) {
        let path = state["export"] as? String ?? ""
        guard let data = FileManager.default.contents(atPath: path) else {
            XCTFail("no export file at “\(path)”", file: file, line: line)
            return ("", [:])
        }
        return ((path as NSString).lastPathComponent, unzip(data))
    }

    func json(_ bytes: [UInt8]?) -> [String: Any] {
        (bytes.flatMap { try? JSONSerialization.jsonObject(with: Data($0)) } as? [String: Any]) ?? [:]
    }
}
