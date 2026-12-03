// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasStore
import XCTest

/// Buying Plus on the iPad, end to end against the local stack: the paywall,
/// a purchase, the web server's route that verifies it and writes the
/// account's subscription (`/api/billing/apple/sync`), and the plan the app
/// then reads from the server (`get_billing_state`) — the server decides,
/// never the device.
///
/// The App Store is the tests' own (Canvas/Debug/TestStorefront.swift): its
/// transactions have the form StoreKit testing in Xcode gives them, and the
/// web server on :3011 must accept that environment
/// (`APPLE_BUNDLE_ID=se.altu.draw APPLE_ENVIRONMENT=Xcode node web/e2e/server.mjs`).
/// StoreKit itself, Apple's signature and Apple's notifications are checked
/// with a sandbox account on a device (ios/REAL-DEVICE-CHECKLIST.md).
@MainActor
final class PurchaseTests: PlanTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        var probe = URLRequest(url: Service.web.appendingPathComponent("api/billing/apple/sync"))
        probe.httpMethod = "POST"
        probe.setValue("application/json", forHTTPHeaderField: "Content-Type")
        probe.httpBody = Data("{}".utf8)
        let status = Service.send(probe, timeout: 30).status
        try XCTSkipIf(status != 401, "the web server at \(Service.web) does not take App Store purchases (\(status)): start it as ios/e2e-plan.mjs says")
    }

    private var store: Row { state["store"] as? Row ?? [:] }

    private func subscription(_ user: String) -> Row {
        Service.call("/rest/v1/subscriptions?user_id=eq.\(user)&select=*").rows.first ?? [:]
    }

    /// A new account at the free plan's limit, with the paywall open on the App Store's prices.
    private func atThePaywall(_ name: String) -> (session: StoredSession, id: String, email: String) {
        Service.setBilling(true)
        let user = newUser(name)
        for board in ["One", "Two", "Three"] { addCanvas(user.session, board) }
        launchPlan(user.session)
        XCTAssertEqual(state["webBase"] as? String, Service.web.absoluteString, "the app's web server is the tests'")
        until("the plan") { self.billing["enabled"] as? Bool == true && self.state["liveCanvases"] as? Int == 3 }
        press("new-board")
        paywallOpen()
        pricesShown()
        return user
    }

    func test_purchase_theYearlyTrialUnlocksTheAccount() {
        let user = atThePaywall("buy")
        XCTAssertEqual(label("paywall-buy"), "Start 7-day free trial – then 349 kr/year")
        press("paywall-buy")
        until("the paywall to close on Plus", timeout: 30) { !self.exists("paywall") }
        // What the server says, which is what the app goes by.
        XCTAssertEqual(billing["entitled"] as? Bool, true)
        XCTAssertEqual(billing["source"] as? String, "apple")
        XCTAssertEqual(billing["product"] as? String, "se.altu.draw.plus.yearly")
        XCTAssertEqual(billing["status"] as? String, "active")
        let row = subscription(user.id)
        XCTAssertEqual(row["source"] as? String, "apple")
        XCTAssertEqual(row["product_id"] as? String, "se.altu.draw.plus.yearly")
        XCTAssertEqual(row["will_renew"] as? Bool, true)
        XCTAssertEqual(row["environment"] as? String, "xcode", "\(row)")
        // The trial: the period ends a week from now.
        let end = (row["current_period_end"] as? String).flatMap(parseTimestamp) ?? .distantPast
        XCTAssertEqual(end.timeIntervalSinceNow, 7 * 86400, accuracy: 600)

        // A fourth board now.
        press("new-board")
        XCTAssertTrue(canvas.waitForExistence(timeout: 15), "a fourth board opens")
        appSent()
        XCTAssertFalse(exists("paywall"))
        toLibrary()
        openSettings()
        XCTAssertEqual(label("plan-name"), "Altu Draw Plus, yearly")
        XCTAssertEqual(label("plan-seller"), "Apple")
        XCTAssertEqual(label("plan-date-label"), "Renews")
        XCTAssertTrue(exists("manage-subscription"))
        XCTAssertFalse(exists("upgrade"), "no purchase is offered to a subscriber")
        closeSettings()

        // After a relaunch the plan is still the server's.
        app.terminate()
        launchPlan(user.session, reset: false)
        until("Plus after a relaunch") { self.billing["entitled"] as? Bool == true }
        // The trial was used: the paywall would not offer it again (asked for as a limit would).
        account("plan-notice")
        paywallOpen()
        XCTAssertEqual(label("paywall-subscribed"), "You already have Altu Draw Plus.")
        XCTAssertFalse(exists("paywall-buy"))
        XCTAssertTrue(exists("paywall-manage"))
        closePaywall()
    }

    func test_purchase_theMonthlyPlanWaitsForApprovalAndArrivesLater() {
        let user = atThePaywall("ask")
        account("store mode pending")
        press("plan-monthly")
        until("the monthly plan") { self.value("plan-monthly") == "selected" }
        press("paywall-buy")
        XCTAssertEqual(label("paywall-error"), "The purchase is waiting for approval. Plus is unlocked when it goes through.")
        XCTAssertEqual(billing["entitled"] as? Bool, false)
        XCTAssertEqual(subscription(user.id).count, 0, "nothing reached the server")
        closePaywall()
        // Approved later: StoreKit delivers it as an update, with nobody at the paywall.
        account("store approve")
        until("Plus once the purchase is approved", timeout: 30) { self.billing["entitled"] as? Bool == true }
        XCTAssertEqual(billing["product"] as? String, "se.altu.draw.plus.monthly")
        XCTAssertEqual(subscription(user.id)["product_id"] as? String, "se.altu.draw.plus.monthly")
    }

    func test_purchase_cancelledOrFailedChangesNothing() {
        let user = atThePaywall("stop")
        account("store mode cancel")
        press("paywall-buy")
        settle(1.5)
        XCTAssertTrue(exists("paywall"), "cancelling leaves the paywall as it was")
        XCTAssertFalse(exists("paywall-error"), "cancelling is not an error")
        account("store mode fail")
        press("paywall-buy")
        XCTAssertEqual(label("paywall-error"), "The purchase could not be completed. You have not been charged.")
        account("store mode offline")
        press("paywall-buy")
        until("the offline message") { self.label("paywall-error") == "No connection. This needs the internet." }
        XCTAssertEqual(billing["entitled"] as? Bool, false)
        XCTAssertEqual(subscription(user.id).count, 0)
        XCTAssertEqual(store["transactions"] as? Int, 0)
        closePaywall()
    }

    func test_purchase_theServerIsUnreachableAndThePurchaseIsLinkedLater() {
        let user = atThePaywall("late")
        // The App Store answers, the web server does not.
        account("offline on")
        press("paywall-buy")
        XCTAssertEqual(
            label("paywall-error"), "The purchase went through, but we couldn't reach the server to unlock Plus. It is unlocked as soon as the connection is back."
        )
        XCTAssertEqual(store["transactions"] as? Int, 1)
        XCTAssertEqual(subscription(user.id).count, 0)
        closePaywall()
        // Back in front with a connection: the purchase is handed over without anyone asking.
        account("offline off;sync")
        until("Plus once the server is reached", timeout: 30) { self.billing["entitled"] as? Bool == true }
        XCTAssertEqual(subscription(user.id)["source"] as? String, "apple")
    }

    func test_purchase_restore() {
        // Nothing bought: Restore says so.
        let first = atThePaywall("own")
        XCTAssertEqual(label("paywall-restore"), "Restore purchases")
        press("paywall-restore")
        XCTAssertEqual(label("paywall-error"), "No Altu Draw Plus purchase was found for this Apple Account.")
        // Bought by this account.
        press("paywall-buy")
        until("the paywall to close on Plus", timeout: 30) { !self.exists("paywall") }
        XCTAssertEqual(billing["entitled"] as? Bool, true)

        // Another Altu Draw account on the same iPad, the same Apple Account:
        // the subscription stays with the account that bought it.
        press("account-button")
        press("sign-out")
        press("sign-out-confirm")
        XCTAssertTrue(element("sign-in-page").waitForExistence(timeout: 15))
        app.terminate()
        let second = newUser("other")
        for board in ["One", "Two", "Three"] { addCanvas(second.session, board) }
        launchPlan(second.session, reset: false)
        until("the plan") { self.billing["enabled"] as? Bool == true && self.state["liveCanvases"] as? Int == 3 }
        XCTAssertEqual(store["transactions"] as? Int, 1, "the Apple Account still has its purchase")
        settle(2)
        XCTAssertEqual(billing["entitled"] as? Bool, false, "the purchase does not follow the device")
        press("new-board")
        paywallOpen()
        pricesShown()
        // The Apple Account has had its trial.
        XCTAssertEqual(label("paywall-buy"), "Subscribe – 349 kr/year")
        XCTAssertFalse(exists("plan-yearly-note"))
        press("paywall-restore")
        XCTAssertEqual(label("paywall-error"), "This Apple Account's subscription belongs to another Altu Draw account. Sign in to that account to use it.")
        XCTAssertEqual(billing["entitled"] as? Bool, false)
        XCTAssertEqual(subscription(second.id).count, 0)
        XCTAssertEqual(subscription(first.id)["user_id"] as? String, first.id)
        closePaywall()

        // The buyer signs in again on a wiped device: Plus is there, from the server.
        press("account-button")
        press("sign-out")
        press("sign-out-confirm")
        XCTAssertTrue(element("sign-in-page").waitForExistence(timeout: 15))
        app.terminate()
        guard let again = now(60, { try await AccountTestCase.session(first.email) }) else { return XCTFail("could not sign in again") }
        launchPlan(again, reset: false)
        until("Plus for the account that bought it") { self.billing["entitled"] as? Bool == true }
    }

    func test_purchase_outsideTheEuTheVatLineIsLeftOut() {
        environment["UITEST_STOREKIT_COUNTRY"] = "USA"
        _ = atThePaywall("usa")
        pricesShown()
        until("the storefront to be known") { self.label("paywall-under-button") == "Renews automatically until you cancel. Cancel anytime in Settings → Subscription." }
    }

    func test_purchase_withBillingOffNothingIsSoldOrHandedOver() {
        let user = atThePaywall("off")
        press("paywall-buy")
        until("the paywall to close on Plus", timeout: 30) { !self.exists("paywall") }
        Service.unsubscribe(user.id)
        Service.setBilling(false)
        app.terminate()
        launchPlan(user.session, reset: false)
        until("the plan") { self.billing["enabled"] as? Bool == false }
        settle(2.5)
        // A self-hosted server: the device's purchase is not sent anywhere, and nothing is for sale.
        XCTAssertEqual(subscription(user.id).count, 0)
        account("plan-notice")
        settle(0.6)
        XCTAssertFalse(exists("paywall"))
        press("new-board")
        XCTAssertTrue(canvas.waitForExistence(timeout: 15), "nothing is limited")
    }
}
