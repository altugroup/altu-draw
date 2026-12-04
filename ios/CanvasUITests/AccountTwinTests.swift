// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import XCTest

/// The twins of the web's `account` suite (web/e2e/account.mjs): sign-in, the
/// library and a board on two devices, offline, concurrent edits, pictures,
/// stickers, compaction, deleting, another account, and sign-out — against
/// the local stack (`pnpm db:start`).
///
/// The app is one device. The other, "B", is the same store running in the
/// test runner (`Device`). Where the web's check is about the receiving
/// side, the app is the receiver here.
@MainActor
final class AccountTwinTests: AccountTestCase {
    private static var email = ""
    private static var appSession: StoredSession?
    private static var other: Device?

    /// The account of this run: the app's session and device B.
    private func signedIn() -> (session: StoredSession, b: Device) {
        if AccountTwinTests.appSession == nil || AccountTwinTests.other == nil {
            let email = AccountTestCase.address("a")
            AccountTwinTests.email = email
            AccountTwinTests.other = now(60) { try await AccountTestCase.device(email) }
            AccountTwinTests.appSession = now(60) { try await AccountTestCase.session(email) }
        }
        guard let session = AccountTwinTests.appSession, let b = AccountTwinTests.other else {
            XCTFail("could not sign in on the local stack (is `pnpm db:start` running?)")
            fatalError("no account")
        }
        return (session, b)
    }

    /// A new board made on B, known to B's server copy.
    private func boardOnB(_ b: Device, _ name: String = "Untitled board") -> String {
        now {
            let id = b.account.library.create(.canvas, name, nil)
            await b.sent()
            return id
        }
    }

    private func typeInto(_ identifier: String, _ text: String) {
        let field = element(identifier)
        XCTAssertTrue(field.waitForExistence(timeout: 8), "no \(identifier)")
        if (field.value(forKey: "hasKeyboardFocus") as? Bool) != true { field.tap() }
        field.typeText(text)
    }

    /// Taps the form's button once what was typed has reached it.
    private func submit() {
        let button = element("sign-submit")
        until("the button to take what was typed") { button.isEnabled }
        let end = Date().addingTimeInterval(3)
        while !button.isHittable, Date() < end { settle(0.3) }
        if !button.isHittable {
            // iPadOS shows the number pad as a floating panel over the window;
            // while it is up nothing else counts as hittable. A tap where the
            // button is puts the panel away, as a person's first tap does.
            let frame = button.frame
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
            settle(0.8)
            guard button.exists, button.isEnabled, button.isHittable else { return }
        }
        button.tap()
    }

    // ── Sign-in ─────────────────────────────────────────────────────────

