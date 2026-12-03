// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import XCTest

/// The phase-7 pictures under design/captures/phase7: sign-in, the library
/// with folders and boards, Recently deleted, a board with its toolbar, and
/// the account panel while offline. Against the local stack
/// (`pnpm db:start`); skipped unless a folder is named:
///
///     TEST_RUNNER_CAPTURE_DIR=/abs/path node ios/e2e-plan.mjs CanvasUITests/AccountCaptureTests
///
/// Landscape; nothing of the test bridge is in the pictures (`quiet`). The
/// content comes from a second device of the account (`Device`).
@MainActor
final class AccountCaptureTests: AccountTestCase {
    private var folder = ""

    private func shoot(_ name: String) throws { try capture(name, in: folder) }

    private func start(session: StoredSession?, reset: Bool, offline: Bool = false) { captureStart(session: session, reset: reset, offline: offline) }

    func test_capture_phase7_accounts() throws {
        guard let named = ProcessInfo.processInfo.environment["CAPTURE_DIR"], !named.isEmpty else {
            throw XCTSkip("no CAPTURE_DIR: nothing to capture")
        }
        folder = named
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }

        // 1. Sign-in, on a device that has no account.
        start(session: nil, reset: true)
        XCTAssertTrue(element("sign-in-page").waitForExistence(timeout: 20))
        try shoot("01-sign-in")
        app.terminate()

        // The account, filled from a second device.
        // An address fit to be seen in a picture. With the local stack's
        // service-role key (`node ios/e2e-plan.mjs`, as the plan tests) what an
        // earlier run left in the account is removed first, and the account after.
        let email = "anna@example.com"
        let b: Device = now(60) { try await AccountTestCase.device(email) }
        let session: StoredSession = now(60) { try await AccountTestCase.session(email) }
        if Service.key != nil {
            let user = session.user.id
            Service.call("/rest/v1/library_nodes?owner_id=eq.\(user)", method: "DELETE")
            addTeardownBlock { Service.removeUser(user) }
        }
        let wavesId: String = now(60) {
            let library: LibraryStore = b.account.library
            let algebra = library.create(.folder, "Linear algebra", nil)
            let mechanics = library.create(.folder, "Mechanics", nil)
            _ = library.create(.folder, "Exam prep", nil)
            await b.sent()
            _ = try await self.make(b, "Eigenvalues", in: algebra, self.notes("Eigenvalues", colour: "#66bfbf"))
            _ = try await self.make(b, "Free body diagrams", in: mechanics, self.geometry())
            let wavesId = try await self.make(b, "Waves", in: nil, self.waves())
            _ = try await self.make(b, "Pythagoras", in: nil, self.geometry())
            _ = try await self.make(b, "Lecture 4 notes", in: nil, self.notes("Lecture 4", colour: "#FFDE59"))
            _ = try await self.make(b, "Lab report sketch", in: nil, self.notes("Lab 2", colour: "#F7B5A6"))
            // Two things in Recently deleted.
            let old = try await self.make(b, "Old scratch board", in: nil, self.notes("Scratch", colour: "#ff8a4c"))
            let drafts = library.create(.folder, "Drafts", nil)
            _ = try await self.make(b, "Draft 1", in: drafts, self.waves())
            await b.sent()
            library.remove(old)
            library.remove(drafts)
            await b.sent()
            return wavesId
        }

        // 2. The library.
        start(session: session, reset: true)
        XCTAssertTrue(element("library-page").waitForExistence(timeout: 30))
        let cards = app.descendants(matching: .any).matching(identifier: "board-card")
        waitFor("the boards", timeout: 30) { cards.count == 4 }
        settle(4) // the pictures of the boards
        try shoot("02-library")

        // 3. Recently deleted.
        element("open-trash").tap()
        XCTAssertTrue(element("trash").waitForExistence(timeout: 5))
        try shoot("03-recently-deleted")
        element("crumb-root").tap()
        waitFor("the library again") { cards.count == 4 }

        // 4. A board with its toolbar.
        cards.matching(NSPredicate(format: "label == %@", "Waves")).firstMatch.tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 20), "the board did not open")
        waitFor("the board's content") { self.int("strokes") == 5 && self.int("latexRenders") >= 1 }
        try shoot("04-board")
        app.terminate()

        // 5. Offline: the board opens from the device, a stroke is kept
        // there, and the account panel says so.
        start(session: nil, reset: false, offline: true)
        XCTAssertTrue(element("library-page").waitForExistence(timeout: 30))
        waitFor("the boards, from the device", timeout: 20) { cards.count == 4 }
        cards.matching(NSPredicate(format: "label == %@", "Waves")).firstMatch.tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 20), "the board did not open offline")
        waitFor("the board's content") { self.int("strokes") == 5 }
        // Underline the heading, twice.
        drag((200, 150), (640, 156))
        drag((204, 162), (600, 166))
        waitFor("the strokes") { self.int("strokes") == 7 }
        settle(2.5) // the save delay
        element("toolbar-account").tap()
        XCTAssertTrue(element("account-panel").waitForExistence(timeout: 5))
        waitFor("the offline state") { (self.element("save-state").value as? String) == "offline" }
        try shoot("05-offline")
        app.terminate()
        _ = wavesId
    }
}

