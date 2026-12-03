// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import XCTest

/// The twins of the web's `plan` suite (web/e2e/plan.mjs): the free plan's
/// limit and the paywall, Settings in English and Swedish, export, a
/// subscription and its lapse with read-only boards, the Trash, change of
/// email, sign-out leaving nothing behind, and account deletion — against
/// the local stack, with the App Store played by a StoreKit test session.
///
/// Run with `node ios/e2e-plan.mjs` (see `Service`): these tests switch
/// billing on for the whole local stack while they run, so nothing else
/// should use it at the same time.
@MainActor
final class PlanTwinTests: PlanTestCase {
    // ── Billing on: the free plan's limit and the paywall ───────────────

    func test_plan_014_plan_015_plan_016_plan_017_plan_018_plan_019_plan_020_plan_021_plan_022_plan_023_plan_024_plan_025_plan_027_plan_028_thePaywall() {
        Service.setBilling(true)
        let bob = newUser("free")
        for name in ["One", "Two", "Three"] { XCTAssertEqual(addCanvas(bob.session, name).answer.status, 201) }
        let fourth = addCanvas(bob.session, "Four").answer
        XCTAssertEqual(fourth.status, 402, "plan-014")
        XCTAssertEqual(fourth.row["code"] as? String, "PT402", "plan-014")
        XCTAssertEqual(fourth.row["message"] as? String, "plan_limit_canvases", "plan-014")
        let folder = Service.rest(bob.session, "/rest/v1/library_nodes", method: "POST", body: ["id": UUID().uuidString.lowercased(), "kind": "folder", "name": "Folder"])
        XCTAssertEqual(folder.status, 201, "plan-015")

        launchPlan(bob.session)
        until("the three boards") { self.state["liveCanvases"] as? Int == 3 }
        until("the plan") { self.billing["enabled"] as? Bool == true }
        press("new-board")
        paywallOpen()
        XCTAssertEqual(state["route"] as? String, "library", "plan-016")
        XCTAssertEqual(state["liveCanvases"] as? Int, 3, "plan-016: nothing was made")
        pricesShown()
        XCTAssertEqual(value("plan-yearly"), "selected", "plan-017")
        XCTAssertEqual(value("plan-monthly"), "", "plan-017")
        XCTAssertEqual(label("plan-yearly-price"), "349 kr per year (about 29 kr/month)", "plan-018")
        XCTAssertEqual(label("plan-monthly-price"), "49 kr per month", "plan-018")
        XCTAssertEqual(label("plan-yearly-note"), "7 days free, then 349 kr per year.", "plan-019")
        XCTAssertEqual(label("paywall-buy"), "Start 7-day free trial – then 349 kr/year", "plan-019")
        XCTAssertEqual(label("paywall-under-button"), "Renews automatically until you cancel. Cancel anytime in Settings → Subscription. Price incl. VAT.", "plan-020")
        XCTAssertEqual(
            label("paywall-after-cancel"),
            "If you cancel, nothing is deleted. You keep editing your 3 most recently edited boards; the rest become read-only (you can still open, export and delete them). While you have more than 3 boards, you can't add new ones.",
            "plan-021"
        )
        XCTAssertEqual(
            label("paywall-reason"),
            "On the free plan you can edit up to 3 boards. You can always open, export and delete all your boards. With Plus you can make as many boards as you like and edit all of them.",
            "plan-022"
        )
        XCTAssertEqual(fourth.row["details"] as? String, "The free plan allows 3 boards.", "plan-022: the server's word for it")
        let everything = app.descendants(matching: .staticText).allElementsBoundByIndex.map(\.label) + app.descendants(matching: .button).allElementsBoundByIndex.map(\.label)
        XCTAssertFalse(everything.contains { $0.range(of: "picture", options: .caseInsensitive) != nil }, "plan-023: \(everything)")
        XCTAssertEqual(label("paywall-terms"), "Terms of Service", "plan-024")
        XCTAssertEqual(label("paywall-privacy"), "Privacy Policy", "plan-024")
        XCTAssertTrue(exists("paywall-restore"), "guideline 3.1.2: Restore purchases")
        // The price charged is larger than every other text of the sheet (and heavier).
        let look = (state["look"] as? [String: Row])?["plan-yearly"] ?? [:]
        let price = num(look, "price")
        for other in ["name", "note", "text", "small", "button", "title"] {
            XCTAssertGreaterThanOrEqual(price, num(look, other), "plan-025: \(other)")
        }
        for other in ["name", "note", "text", "small", "button"] { XCTAssertGreaterThan(price, num(look, other), "plan-025: \(other)") }
        XCTAssertGreaterThanOrEqual(num(look, "priceWeight"), 800, "plan-025")
        XCTAssertGreaterThan(element("plan-yearly-price").frame.height, element("plan-yearly-note").frame.height - 0.5, "plan-025: as drawn")

        press("plan-monthly")
        until("the monthly plan") { self.value("plan-monthly") == "selected" }
        XCTAssertEqual(label("paywall-buy"), "Subscribe – 49 kr/month", "plan-027")
        closePaywall()
        XCTAssertTrue(card("Three").exists, "plan-028")
        XCTAssertEqual(state["liveCanvases"] as? Int, 3, "plan-028")
    }