    func test_account_001_account_003_account_004_account_005_account_006_account_007_account_008_signIn() {
        let email = AccountTestCase.address("s")
        launchApp(session: nil)
        XCTAssertTrue(element("sign-in-page").waitForExistence(timeout: 10), "account-001")
        XCTAssertFalse(exists("new-board"), "account-001: signed out, nothing of the library shows")
        XCTAssertEqual(element("sign-title").label, "Sign in")
        let source = element("sign-source").value as? String ?? ""
        XCTAssertNotNil(source.range(of: #"^https?://.+"#, options: .regularExpression), "account-003: \(source)")

        typeInto("sign-email", email)
        submit()
        until("the code step") { self.element("sign-title").label == "Enter the code" }
        guard let mail = LocalStack.email(to: email), let code = LocalStack.code(in: mail.text) else { return XCTFail("account-004: no email") }
        XCTAssertTrue(mail.text.contains(code) && code.count == 6, "account-004: \(mail.subject)")
        XCTAssertNil(mail.text.range(of: #"https?://"#, options: .regularExpression), "account-005: \(mail.text)")

        typeInto("sign-code", code == "000000" ? "111111" : "000000")
        submit()
        XCTAssertTrue(element("sign-error").waitForExistence(timeout: 10), "account-006")
        XCTAssertEqual(element("sign-title").label, "Enter the code", "account-006")
        XCTAssertFalse(element("sign-error").label.isEmpty)

        typeInto("sign-code", String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6) + code)
        submit()
        XCTAssertTrue(element("library-empty").waitForExistence(timeout: 15), "account-007")
        XCTAssertEqual(element("library-empty").label, "No boards yet.")
        XCTAssertEqual(state["email"] as? String, email)

        app.terminate()
        launchApp(session: nil, reset: false)
        until("account-008: still signed in after a relaunch") { self.exists("library-page") }
        XCTAssertFalse(exists("sign-in-page"), "account-008")
    }

    // ── The library on two devices ──────────────────────────────────────

    func test_account_009_account_010_account_011_account_012_theLibraryOnTwoDevices() {
        let (session, b) = signedIn()
        launchApp(session: session)
        let known = Set(appItems.map { self.str($0, "id") })
        element("new-board").tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 15), "a new board opens")
        let id = state["routeId"] as? String ?? ""
        XCTAssertFalse(known.contains(id))
        appSent()
        now { await b.sync() }
        XCTAssertEqual(b.items.first { $0.id == id }?.name, "Untitled board", "account-009")

        element("toolbar-all-canvases").tap()
        until("the library") { self.exists("library-page") }
        let card = app.descendants(matching: .any).matching(identifier: "card-menu").matching(NSPredicate(format: "value == %@", "Untitled board")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()
        element("menu-rename").tap()
        typeInto("rename-field", "Lecture 1\n")
        appSent()
        now { await b.sync() }
        XCTAssertEqual(b.items.first { $0.id == id }?.name, "Lecture 1", "account-010")

        element("new-folder").tap()
        typeInto("rename-field", "Maths\n")
        until("the folder") { self.appItems.contains { self.str($0, "name") == "Maths" } }
        app.descendants(matching: .any).matching(identifier: "card-menu").matching(NSPredicate(format: "value == %@", "Lecture 1")).firstMatch.tap()
        element("menu-move").tap()
        let target = app.descendants(matching: .any).matching(identifier: "move-target").matching(NSPredicate(format: "label == %@", "Maths")).firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        target.tap()
        appSent()
        now { await b.sync() }
        let folder = b.items.first { $0.kind == .folder && $0.name == "Maths" }
        XCTAssertNotNil(folder, "account-011")
        XCTAssertEqual(b.items.first { $0.id == id }?.parentId, folder?.id, "account-011")
        let byId = Dictionary(uniqueKeysWithValues: b.items.map { ($0.id, $0) })
        let top = b.items.filter { resolveParent($0, byId) == nil && ($0.id == id || $0.id == folder?.id) }
        XCTAssertEqual(top.map(\.name), ["Maths"], "account-012")
        // The app shows the same: the board is no longer at the top level.
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "board-card").matching(NSPredicate(format: "label == %@", "Lecture 1")).firstMatch.exists, "account-012")
    }

    // ── A board on two devices ──────────────────────────────────────────