/// What the capture tests share: the picture itself, the quiet launch in
/// landscape, and boards with something drawn on them.
extension AccountTestCase {
    func capture(_ name: String, in folder: String) throws {
        settle(1.5)
        let shot = XCUIScreen.main.screenshot().image
        guard let pixels = shot.cgImage else { return XCTFail("no picture") }
        // The screen is captured as the panel is built, portrait; turn it.
        XCTAssertGreaterThan(pixels.height, pixels.width, "the picture is not the panel's")
        let size = CGSize(width: pixels.height, height: pixels.width)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let turned = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let canvas = context.cgContext
            canvas.translateBy(x: 0, y: size.height)
            canvas.rotate(by: -.pi / 2)
            UIImage(cgImage: pixels).draw(in: CGRect(x: 0, y: 0, width: pixels.width, height: pixels.height))
        }
        guard let data = turned.pngData() else { return XCTFail("no PNG") }
        try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }

    func captureStart(session: StoredSession?, reset: Bool, offline: Bool = false) {
        app = XCUIApplication()
        app.launchArguments = ["-uiTestBridge", "quiet", "-uiTestReset", reset ? "YES" : "NO"]
        if let session, let data = try? JSONEncoder().encode(session) { app.launchEnvironment["UITEST_SESSION"] = String(decoding: data, as: UTF8.self) }
        if offline { app.launchEnvironment["UITEST_OFFLINE"] = "1" }
        for (name, value) in environment { app.launchEnvironment[name] = value }
        app.launch()
        // Turned once the app is there to turn with it; from portrait, so
        // that the device is told even when it believes it is turned already.
        let window = app.windows.firstMatch
        for _ in 0..<3 where !(window.frame.width > window.frame.height) {
            XCUIDevice.shared.orientation = .portrait
            settle(1)
            XCUIDevice.shared.orientation = .landscapeLeft
            settle(2)
        }
        XCTAssertGreaterThan(window.frame.width, window.frame.height, "the app did not turn to landscape")
    }

    // ── Content ─────────────────────────────────────────────────────────

    func wave(_ x: Double, _ y: Double, length: Double, height: Double, turns: Double, colour: String, width: Double = 4, brush: Brush = .pen) -> Stroke {
        let points = (0...120).map { step -> Point in
            let t = Double(step) / 120
            return Point(x: x + t * length, y: y - sin(t * turns * 2 * .pi) * height)
        }
        return Stroke(brush: brush, color: colour, geometry: .freehand(points: points), id: randomId(), width: width, precision: 3)
    }

    func loops(_ x: Double, _ y: Double, count: Int, size: Double, colour: String) -> Stroke {
        let points = (0...(count * 24)).map { step -> Point in
            let t = Double(step) / 24
            return Point(x: x + t * size * 1.25 + sin(t * 2 * .pi) * size * 0.45, y: y - (1 - cos(t * 2 * .pi)) * size * 0.5)
        }
        return Stroke(color: colour, geometry: .freehand(points: points), id: randomId(), width: 3, precision: 3)
    }

    func line(_ x: Double, _ y: Double, _ x2: Double, _ y2: Double, _ colour: String, _ width: Double = 3) -> Stroke {
        Stroke(color: colour, geometry: .line(from: Point(x: x, y: y), to: Point(x: x2, y: y2)), id: randomId(), width: width, precision: 3)
    }

    func text(_ text: String, _ x: Double, _ y: Double, size: Double = 28, width: Double = 520) -> TextBox {
        TextBox(color: "#ffffff", fontSize: size, height: size * 1.6, id: randomId(), text: text, width: width, x: x, y: y)
    }

    /// Axes with a sine and a cosine, and their names.
    func waves() -> Board {
        Board(
            images: [],
            strokes: [
                line(140, 420, 1000, 420, "#8a90a8"), line(180, 180, 180, 660, "#8a90a8"),
                wave(180, 420, length: 800, height: 170, turns: 2, colour: "#FFDE59", width: 5),
                wave(180, 420, length: 800, height: 110, turns: 3, colour: "#66bfbf", width: 5, brush: .neon),
                loops(1060, 300, count: 4, size: 30, colour: "#ffffff"),
            ],
            texts: [text("Waves: $y = A\\sin(\\omega t)$", 200, 90, size: 34, width: 640)]
        )
    }

    /// A triangle with its sides named, a square and a circle.
    func geometry() -> Board {
        Board(
            images: [],
            strokes: [
                Stroke(color: "#F7B5A6", fill: nil, geometry: .rightTriangle(x0: 220, y0: 560, x1: 620, y1: 260), id: randomId(), width: 5, precision: 3),
                Stroke(color: "#00a6a6", geometry: .square(x: 760, y: 250, side: 260), id: randomId(), width: 5, precision: 3),
                Stroke(color: "#FFDE59", geometry: .circle(cx: 890, cy: 380, r: 130), id: randomId(), width: 5, precision: 3),
                loops(240, 660, count: 6, size: 28, colour: "#ffffff"),
            ],
            texts: [text("a² + b² = c²", 250, 150, size: 40, width: 420)]
        )
    }

    /// Lines of handwriting under a heading.
    func notes(_ heading: String, colour: String) -> Board {
        var strokes = [line(160, 190, 760, 190, colour, 4)]
        for row in 0..<5 { strokes.append(loops(170, 290 + Double(row) * 80, count: 9 - row, size: 30, colour: "#ffffff")) }
        strokes.append(Stroke(color: colour, geometry: .circle(cx: 900, cy: 430, r: 90), id: randomId(), width: 5, precision: 3))
        return Board(images: [], strokes: strokes, texts: [text(heading, 160, 110, size: 36, width: 600)])
    }

    func make(_ b: Device, _ name: String, in parent: String?, _ board: Board) async throws -> String {
        let id = b.account.library.create(.canvas, name, parent)
        await b.sent()
        try await b.open(id)
        await b.change { $0 = board }
        b.close()
        return id
    }
}