    // ── Billing off: nothing is limited, nothing about buying shows; the export ──

    func test_plan_002_plan_003_plan_004_plan_005_plan_006_plan_007_plan_008_plan_009_plan_010_plan_011_plan_012_billingOffAndTheExport() throws {
        Service.setBilling(false)
        launchApp(session: nil)
        XCTAssertTrue(element("sign-in-page").waitForExistence(timeout: 10))
        // This build names no terms of its operator (ios/Config.xcconfig): no line about them.
        XCTAssertFalse(exists("sign-in-terms"), "plan-002")
        app.terminate()

        let ann = newUser("plan")
        let made = ["One", "Two", "Three", "Four"].map { addCanvas(ann.session, $0).answer.status }
        XCTAssertEqual(made, [201, 201, 201, 201], "plan-003")
        launchPlan(ann.session)
        until("the four boards") { self.state["liveCanvases"] as? Int == 4 }
        press("new-board")
        XCTAssertTrue(canvas.waitForExistence(timeout: 15), "plan-004: a fifth board opens")
        XCTAssertFalse(exists("paywall"), "plan-004")
        let fifth = state["routeId"] as? String ?? ""
        waitFor("the first paint") { self.int("paints") >= 1 }
        drag((300, 300), (420, 340))
        waitFor("a stroke") { self.int("strokes") == 1 }
        appSent()
        addFile(ann.session, fifth, PlanTestCase.png)
        toLibrary()
        XCTAssertEqual(state["liveCanvases"] as? Int, 5, "plan-004")

        openSettings()
        // The iPad's own part, "This iPad" (language, Pencil only), sits before About.
        XCTAssertEqual(labels("settings-section"), ["Account", "Export", "This iPad", "About"], "plan-005")
        XCTAssertFalse(exists("plan-name") || exists("upgrade"), "plan-005: nothing about a subscription")
        XCTAssertEqual(label("settings-email"), ann.email, "plan-006")
        XCTAssertEqual(label("change-email-open"), "Change email", "plan-006")
        XCTAssertEqual(label("delete-account-open"), "Delete account", "plan-006")
        XCTAssertEqual(label("export-run"), "Export everything", "plan-007")

        let export = exportEverything()
        XCTAssertNotNil(export.name.range(of: #"^altu-draw-export-\d{4}-\d{2}-\d{2}\.zip$"#, options: .regularExpression), "plan-008: \(export.name)")
        let names = export.files.keys.sorted()
        XCTAssertTrue(["README.txt", "library.json", "stickers.json"].allSatisfy(names.contains), "plan-009: \(names)")
        XCTAssertEqual(acbCount(export.files), 5, "plan-009: \(names)")
        XCTAssertEqual(names.filter { $0.range(of: #"^boards/.+\.json$"#, options: .regularExpression) != nil }.count, 5, "plan-009: \(names)")
        let library = json(export.files["library.json"])
        let nodes = library["nodes"] as? [[String: Any]] ?? []
        let entry = nodes.first { $0["id"] as? String == fifth } ?? [:]
        let acb = try XCTUnwrap(export.files[entry["acb"] as? String ?? ""], "plan-010: the fifth board's .acb")
        let set = try decodeSnapshot(acb)
        XCTAssertEqual(try encodeSnapshot(set), acb, "plan-010: byte for byte")
        XCTAssertEqual(boardOfRecords(set).strokes.count, 1, "plan-010")
        let exported = json(export.files[entry["json"] as? String ?? ""])
        XCTAssertEqual(exported["format"] as? String, "altu-draw-board", "plan-011")
        XCTAssertEqual(exported["id"] as? String, fifth, "plan-011")
        XCTAssertEqual(((exported["board"] as? [String: Any])?["strokes"] as? [Any])?.count, 1, "plan-011")
        XCTAssertEqual(library["format"] as? String, "altu-draw-export", "plan-012")
        XCTAssertEqual(nodes.filter { $0["kind"] as? String == "canvas" && $0["acb"] is String && $0["json"] is String }.count, 5, "plan-012")
        closeSettings()
    }

    // ── Settings on the free plan, in English and in Swedish ────────────

    func test_plan_029_plan_030_plan_031_plan_032_plan_033_plan_034_plan_035_settingsOnTheFreePlan() {
        Service.setBilling(true)
        let bob = newUser("free")
        for name in ["One", "Two", "Three"] { addCanvas(bob.session, name) }
        launchPlan(bob.session)
        until("the plan") { self.billing["enabled"] as? Bool == true && self.state["liveCanvases"] as? Int == 3 }
        openSettings()
        XCTAssertEqual(labels("settings-section"), ["Account", "Export", "Subscription", "This iPad", "About"], "plan-029")
        XCTAssertEqual(label("plan-name"), "Free", "plan-030")
        XCTAssertEqual(label("free-usage"), "3 of 3 boards used on the free plan.", "plan-030")
        press("upgrade")
        paywallOpen()
        XCTAssertTrue(exists("paywall-after-cancel"), "plan-031")
        closePaywall()

        press("lang-sv")
        until("Swedish") { self.label("settings-title") == "Inställningar" }
        XCTAssertEqual(labels("settings-section"), ["Konto", "Exportera", "Prenumeration", "Den här iPaden", "Om"], "plan-032")
        XCTAssertEqual(label("change-email-open"), "Byt e-postadress", "plan-033")
        XCTAssertEqual(label("delete-account-open"), "Radera konto", "plan-033")
        XCTAssertEqual(label("export-run"), "Exportera allt", "plan-033")
        press("upgrade")
        paywallOpen()
        pricesShown()
        XCTAssertEqual(label("plan-yearly-price"), "349 kr per år (cirka 29 kr/mån)", "plan-034")
        XCTAssertEqual(label("paywall-under-button"), "Förnyas automatiskt tills du säger upp. Säg upp när som helst under Inställningar → Prenumeration. Pris inkl. moms.", "plan-034")
        XCTAssertEqual(label("paywall-buy"), "Starta 7 dagars gratis provperiod – sedan 349 kr/år", "plan-034")
        XCTAssertEqual(label("paywall-restore"), "Återställ köp")
        closePaywall()
        press("delete-account-open")
        XCTAssertEqual(label("delete-account-title"), "Radera ditt konto?", "plan-035")
        XCTAssertEqual(
            label("delete-text"),
            "Kontot och alla dina anteckningar, bilder och stickers raderas från vår server. Det går inte att ångra. Exportera först om du vill spara något.",
            "plan-035"
        )
        press("delete-cancel")
        press("lang-en")
        until("English") { self.label("settings-title") == "Settings" }
        closeSettings()
    }

    // ── A subscription unlocks; who sold it ─────────────────────────────

    func test_plan_036_plan_037_plan_038_plan_039_plan_040_aSubscription() {
        Service.setBilling(true)
        let bob = newUser("sub")
        for name in ["One", "Two", "Three"] { addCanvas(bob.session, name) }
        launchPlan(bob.session)
        until("the plan") { self.billing["enabled"] as? Bool == true && self.state["liveCanvases"] as? Int == 3 }
        Service.subscribe(bob.id)
        plan("Plus") { $0["entitled"] as? Bool == true }
        press("new-board")
        XCTAssertTrue(canvas.waitForExistence(timeout: 15), "plan-036: a fourth board opens")
        appSent()
        XCTAssertEqual(Service.rest(bob.session, "/rest/v1/library_nodes?kind=eq.canvas&select=id").rows.count, 4, "plan-036")
        XCTAssertFalse(exists("paywall"), "plan-036")
        toLibrary()
        openSettings()
        XCTAssertEqual(label("plan-name"), "Altu Draw Plus", "plan-037")
        XCTAssertEqual(label("plan-date-label"), "Renews", "plan-037")
        XCTAssertFalse(label("plan-date").isEmpty, "plan-037")
        closeSettings()

        // The same subscription as bought through Apple.
        Service.unsubscribe(bob.id)
        Service.subscribe(bob.id, ["external_id": "apple-\(bob.id)", "source": "apple"])
        plan("Apple's subscription") { $0["source"] as? String == "apple" }
        openSettings()
        XCTAssertEqual(label("plan-seller"), "Apple", "plan-038")
        XCTAssertEqual(label("plan-helper"), "You bought this through Apple. Apple handles cancellations and refunds.", "plan-038")
        XCTAssertEqual(label("manage-subscription"), "Manage subscription", "plan-038")
        // Withdrawal from an App Store purchase is Apple's: its refund page, never the web's withdrawal route.
        XCTAssertEqual(label("withdraw"), "Withdraw from contract", "plan-038")
        XCTAssertEqual(value("withdraw"), "https://reportaproblem.apple.com", "plan-038")
        // Manage opens Apple's own list of subscriptions over the app.
        let managed = (state["store"] as? Row)?["managed"] as? Int ?? -1
        press("manage-subscription")
        until("plan-038: Apple's list of subscriptions to be asked for") { (self.state["store"] as? Row)?["managed"] as? Int == managed + 1 }
        press("delete-account-open")
        XCTAssertEqual(
            label("delete-apple-warning"),
            "You have an App Store subscription: deleting your account does not stop Apple's billing — cancel it in your Apple subscriptions first.",
            "plan-039"
        )
        XCTAssertTrue(exists("delete-manage-apple"), "plan-039: a way to Apple's subscriptions")
        press("delete-cancel")
        closeSettings()

        // …and on the web, from the operator.
        Service.unsubscribe(bob.id)
        Service.subscribe(bob.id, ["external_id": "sub_\(bob.id)", "product_id": "se.altu.draw.plus.monthly", "source": "stripe"])
        plan("the web's subscription") { $0["source"] as? String == "stripe" }
        openSettings()
        XCTAssertEqual(label("plan-name"), "Altu Draw Plus, monthly", "plan-040")
        XCTAssertEqual(label("plan-seller"), "Altu Group AB", "plan-040")
        // Managed where it was bought: the iPad says where, and offers no purchase and no link to one.
        XCTAssertTrue(label("manage-on-web").contains("127.0.0.1"), "plan-040: \(label("manage-on-web"))")
        XCTAssertFalse(exists("manage-subscription") || exists("upgrade"), "plan-040")
        XCTAssertEqual(label("withdraw"), "Withdraw from contract here", "plan-040")
        XCTAssertEqual(value("withdraw"), "", "plan-040: the statutory function, in the app")
        closeSettings()
        // With Plus from elsewhere the paywall offers no purchase either.
        account("plan-notice")
        paywallOpen()
        XCTAssertEqual(label("paywall-subscribed"), "You already have Altu Draw Plus.")
        XCTAssertFalse(exists("paywall-buy") || exists("paywall-restore"))
        closePaywall()
    }

    // ── Lapsed with four boards; the Trash; billing off again ───────────

    func test_plan_041_plan_042_plan_043_plan_044_plan_045_plan_092_plan_093_plan_094_plan_095_plan_096_plan_105_lapsedWithFourBoardsAndTheTrash() {
        Service.setBilling(true)
        let bob = newUser("lapse")
        var ids: [String: String] = [:]
        for name in ["One", "Two", "Three"] { ids[name] = addCanvas(bob.session, name).id }
        Service.subscribe(bob.id, ["external_id": "sub_\(bob.id)", "product_id": "se.altu.draw.plus.monthly", "source": "stripe"])
        launchPlan(bob.session)
        until("the plan") { self.billing["entitled"] as? Bool == true && self.state["liveCanvases"] as? Int == 3 }
        press("new-board")
        XCTAssertTrue(canvas.waitForExistence(timeout: 15))
        let fourth = state["routeId"] as? String ?? ""
        appSent()
        toLibrary()

        Service.lapse(bob.id, ago: 5 * 86400)
        plan("the lapse") { $0["entitled"] as? Bool == false && ($0["readOnly"] as? [String])?.count == 1 }
        openBoard(fourth)
        XCTAssertFalse(exists("read-only-banner"))
        drag((300, 300), (440, 330))
        waitFor("a stroke") { self.int("strokes") == 1 }
        appSent()
        XCTAssertGreaterThanOrEqual(serverPatches(bob.session, fourth), 1, "plan-041")
        XCTAssertFalse(exists("paywall"), "plan-041")
        toLibrary()
        XCTAssertEqual(badges, 1, "plan-043")
        openSettings()
        XCTAssertEqual(
            label("status-ended"),
            "Your subscription has ended. All your boards are still here to open, export and delete. You can keep editing the 3 you edited most recently.",
            "plan-042"
        )
        XCTAssertEqual(acbCount(exportEverything().files), 4, "plan-044")
        closeSettings()
        press("new-board")
        paywallOpen()
        XCTAssertEqual(state["liveCanvases"] as? Int, 4, "plan-045")
        XCTAssertEqual(state["route"] as? String, "library", "plan-045")
        closePaywall()

        // The Trash.
        cardMenu("One")
        press("menu-delete")
        XCTAssertEqual(label("delete-text"), "The board moves to Recently deleted on all your devices and is deleted for good after 30 days.", "plan-092")
        XCTAssertNil(label("dialog-title").range(of: "undone"), "plan-092")
        press("delete-confirm")
        appSent()
        deleteFromLibrary("Two")
        press("open-trash")
        XCTAssertTrue(element("trash").waitForExistence(timeout: 8))
        until("the two in the Trash") { Set(self.labels("trash-name")) == ["One", "Two"] }
        XCTAssertEqual(Set(labels("trash-days")), ["Deleted for good in 30 days"], "plan-093")
        trashButton("trash-restore", "One")
        appSent()
        until("One to leave the Trash") { !self.labels("trash-name").contains("One") }
        let restored = Service.rest(bob.session, "/rest/v1/library_nodes?id=eq.\(ids["One"]!)&select=deleted,deleted_at").rows.first ?? [:]
        XCTAssertEqual(restored["deleted"] as? Bool, false, "plan-094")
        XCTAssertTrue(restored["deleted_at"] is NSNull, "plan-094: \(restored)")
        trashButton("trash-delete-now", "Two")
        press("purge-confirm")
        appSent()
        until("plan-095: Two to be gone from the server") {
            Service.rest(bob.session, "/rest/v1/library_nodes?id=eq.\(ids["Two"]!)&select=id").rows.isEmpty && Service.rest(bob.session, "/rest/v1/boards?id=eq.\(ids["Two"]!)&select=id").rows.isEmpty
        }
        toLibrary()
        deleteFromLibrary("Three")
        press("open-trash")
        press("empty-trash")
        press("purge-confirm")
        appSent()
        until("plan-096: Three to be gone from the server") { Service.rest(bob.session, "/rest/v1/library_nodes?id=eq.\(ids["Three"]!)&select=id").rows.isEmpty }
        XCTAssertTrue(label("trash-intro").hasPrefix("Nothing here."), "plan-096")
        XCTAssertEqual(labels("trash-name"), [], "plan-096")

        // Billing switched off again: nothing about a subscription.
        toLibrary()
        Service.setBilling(false)
        plan("billing off") { $0["enabled"] as? Bool == false }
        openSettings()
        XCTAssertEqual(labels("settings-section"), ["Account", "Export", "This iPad", "About"], "plan-105")
        closeSettings()
        account("plan-notice")
        settle(0.6)
        XCTAssertFalse(exists("paywall"), "billing off: no paywall")
    }

    // ── Read-only boards: five boards, Plus ends ────────────────────────

    func test_plan_046_plan_047_plan_048_plan_049_plan_050_plan_051_plan_052_plan_053_plan_054_plan_055_plan_056_plan_057_plan_058_plan_059_plan_060_plan_061_plan_062_plan_063_plan_064_plan_065_plan_066_plan_067_plan_068_plan_069_plan_070_plan_071_plan_072_plan_073_plan_074_readOnlyBoards() {
        Service.setBilling(true)
        let dave = newUser("lock")
        Service.subscribe(dave.id)
        var ids: [String: String] = [:]
        for name in ["A", "B", "C", "D", "E"] { ids[name] = addCanvas(dave.session, name).id }
        // E was edited last, A first (the server's own record of the last edit).
        for (index, name) in ["E", "D", "C", "B", "A"].enumerated() { editedAt(ids[name]!, minutesAgo: Double(60 + index * 10)) }
        let readOnly = { self.serverReadOnly(dave.session, ids) }

        launchPlan(dave.session, files: ["DOT": BoardTestCase.file("dot.png", "image/png", PlanTestCase.png)])
        until("the five boards") { self.state["liveCanvases"] as? Int == 5 && self.billing["entitled"] as? Bool == true }
        XCTAssertEqual(readOnly(), "", "plan-046")
        XCTAssertEqual(badges, 0, "plan-046")
        Service.lapse(dave.id)
        XCTAssertEqual(readOnly(), "AB", "plan-047")
        plan("the two read-only boards") { ($0["readOnly"] as? [String])?.count == 2 }
        XCTAssertEqual(appReadOnly(ids), "AB", "plan-048")
        XCTAssertEqual(badges, 2, "plan-048")
        XCTAssertEqual(label("read-only-badge"), "Read-only", "plan-048")
        cardMenu("A")
        XCTAssertFalse(element("menu-rename").isEnabled, "plan-049")
        dismiss()
        cardMenu("E")
        XCTAssertTrue(element("menu-rename").isEnabled, "plan-050")
        dismiss()
        let a = ids["A"]!
        let rename = Service.rest(dave.session, "/rest/v1/library_nodes?id=eq.\(a)", method: "PATCH", body: ["name": "Hacked"])
        XCTAssertEqual(rename.status, 403, "plan-051")
        XCTAssertEqual(rename.row["code"] as? String, "PT403", "plan-051")
        XCTAssertEqual(rename.row["message"] as? String, "board_read_only", "plan-051")
        XCTAssertEqual(Service.rest(dave.session, "/rest/v1/library_nodes?id=eq.\(a)", method: "PATCH", body: ["sort_order": 42]).status, 204, "plan-052")
        let patch = Service.rest(dave.session, "/rest/v1/rpc/append_patch_b64", method: "POST", body: ["p_board_id": a, "p_body": "AQ==", "p_patch_id": UUID().uuidString.lowercased()])
        XCTAssertEqual(patch.status, 403, "plan-053")
        XCTAssertEqual(patch.row["code"] as? String, "PT403", "plan-053")
        XCTAssertEqual(patch.row["message"] as? String, "board_read_only", "plan-053")

        // On the read-only board itself.
        openBoard(a)
        XCTAssertEqual(
            label("read-only-text"), "This board is read-only on the free plan. Subscribe to Plus to edit it again, or delete boards to get within the free limit.",
            "plan-054"
        )
        XCTAssertTrue(exists("read-only-subscribe") && exists("read-only-export"), "plan-055")
        XCTAssertEqual(label("read-only-chip"), "Read-only", "plan-055")
        XCTAssertFalse(exists("tool-pen"), "plan-055: the tools give way")
        drag((300, 420), (460, 450))
        // The text tool's key, a tap where a box would go, and letters.
        run("key t")
        tap(520, 520)
        run("key h;key e;key l;key l;key o;key Escape")
        run("pasteboard DOT")
        key("v", .command)
        key("z", .command)
        settle(2.2)
        XCTAssertEqual([strokes.count, texts.count, images.count], [0, 0, 0], "plan-056")
        let untouched = state
        XCTAssertEqual(untouched["pending"] as? Int, 0, "plan-057")
        XCTAssertEqual(untouched["failed"] as? Int, 0, "plan-057")
        XCTAssertEqual(untouched["unsaved"] as? Bool, false, "plan-057")
        XCTAssertEqual(serverPatches(dave.session, a), 0, "plan-057")
        // Looking around: two fingers zoom, and the board is as it was.
        let zoom = zoomPercent
        canvas.pinch(withScale: 1.6, velocity: 1.5)
        settle(0.6)
        XCTAssertNotEqual(zoomPercent, zoom, "plan-058: the view moved")
        XCTAssertEqual([strokes.count, texts.count, images.count], [0, 0, 0], "plan-058")
        press("read-only-subscribe")
        paywallOpen()
        XCTAssertTrue(exists("paywall-after-cancel"), "plan-059")
        closePaywall()
        press("read-only-export")
        XCTAssertTrue(element("settings").waitForExistence(timeout: 8), "plan-060")
        XCTAssertEqual(acbCount(exportEverything().files), 5, "plan-060")
        closeSettings()

        // An editable one.
        let e = ids["E"]!
        openBoard(e)
        XCTAssertFalse(exists("read-only-banner"), "plan-061")
        XCTAssertTrue(exists("tool-pen"), "plan-061")
        drag((300, 420), (460, 450))
        waitFor("a stroke") { self.int("strokes") == 1 }
        appSent()
        XCTAssertEqual(serverPatches(dave.session, e), 1, "plan-062")
        account("sync")
        settle(1)
        XCTAssertEqual(readOnly(), "AB", "plan-063")

        // Subscribing again, and the next lapse.
        Service.subscribe(dave.id)
        XCTAssertEqual(readOnly(), "", "plan-064")
        plan("Plus again") { ($0["readOnly"] as? [String])?.isEmpty == true && $0["entitled"] as? Bool == true }
        openBoard(a)
        XCTAssertFalse(exists("read-only-banner"), "plan-065")
        XCTAssertTrue(exists("tool-pen"), "plan-065")
        drag((300, 420), (460, 450))
        waitFor("a stroke") { self.int("strokes") == 1 }
        appSent()
        XCTAssertEqual(serverPatches(dave.session, a), 1, "plan-066")
        Service.lapse(dave.id)
        XCTAssertEqual(readOnly(), "BC", "plan-067")
        plan("the next two read-only boards") { ($0["readOnly"] as? [String])?.count == 2 }
        settle(0.6)
        XCTAssertFalse(exists("read-only-banner"), "plan-068: the open board A is editable")
        XCTAssertTrue(exists("tool-pen"), "plan-068")

        // Deleting.
        toLibrary()
        XCTAssertEqual(appReadOnly(ids), "BC", "plan-069")
        XCTAssertEqual(badges, 2, "plan-069")
        deleteFromLibrary("E")
        account("sync")
        settle(1)
        XCTAssertEqual(readOnly(), "BC", "plan-070")
        XCTAssertEqual(badges, 2, "plan-070")
        press("open-trash")
        trashButton("trash-restore", "E")
        paywallOpen()
        XCTAssertEqual(Service.rest(dave.session, "/rest/v1/library_nodes?id=eq.\(e)&select=deleted").rows.first?["deleted"] as? Bool, true, "plan-071")
        closePaywall()
        toLibrary()
        deleteFromLibrary("B")
        until("plan-072: every board to be editable on the server") { readOnly() == "" }
        plan("no read-only board") { ($0["readOnly"] as? [String])?.isEmpty == true }
        XCTAssertEqual(badges, 0, "plan-073")
        let c = ids["C"]!
        openBoard(c)
        XCTAssertFalse(exists("read-only-banner"), "plan-074")
        drag((300, 420), (460, 450))
        waitFor("a stroke") { self.int("strokes") == 1 }
        appSent()
        XCTAssertEqual(serverPatches(dave.session, c), 1, "plan-074")
    }

    // ── An edit made offline, then Plus ends before it is sent ──────────

    func test_plan_075_plan_076_plan_077_plan_078_plan_079_plan_081_plan_082_plan_083_plan_084_plan_085_plan_086_plan_087_anOfflineEditAfterPlusEnded() throws {
        Service.setBilling(true)
        let erin = newUser("offline")
        Service.subscribe(erin.id)
        var ids: [String: String] = [:]
        for name in ["W", "X", "Y", "Z"] { ids[name] = addCanvas(erin.session, name).id }
        for (index, name) in ["Z", "Y", "X", "W"].enumerated() { editedAt(ids[name]!, minutesAgo: Double(60 + index * 10)) }
        let w = ids["W"]!
        launchPlan(erin.session)
        until("the plan") { self.billing["entitled"] as? Bool == true && self.state["liveCanvases"] as? Int == 4 }
        openBoard(w)
        account("offline on")
        drag((300, 420), (460, 450))
        waitFor("a stroke") { self.int("strokes") == 1 }
        settle(2.5)
        XCTAssertEqual(strokes.count, 1, "plan-075")
        XCTAssertGreaterThanOrEqual(state["pending"] as? Int ?? 0, 1, "plan-075")

        Service.lapse(erin.id)
        account("offline off;sync")
        until("the refused edit to be set aside") { self.state["failed"] as? Int == 1 && self.state["pending"] as? Int == 0 }
        XCTAssertTrue(element("read-only-unsynced").waitForExistence(timeout: 10), "plan-078")
        XCTAssertEqual(state["failedCodes"] as? [String], ["PT403"], "plan-076")
        XCTAssertEqual(serverPatches(erin.session, w), 0, "plan-076")
        XCTAssertEqual(strokes.count, 1, "plan-077")
        XCTAssertTrue(label("read-only-text").hasPrefix("This board is read-only on the free plan."), "plan-078")
        let unsynced =
            "This board is read-only on the free plan, so changes you make here are saved on this device only. Export the board to keep them, or subscribe to Plus to sync them. They are lost if you sign out."
        XCTAssertEqual(label("read-only-unsynced"), unsynced, "plan-078")
        drag((300, 520), (460, 550))
        settle(0.8)
        XCTAssertEqual(strokes.count, 1, "plan-079")

        // After a relaunch the change and the notice are still there (the web's reload).
        app.terminate()
        launchPlan(erin.session, reset: false)
        openBoard(w)
        XCTAssertTrue(element("read-only-unsynced").waitForExistence(timeout: 10), "after a relaunch")
        XCTAssertEqual(strokes.count, 1, "after a relaunch")

        press("read-only-export")
        XCTAssertTrue(element("settings").waitForExistence(timeout: 8))
        let held = exportEverything().files
        let acb = try XCTUnwrap(held["boards/W.acb"], "plan-081: \(held.keys.sorted())")
        XCTAssertEqual(boardOfRecords(try decodeSnapshot(acb)).strokes.count, 1, "plan-081")
        closeSettings()

        // Signing out with changes the account does not have: a warning first.
        toLibrary()
        press("account-button")
        press("sign-out")
        XCTAssertEqual(
            label("sign-out-unsaved"), "You have changes on this device that haven't been saved to your account. If you sign out, they're lost. Export first?", "plan-082"
        )
        XCTAssertEqual([label("sign-out-export"), label("sign-out-anyway")], ["Export", "Sign out anyway"], "plan-082")
        press("sign-out-export")
        XCTAssertTrue(element("export-run").waitForExistence(timeout: 8), "plan-083")
        XCTAssertEqual(state["user"] as? String, erin.id, "plan-083: nobody was signed out")
        XCTAssertEqual(state["failed"] as? Int, 1, "plan-083")
        closeSettings()

        account("lang sv")
        openBoard(w)
        XCTAssertEqual(
            label("read-only-unsynced"),
            "Tavlan är skrivskyddad i gratisplanen, så ändringar du gör här sparas bara på den här enheten. Exportera tavlan för att behålla dem, eller prenumerera på Plus för att synka dem. De försvinner om du loggar ut.",
            "plan-084"
        )
        toLibrary()
        press("account-button")
        press("sign-out")
        XCTAssertEqual(
            [label("sign-out-unsaved"), label("sign-out-export"), label("sign-out-anyway")],
            ["Du har ändringar på den här enheten som inte sparats i ditt konto. Om du loggar ut försvinner de. Exportera först?", "Exportera", "Logga ut ändå"],
            "plan-084"
        )
        dismiss()
        account("lang en")

        Service.subscribe(erin.id)
        account("sync")
        until("plan-085: the edit to reach the server", timeout: 30) {
            if self.serverPatches(erin.session, w) == 1 { return true }
            self.account("billing")
            self.settle(1.5)
            return false
        }
        until("nothing set aside") { self.state["failed"] as? Int == 0 }
        openBoard(w)
        until("plan-086: the notice to go away") { !self.exists("read-only-banner") }
        XCTAssertEqual(strokes.count, 1)
        toLibrary()
        press("account-button")
        press("sign-out")
        XCTAssertTrue(element("sign-out-warning").waitForExistence(timeout: 10), "plan-087")
        XCTAssertFalse(exists("sign-out-unsaved"), "plan-087")
        XCTAssertEqual(label("sign-out-confirm"), "Sign out")
    }

    // ── Sign-out leaves nothing of the account on the device ────────────

    func test_plan_108_plan_109_plan_110_plan_111_plan_112_plan_113_signOutLeavesNothing() {
        Service.setBilling(false)
        let dave = newUser("out")
        launchPlan(dave.session)
        // A cached picture, something of a board on the pasteboard, and stray files and settings.
        account("put-file;stray;copy-board")
        let before = state
        XCTAssertEqual(before["accounts"] as? [String], [dave.id], "plan-108: the account's database")
        XCTAssertEqual(before["putFile"] as? Bool, true, "plan-108: its cached picture")
        XCTAssertEqual(before["clipboardOwn"] as? Bool, true)
        let device = before["device"] as? String ?? ""
        press("account-button")
        press("sign-out")
        press("sign-out-confirm")
        if !element("sign-in-page").waitForExistence(timeout: 15) { snap("sign-out") }
        XCTAssertTrue(element("sign-in-page").exists, "signed out: \(element("account-dump").value as? String ?? "?")")
        let left = state
        XCTAssertEqual((left["accounts"] as? [String]) ?? ["?"], [], "plan-109: the account's database (library, boards, cached pictures, outbox)")
        XCTAssertEqual((left["support"] as? [String]) ?? ["?"], [], "plan-109: Application Support")
        XCTAssertEqual((left["cacheFiles"] as? [String]) ?? ["?"], [], "plan-110: Caches")
        XCTAssertEqual((left["tmp"] as? [String]) ?? ["?"], [], "plan-110: tmp")
        XCTAssertEqual((left["documents"] as? [String]) ?? ["?"], [], "plan-110: Documents")
        let kept = Set(left["defaults"] as? [String] ?? ["?"])
        XCTAssertTrue(kept.isSubset(of: AccountTestCase.keptSettings), "plan-111: settings left: \(kept)")
        XCTAssertEqual(left["session"] as? Bool, false, "plan-111: the session")
        XCTAssertEqual(left["user"] as? String, "", "plan-111")
        XCTAssertEqual(left["clipboardOwn"] as? Bool, false, "plan-111: the pasteboard")

        // The next person on the same iPad.
        let erin = newUser("next")
        app.terminate()
        launchPlan(erin.session, reset: false)
        let next = state
        let other = next["device"] as? String ?? ""
        XCTAssertNotNil(other.range(of: "^[0-9a-f]{16}$", options: .regularExpression), "plan-112: \(other)")
        XCTAssertNotEqual(other, device, "plan-112")
        XCTAssertEqual(next["accounts"] as? [String], [erin.id], "plan-113: in that account's own database")
        let settings = Set(next["defaults"] as? [String] ?? ["?"])
        XCTAssertTrue(settings.isSubset(of: AccountTestCase.keptSettings.union(["altu-draw.session"])), "plan-113: no device id in the settings: \(settings)")
    }

    // ── Change email; delete account, end to end ────────────────────────

    func test_plan_106_plan_107_plan_114_plan_115_plan_117_plan_118_plan_119_plan_120_plan_121_plan_122_plan_123_changeEmailAndDeleteTheAccount() {
        Service.setBilling(false)
        let ann = newUser("gone")
        var boards: [String] = []
        for name in ["One", "Two", "Three", "Four", "Five"] { boards.append(addCanvas(ann.session, name).id) }
        addFile(ann.session, boards[4], PlanTestCase.png)
        launchPlan(ann.session)
        until("the five boards") { self.state["liveCanvases"] as? Int == 5 }

        openSettings()
        let newEmail = "moved-\(UUID().uuidString.prefix(8).lowercased())@e2e.test"
        press("change-email-open")
        typeIn("change-email-field", newEmail)
        press("change-email-submit")
        XCTAssertTrue(element("change-email-code").waitForExistence(timeout: 10), "the code step")
        guard let mail = LocalStack.email(to: newEmail), let code = LocalStack.code(in: mail.subject) ?? LocalStack.code(in: mail.text) else { return XCTFail("plan-106: no email to \(newEmail)") }
        XCTAssertEqual(code.count, 6, "plan-106")
        typeIn("change-email-code", code)
        press("change-email-submit")
        XCTAssertEqual(label("change-email-done"), "Your email address was changed.", "plan-107")
        XCTAssertEqual(Service.call("/auth/v1/admin/users/\(ann.id)").row["email"] as? String, newEmail, "plan-107")
        XCTAssertEqual(label("settings-email"), newEmail, "plan-107")

        XCTAssertEqual(Service.objects(ann.id).count, 1, "plan-114")
        XCTAssertEqual(Service.rest(ann.session, "/rest/v1/library_nodes?select=id").rows.count, 5, "plan-114")
        press("delete-account-open")
        XCTAssertEqual(label("delete-account-title"), "Delete your account?", "plan-115")
        XCTAssertEqual(
            label("delete-text"), "This erases your account and all your notes, images and stickers from our server. It can't be undone. Export first if you want to keep anything.",
            "plan-115"
        )
        XCTAssertFalse(exists("delete-apple-warning"), "plan-115")
        XCTAssertTrue(exists("delete-export-first"), "plan-115")
        let seen = Service.mailIds(newEmail)
        press("delete-send-code")
        XCTAssertTrue(element("delete-code").waitForExistence(timeout: 10), "plan-117: the code step")
        guard let sent = LocalStack.email(to: newEmail, not: seen), let deleteCode = LocalStack.code(in: sent.subject) ?? LocalStack.code(in: sent.text) else {
            return XCTFail("plan-117: no code sent to \(newEmail)")
        }
        XCTAssertEqual(label("delete-code-step"), "To confirm it's you, we sent a 6-digit code to \(newEmail). Enter it to delete your account.", "plan-117")
        XCTAssertFalse(element("delete-confirm").isEnabled, "plan-117: nothing is deleted without the code")
        typeIn("delete-code", deleteCode)
        press("delete-confirm")
        XCTAssertTrue(element("sign-in-page").waitForExistence(timeout: 30), "plan-118")

        XCTAssertEqual(Service.call("/rest/v1/library_nodes?owner_id=eq.\(ann.id)&select=id").rows.count, 0, "plan-119")
        XCTAssertEqual(Service.call("/rest/v1/board_files?owner_id=eq.\(ann.id)&select=hash").rows.count, 0, "plan-119")
        XCTAssertEqual(Service.call("/rest/v1/board_patches?owner_id=eq.\(ann.id)&select=seq").rows.count, 0, "plan-119")
        XCTAssertEqual(Service.objects(ann.id), [], "plan-120")
        XCTAssertEqual(Service.call("/auth/v1/admin/users/\(ann.id)").status, 404, "plan-121")
        let log = Service.call("/rest/v1/account_deletions?user_id=eq.\(ann.id)&select=*").rows
        XCTAssertEqual(log.count, 1, "plan-122")
        XCTAssertEqual(log.first?.keys.sorted(), ["deleted_at", "user_id"], "plan-122")
        let left = state
        XCTAssertEqual(left["user"] as? String, "", "plan-123")
        XCTAssertEqual(left["session"] as? Bool, false, "plan-123")
        XCTAssertEqual((left["accounts"] as? [String]) ?? ["?"], [], "plan-123")
        XCTAssertEqual((left["support"] as? [String]) ?? ["?"], [], "plan-123")
        XCTAssertEqual((left["documents"] as? [String]) ?? ["?"], [], "plan-123")
        XCTAssertEqual((left["cacheFiles"] as? [String]) ?? ["?"], [], "plan-123")
        let kept = Set(left["defaults"] as? [String] ?? ["?"])
        XCTAssertTrue(kept.isSubset(of: AccountTestCase.keptSettings), "plan-123: settings left: \(kept)")
    }
}