    func test_account_013_account_014_account_015_account_016_account_017_account_018_account_019_aBoardOnTwoDevices() {
        let (session, b) = signedIn()
        let id = boardOnB(b, "Two devices")
        launchApp(session: session, scripts: [
            "begin": "down 1 touch 700 300;move 1 touch 710 305;move 1 touch 720 310;move 1 touch 730 315;move 1 touch 740 320",
            "end": "move 1 touch 755 330;move 1 touch 770 340;move 1 touch 785 350;move 1 touch 800 360;up 1 touch 800 360",
        ])
        openBoard(id)
        drag((300, 300), (400, 320))
        waitFor("a stroke") { self.int("strokes") == 1 }
        appSent()
        now { try await b.open(id) }
        XCTAssertEqual(b.board.strokes.map(\.id), strokeIds, "account-013")
        XCTAssertEqual(b.board.strokes.count, 1, "account-013")

        // B draws; the app gets it when it comes back to the front.
        now { await b.change { $0.strokes.append(b.line(300, 360, to: 400, 380)) } }
        XCUIDevice.shared.press(.home)
        settle(1)
        app.activate()
        waitFor("account-014: the stroke from B, on coming to the front", timeout: 10) { self.int("strokes") == 2 }

        // …and within 30 s on its own while it stays open.
        now { await b.change { $0.strokes.append(b.line(300, 420, to: 400, 440)) } }
        let started = Date()
        waitFor("account-015: the stroke from B, on the timer", timeout: 36) { self.int("strokes") == 3 }
        XCTAssertLessThan(Date().timeIntervalSince(started), 36, "account-015")

        // A change arriving while the app is in the middle of a stroke.
        now { await b.change { $0.strokes.append(b.line(300, 480, to: 400, 500)) } }
        run("begin")
        account("sync")
        waitFor("account-016: B's stroke lands mid-stroke") { self.strokeIds.contains(b.board.strokes.last!.id) }
        let midStroke = int("strokes")
        run("end")
        waitFor("the stroke being drawn is finished") { self.int("strokes") == 5 }
        let drawn = strokes.last
        XCTAssertEqual(midStroke, 4, "account-016")
        XCTAssertEqual(num(geometry(drawn), "minX"), 700, accuracy: 0.5, "account-016: the stroke kept its start")
        XCTAssertEqual(num(geometry(drawn), "maxX"), 800, accuracy: 0.5, "account-016: …and its end")
        appSent()
        now { await b.sync() }
        XCTAssertEqual(b.board.strokes.map(\.id), strokeIds, "account-017")
        XCTAssertEqual(strokeIds.count, 5, "account-017")
        let own = strokes.filter { self.str($0, "id") != "" && !["line"].contains(self.str(self.geometry($0), "kind")) }
        XCTAssertFalse(own.isEmpty)
        XCTAssertTrue(own.allSatisfy { self.num($0, "precision") == 3 }, "account-018: \(own.map { self.num($0, "precision") })")
        XCTAssertTrue(b.board.strokes.allSatisfy { $0.precision == 3 }, "account-018: as stored and sent")
        XCTAssertTrue(strokeIds.allSatisfy { $0.range(of: "^[0-9a-f]{16}$", options: .regularExpression) != nil }, "account-019: \(strokeIds)")
        now { b.close() }
    }

    // ── Offline ─────────────────────────────────────────────────────────

    func test_account_020_account_021_account_022_account_023_account_024_offline() {
        let (session, b) = signedIn()
        let id = boardOnB(b, "Offline")
        launchApp(session: session)
        openBoard(id)
        drag((300, 300), (400, 320))
        waitFor("a stroke") { self.int("strokes") == 1 }
        appSent()
        now { try await b.open(id) }
        XCTAssertEqual(b.board.strokes.count, 1)

        account("offline on")
        drag((500, 300), (600, 320))
        drag((500, 360), (600, 380))
        waitFor("two more strokes") { self.int("strokes") == 3 }
        settle(2.6) // past the 1.5 s save
        until("account-020: the changes wait on the device") { (self.state["pending"] as? Int ?? 0) > 0 && self.state["blocked"] as? String == "offline" }
        element("toolbar-account").tap()
        XCTAssertTrue(element("save-state").waitForExistence(timeout: 5))
        XCTAssertTrue(element("save-state").label.hasPrefix("Offline."), "account-021: \(element("save-state").label)")
        XCTAssertEqual(element("toolbar-account").value as? String, "offline, expanded", "account-021: the dot says so too")
        element("toolbar-account").tap()
        now { await b.sync() }
        XCTAssertEqual(b.board.strokes.count, 1, "account-022")

        // Closed and opened again, still offline: the edits are on the device.
        app.terminate()
        launchApp(session: session, reset: false, offline: true)
        openBoard(id)
        XCTAssertEqual(int("strokes"), 3, "account-023")
        account("offline off;sync")
        appSent()
        now { await b.sync() }
        XCTAssertEqual(b.board.strokes.map(\.id), strokeIds, "account-024")
        XCTAssertEqual(b.board.strokes.count, 3, "account-024")
        now { b.close() }
    }

    // ── Concurrent edits ────────────────────────────────────────────────

    func test_account_025_account_026_account_027_account_028_concurrentEdits() {
        let (session, b) = signedIn()
        let id = boardOnB(b, "Concurrent")
        launchApp(session: session, scripts: ["delete": "key Backspace"])
        openBoard(id)
        now { try await b.open(id) }

        // Both draw at once: X on the app, Y on B, and one more each.
        drag((100, 600), (200, 600))
        waitFor("X") { self.int("strokes") == 1 }
        let xId = strokeIds[0]
        var y = b.line(900, 600, to: 1000, 600)
        let yId = y.id
        now { await b.change { $0.strokes.append(y) } }
        appSent()
        account("sync")
        now { await b.sync() }
        account("sync")
        waitFor("account-025: both strokes on the app") { self.int("strokes") == 2 }
        XCTAssertEqual(b.board.strokes.map(\.id), strokeIds, "account-025")

        // X: the app deletes it (one write); B moves it twice (the later write).
        key("v")
        tap(150, 600)
        waitFor("X selected") { (self.dump["selection"] as? [String] ?? []) == [xId] }
        run("delete")
        waitFor("X deleted on the app") { !self.strokeIds.contains(xId) }
        func move(_ id: String, by dx: Double) async {
            await b.change { board in
                guard let index = board.strokes.firstIndex(where: { $0.id == id }), case .freehand(let points) = board.strokes[index].geometry else {
                    if let index = board.strokes.firstIndex(where: { $0.id == id }), case .line(let from, let to) = board.strokes[index].geometry {
                        board.strokes[index].geometry = .line(from: Point(x: from.x + dx, y: from.y), to: Point(x: to.x + dx, y: to.y))
                    }
                    return
                }
                board.strokes[index].geometry = .freehand(points: points.map { Point(x: $0.x + dx, y: $0.y) })
            }
        }
        let xBefore = b.board.strokes.first { $0.id == xId }.map { geometryBounds($0.geometry).minX } ?? .nan
        now {
            await move(xId, by: 20)
            await move(xId, by: 20)
        }
        // Y: the app moves it once; B moves it and then deletes it (the later write).
        tap(950, 600)
        waitFor("Y selected") { (self.dump["selection"] as? [String] ?? []) == [yId] }
        drag((950, 600), (970, 600))
        y = b.board.strokes.first { $0.id == yId } ?? y
        now {
            await move(yId, by: -20)
            await b.change { $0.strokes.removeAll { $0.id == yId } }
        }
        key("p")
        appSent()
        account("sync")
        now { await b.sync() }
        account("sync")
        waitFor("account-026: the edit wins on the app") { self.strokeIds.contains(xId) }
        let xOnApp = strokes.first { self.str($0, "id") == xId }
        XCTAssertEqual(num(geometry(xOnApp), "minX"), xBefore + 40, accuracy: 0.5, "account-026")
        XCTAssertEqual(b.board.strokes.first { $0.id == xId }.map { geometryBounds($0.geometry).minX } ?? .nan, xBefore + 40, accuracy: 0.5, "account-026")
        waitFor("account-027: the delete wins on the app") { !self.strokeIds.contains(yId) }
        XCTAssertFalse(b.board.strokes.contains { $0.id == yId }, "account-027")
        XCTAssertEqual(b.board.strokes.map(\.id), strokeIds, "account-028")
        now { b.close() }
    }

    // ── Leaving ─────────────────────────────────────────────────────────

    func test_account_029_stage3_128_leavingSavesAtOnce() {
        let (session, b) = signedIn()
        let id = boardOnB(b, "Leaving")
        launchApp(session: session, scripts: [
            "open-stroke": "down 1 touch 300 500;move 1 touch 320 505;move 1 touch 340 510;move 1 touch 360 515",
        ])
        openBoard(id)
        now { try await b.open(id) }

        // stage3-128: leaving for the library mid-stroke saves at once, stroke included.
        run("open-stroke")
        element("toolbar-all-canvases").tap()
        until("the library") { self.exists("library-page") }
        now { await b.sync() }
        let end = Date().addingTimeInterval(8)
        while b.board.strokes.count < 1, Date() < end { now { await b.sync() } }
        XCTAssertEqual(b.board.strokes.count, 1, "stage3-128: the open stroke reached the server")

        // account-029: a stroke drawn just before the app is left (well
        // inside the 1.5 s save delay) still reaches the server.
        openBoard(id)
        drag((500, 480), (600, 500))
        XCUIDevice.shared.press(.home)
        let until = Date().addingTimeInterval(10)
        while b.board.strokes.count < 2, Date() < until { now { await b.sync() } }
        XCTAssertEqual(b.board.strokes.count, 2, "account-029")
        now { b.close() }
    }

    // ── Pictures ────────────────────────────────────────────────────────

    /// An opaque 400 × 200 PNG: blue with a white square.
    private static func picture() -> Data {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 200), format: {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            return format
        }())
        return renderer.pngData { context in
            UIColor(red: 0x20 / 255.0, green: 0x60 / 255.0, blue: 0xe0 / 255.0, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 400, height: 200))
            UIColor.white.setFill()
            context.fill(CGRect(x: 20, y: 20, width: 60, height: 60))
        }
    }

    func test_account_030_account_031_account_032_account_033_account_034_account_035_account_036_pictures() {
        let (session, b) = signedIn()
        let id = boardOnB(b, "Pictures")
        launchApp(session: session, files: ["PIC": BoardTestCase.file("picture.png", "image/png", AccountTwinTests.picture())])
        openBoard(id)
        run("import paste PIC")
        waitFor("the first picture") { self.images.count == 1 }
        run("import paste PIC")
        waitFor("the second picture") { self.images.count == 2 }
        appSent(timeout: 30)
        let file = images[0]
        let hash = str(file, "hash")
        XCTAssertEqual(str(file, "format"), "jpeg", "account-030")
        XCTAssertNotNil(hash.range(of: "^[0-9a-f]{64}$", options: .regularExpression), "account-030")
        XCTAssertEqual(num(file, "fileWidth"), 400, "account-030")
        XCTAssertEqual(num(file, "fileHeight"), 200, "account-030")

        let user = session.user.id
        let stored = now { await b.request("/storage/v1/object/list/files", method: "POST", body: ["limit": 100, "prefix": user]) }!
        let names = (stored.json as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        XCTAssertEqual(names.filter { $0 == "\(hash).jpg" }.count, 1, "account-031: \(names)")
        let download = now { await b.request("/storage/v1/object/authenticated/files/\(user)/\(hash).jpg") }!
        XCTAssertEqual(download.status, 200)
        XCTAssertEqual(AccountTestCase.sha256(download.data), hash, "account-032")
        let rows = now { await b.rows("/rest/v1/board_files?board_id=eq.\(id)&select=hash,ext,byte_size") }!
        XCTAssertEqual(rows.count, 1, "account-033")
        XCTAssertEqual(rows.first?["hash"] as? String, hash, "account-033")
        XCTAssertEqual(rows.first?["byte_size"] as? Int, download.data.count, "account-033")

        now { try await b.open(id) }
        XCTAssertEqual(b.board.images.map(\.file.hash), [hash, hash], "account-034")
        let bytes = now { await b.account.files.load(b.board.images[0].file) }!
        XCTAssertEqual(bytes.map { AccountTestCase.sha256($0) }, hash, "account-035: downloaded")
        XCTAssertEqual(bytes.flatMap { UIImage(data: $0) }?.size, CGSize(width: 400, height: 200), "account-035: …and it is the picture")
        XCTAssertNotNil(b.account.files.cached(hash), "account-036")

        // The other way: a picture B adds is downloaded and drawn by the app.
        let green = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).jpegData(withCompressionQuality: 0.9) { context in
            UIColor(red: 0, green: 0.8, blue: 0, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }
        let scale = UIScreen.main.scale
        now {
            let ref = try b.account.files.put(green, format: .jpeg, width: Int(64 * scale), height: Int(64 * scale))
            await b.change { $0.images.append(BoardImage(file: ref, height: 200, id: randomId(), layer: .front, order: 99, width: 200, x: 700, y: 500)) }
        }
        account("sync")
        waitFor("B's picture on the app's board") { self.images.count == 3 }
        waitFor("account-035: the app downloaded and drew it", timeout: 15) {
            // The middle of B's picture, where the camera shows it.
            let colour = self.pixel(800 + (Double(self.field("x")) ?? 0), 600 + (Double(self.field("y")) ?? 0))
            return colour.count == 3 && colour[1] > 150 && colour[0] < 80 && colour[2] < 80
        }
        now { b.close() }
    }

    // ── Stickers ────────────────────────────────────────────────────────

    func test_account_037_account_038_account_039_stickers() {
        let (session, b) = signedIn()
        let id = boardOnB(b, "Stickers")
        now {
            for sticker in b.account.stickers.list() { b.account.stickers.remove(sticker.id) }
            await b.account.stickers.lastCommit?.value
            await b.sent()
        }
        launchApp(session: session)
        openBoard(id)
        drag((300, 300), (400, 380))
        waitFor("a stroke") { self.int("strokes") == 1 }
        key("v")
        tap(350, 340)
        waitFor("selected") { (self.dump["selection"] as? [String] ?? []).count == 1 }
        element("sticker-pill").tap()
        waitFor("saved as a sticker") { self.int("stickers") == 1 }
        appSent()
        now { await b.sync() }
        XCTAssertEqual(b.account.stickers.list().map(\.number), [1], "account-037")

        // B saves one too: it is in the app's drawer, under the next number.
        now {
            let content = BoardContent(images: [], strokes: [b.line(0, 0, to: 50, 50)], texts: [])
            let sticker = createSticker(content, Bounds(height: 50, width: 50, x: 0, y: 0), lowestFreeNumber(b.account.stickers.list().map(\.number)), now: nowMs(), createId: createUuid)
            _ = b.account.stickers.add(sticker)
            await b.account.stickers.lastCommit?.value
            await b.sent()
        }
        account("sync")
        element("toolbar-stickers").tap()
        XCTAssertTrue(element("sticker-drawer").waitForExistence(timeout: 5))
        XCTAssertTrue(element("sticker-place-1").waitForExistence(timeout: 8), "account-038")
        XCTAssertTrue(element("sticker-place-2").waitForExistence(timeout: 8), "account-038: B's sticker, as number 2")

        // Deleting on one device removes it on the other, both ways.
        element("sticker-delete-2").tap()
        waitFor("deleted on the app") { self.int("stickers") == 1 }
        appSent()
        now {
            await b.sync()
            XCTAssertEqual(b.account.stickers.list().map(\.number), [1], "account-039")
            b.account.stickers.remove(b.account.stickers.list()[0].id)
            await b.account.stickers.lastCommit?.value
            await b.sent()
        }
        account("sync")
        waitFor("account-039: deleting it on B removes it on the app") { self.int("stickers") == 0 }
    }

    // ── Compaction ──────────────────────────────────────────────────────

    func test_account_040_account_041_account_042_account_043_account_044_compaction() {
        let (session, b) = signedIn()
        let id = boardOnB(b, "Compaction")
        func row() -> [String: Any] { now { await b.rows("/rest/v1/boards?id=eq.\(id)&select=head_seq,snapshot_seq,patch_bytes") }!.first ?? [:] }
        now { try await b.open(id) }
        // B sends 97 patches, one stroke each.
        now(120) {
            for index in 0..<97 {
                let x = 60 + Double(index % 40) * 12
                let y = 700 + Double(index / 40) * 12
                await b.change { $0.strokes.append(b.line(x, y, to: x + 6, y + 4)) }
            }
        }
        let before = row()
        XCTAssertEqual(before["snapshot_seq"] as? Int, 0, "account-040: \(before)")
        XCTAssertEqual(before["head_seq"] as? Int, 97, "account-040: \(before)")

        // The app sends the patches that take it past 100, and compacts.
        launchApp(session: session)
        openBoard(id)
        waitFor("B's strokes") { self.int("strokes") == 97 }
        for index in 0..<4 {
            drag((300 + Double(index) * 60, 300), (340 + Double(index) * 60, 330))
            waitFor("stroke \(index)") { self.int("strokes") == 98 + index }
            appSent()
        }
        var compacted: [String: Any] = [:]
        until("account-041: the board is written back as one snapshot", timeout: 15) {
            compacted = row()
            return (compacted["snapshot_seq"] as? Int ?? 0) >= 100
        }
        let snapshotSeq = compacted["snapshot_seq"] as? Int ?? 0
        let left = now { await b.rows("/rest/v1/board_patches?board_id=eq.\(id)&select=seq") }!.compactMap { $0["seq"] as? Int }
        XCTAssertTrue(left.allSatisfy { $0 > snapshotSeq }, "account-041: \(left) after \(snapshotSeq)")
        XCTAssertLessThan(compacted["patch_bytes"] as? Int ?? .max, 2000, "account-041: \(compacted)")

        now { await b.sync() }
        XCTAssertEqual(b.board.strokes.map(\.id), strokeIds, "account-042")
        XCTAssertEqual(strokeIds.count, 101, "account-042")

        now { await b.change { $0.strokes.append(b.line(900, 200, to: 1000, 220)) } }
        account("sync")
        waitFor("account-043: saving goes on after it") { self.int("strokes") == 102 }
        XCTAssertEqual(b.board.strokes.map(\.id), strokeIds, "account-043")
        XCTAssertEqual(row()["head_seq"] as? Int, snapshotSeq + 1 + left.count, "account-043")

        // A device that has never seen the board opens it complete.
        let c = Device(session: b.session)
        now {
            try await c.ready()
            try await c.open(id)
        }
        XCTAssertEqual(c.board.strokes.map(\.id), strokeIds, "account-044")
        now {
            c.close()
            b.close()
        }

        // …and so does the app, from nothing on the device.
        app.terminate()
        launchApp(session: session, reset: true)
        openBoard(id)
        waitFor("account-044: the app opens it complete") { self.int("strokes") == 102 }
    }

    // ── Deleting a board ────────────────────────────────────────────────

    func test_account_045_account_046_account_047_deletedOnAnotherDevice() {
        let (session, b) = signedIn()
        let id = boardOnB(b, "To delete")
        launchApp(session: session, files: ["PIC": BoardTestCase.file("picture.png", "image/png", AccountTwinTests.picture())])
        openBoard(id)
        run("import paste PIC")
        waitFor("a picture") { self.images.count == 1 }
        appSent(timeout: 30)
        let hash = str(images[0], "hash")

        now {
            await b.sync()
            b.account.library.remove(id)
            await b.sent()
        }
        account("sync")
        XCTAssertTrue(element("notice-title").waitForExistence(timeout: 10), "account-045")
        XCTAssertEqual(element("notice-title").label, "This board was deleted", "account-045")
        XCTAssertEqual(element("notice-text").label, "It was deleted here or on another of your devices.")
        XCTAssertFalse(canvas.exists, "account-045: the board closed")

        let rows = now { await b.rows("/rest/v1/library_nodes?id=eq.\(id)&select=id,deleted") }!
        XCTAssertEqual(rows.count, 1, "account-046")
        XCTAssertEqual(rows.first?["deleted"] as? Bool, true, "account-046")
        let kept = now { await b.request("/storage/v1/object/authenticated/files/\(session.user.id)/\(hash).jpg") }!
        XCTAssertEqual(kept.status, 200, "account-047")

        // "All boards" goes back; the board is in Recently deleted, and can be restored.
        element("notice-link").tap()
        until("the library") { self.exists("library-page") }
        element("open-trash").tap()
        XCTAssertTrue(element("trash").waitForExistence(timeout: 5))
        XCTAssertTrue((state["trash"] as? [Row] ?? []).contains { self.str($0, "id") == id })
    }

    // ── Another account ─────────────────────────────────────────────────

    func test_account_048_account_049_account_050_anotherAccount() {
        let (session, b) = signedIn()
        let id = boardOnB(b, "Alice's")
        now {
            try await b.open(id)
            await b.change { $0.strokes.append(b.line(10, 10, to: 50, 50)) }
            b.close()
        }
        let bob = now(60) { try await AccountTestCase.device(AccountTestCase.address("bob")) }!
        let bobSession = now(60) { try await AccountTestCase.session(bob.session.user.email) }!
        launchApp(session: bobSession)
        XCTAssertTrue(element("library-empty").waitForExistence(timeout: 10), "account-048")
        XCTAssertEqual(appItems.count, 0, "account-048")

        // With sharing on, an unreachable board may be someone else's: "You
        // need access" (spec/collaboration.md §1.4); with it off, "Board not found".
        let sharingOn = now { await bob.rows("/rest/v1/app_config?select=sharing_enabled&limit=1") }?.first?["sharing_enabled"] as? Bool == true
        account("open \(id)")
        XCTAssertTrue(element("notice-title").waitForExistence(timeout: 10), "account-049")
        XCTAssertEqual(element("notice-title").label, sharingOn ? "You need access" : "Board not found", "account-049")
        XCTAssertEqual(
            element("notice-text").label,
            sharingOn ? "Ask the owner to share this board with you." : "It is not in your account. It may belong to another account.", "account-049"
        )
        XCTAssertFalse(canvas.exists, "account-049")

        let nodes = now { await bob.rows("/rest/v1/library_nodes?id=eq.\(id)&select=id") }!
        let changes = now { await bob.request("/rest/v1/rpc/board_changes_b64", method: "POST", body: ["p_board_id": id, "p_after_seq": 0]) }!
        let file = now { await bob.request("/storage/v1/object/authenticated/files/\(session.user.id)/anything.jpg") }!
        XCTAssertEqual(nodes.count, 0, "account-050")
        XCTAssertEqual((changes.json as? [Any])?.count ?? 0, 0, "account-050: \(String(decoding: changes.data, as: UTF8.self))")
        XCTAssertGreaterThanOrEqual(file.status, 400, "account-050")
    }

    // ── Sign-out ────────────────────────────────────────────────────────

    func test_account_057_account_058_account_059_account_060_signOut() {
        let (session, b) = signedIn()
        let id = boardOnB(b, "Before sign-out")
        launchApp(session: session, arguments: ["-uiTestPencilSeen", "YES"])
        openBoard(id)
        drag((300, 300), (400, 320))
        appSent()
        // Something of the app's own on the pasteboard, and the two settings that stay.
        account("copy-board;lang sv")
        element("toolbar-all-canvases").tap()
        until("the library") { self.exists("library-page") }
        let before = state
        XCTAssertEqual(before["clipboardOwn"] as? Bool, true)
        XCTAssertEqual((before["accounts"] as? [String])?.count, 1, "the account's database is on the device")
        let device = before["device"] as? String ?? ""
        XCTAssertNotNil(device.range(of: "^[0-9a-f]{16}$", options: .regularExpression))

        element("account-button").tap()
        XCTAssertTrue(element("account-panel").waitForExistence(timeout: 5))
        XCTAssertEqual(element("account-email").label, AccountTwinTests.email, "account-057")
        // In Swedish: `lang sv` above, so the panel speaks it.
        XCTAssertEqual(element("save-state").label, "Alla ändringar är sparade i ditt konto.")
        element("sign-out").tap()
        XCTAssertTrue(element("sign-out-warning").waitForExistence(timeout: 10))
        XCTAssertEqual(element("sign-out-warning").label, "När du loggar ut tas den här enhetens kopia av dina tavlor bort.")
        element("sign-out-confirm").tap()
        XCTAssertTrue(element("sign-in-page").waitForExistence(timeout: 15), "account-058")

        let left = state
        XCTAssertEqual(left["session"] as? Bool, false, "account-058: the session")
        XCTAssertEqual(left["user"] as? String, "", "account-058")
        XCTAssertEqual(left["clipboardOwn"] as? Bool, false, "account-058: the pasteboard")
        XCTAssertEqual((left["accounts"] as? [String]) ?? ["?"], [], "account-058: the account's database")
        XCTAssertEqual((left["support"] as? [String]) ?? ["?"], [], "account-058: Application Support")
        XCTAssertEqual((left["documents"] as? [String]) ?? ["?"], [], "account-058: Documents")
        XCTAssertEqual((left["cacheFiles"] as? [String]) ?? ["?"], [], "account-058: Caches (folders: \(left["caches"] ?? "?"))")
        let kept = Set(left["defaults"] as? [String] ?? ["?"])
        XCTAssertTrue(kept.isSubset(of: AccountTestCase.keptSettings), "account-058: settings left: \(kept)")
        XCTAssertEqual(left["lang"] as? String, "sv", "the language stays")

        app.terminate()
        launchApp(session: nil, reset: false)
        XCTAssertTrue(element("sign-in-page").waitForExistence(timeout: 10), "account-059")
        account("lang en")

        // The other device stays signed in.
        now { await b.sync() }
        XCTAssertNotNil(b.store.state.user, "account-060")
        let rows = now { await b.rows("/rest/v1/library_nodes?id=eq.\(id)&select=id") }!
        XCTAssertEqual(rows.count, 1, "account-060: B's session still works")

        // Signing in again on this device: a new replica id, never the old one.
        app.terminate()
        let again = now(60) { try await AccountTestCase.session(AccountTwinTests.email) }!
        AccountTwinTests.appSession = again
        launchApp(session: again, reset: false)
        let next = state["device"] as? String ?? ""
        XCTAssertNotNil(next.range(of: "^[0-9a-f]{16}$", options: .regularExpression))
        XCTAssertNotEqual(next, device, "the replica id is made per sign-in")
    }
}
