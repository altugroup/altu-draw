// SPDX-License-Identifier: AGPL-3.0-or-later

import XCTest
@testable import CanvasStore

/// The plan's rules as the screens read them (Plan.swift), and the device's
/// read-only rule (Billing.swift): entitlement, lapse, sellers, prices, and
/// the answers of `/api/billing/apple/sync`.
@MainActor
final class PlanTests: XCTestCase {
    private func billing(
        enabled: Bool = true, entitled: Bool = false, source: String? = nil, status: String? = nil, product: String? = nil,
        periodEnd: String? = nil, willRenew: Bool = false, readOnly: [String]? = nil, max: Int? = 3, used: Int = 0
    ) -> BillingState {
        BillingState(
            billing_enabled: enabled, entitled: entitled, limits: .init(max_bytes: nil, max_canvases: max), period_end: periodEnd,
            product_id: product, read_only_canvases: readOnly, frozen_at: readOnly?.isEmpty == false ? "2026-12-02T10:00:00+00:00" : nil,
            source: source, status: status, trial_eligible: source == nil, usage: .init(bytes: 0, canvases: used), will_renew: willRenew
        )
    }

    func testFreeFromTheStart() {
        let view = planView(billing(used: 2), stripeManaged: false)
        XCTAssertFalse(view.subscribed)
        XCTAssertFalse(view.ended)
        XCTAssertEqual(view.name, .free)
        XCTAssertNil(view.seller)
        XCTAssertEqual(view.maxCanvases, 3)
        XCTAssertEqual(view.usedCanvases, 2)
        XCTAssertEqual(paywallOffer(billing(), stripeManaged: false), .purchase)
    }

    func testSubscribedThroughEachSeller() {
        let apple = planView(
            billing(entitled: true, source: "apple", status: "active", product: "se.altu.draw.plus.yearly", periodEnd: "2027-12-02T10:00:00+00:00", willRenew: true),
            stripeManaged: true
        )
        XCTAssertTrue(apple.subscribed)
        XCTAssertEqual(apple.seller, .apple)
        XCTAssertEqual(apple.name, .yearly)
        XCTAssertTrue(apple.willRenew)
        XCTAssertEqual(apple.periodEnd, Date(timeIntervalSince1970: 1_827_741_600))

        let stripe = billing(entitled: true, source: "stripe", status: "active", product: "se.altu.draw.plus.monthly")
        XCTAssertEqual(planView(stripe, stripeManaged: false).seller, .altu)
        XCTAssertEqual(planView(stripe, stripeManaged: true).seller, .link)
        XCTAssertEqual(planView(stripe, stripeManaged: true).name, .monthly)

        let manual = planView(billing(entitled: true, source: "manual", status: "active", product: "se.altu.draw.plus.yearly"), stripeManaged: false)
        XCTAssertEqual(manual.seller, .manual)
        XCTAssertEqual(manual.name, .manual)
    }

    func testAnAccountThatHasPlusIsNeverOfferedAPurchase() {
        XCTAssertEqual(paywallOffer(billing(entitled: true, source: "stripe", status: "active"), stripeManaged: false), .subscribed(.altu))
        XCTAssertEqual(paywallOffer(billing(entitled: true, source: "stripe", status: "active"), stripeManaged: true), .subscribed(.link))
        XCTAssertEqual(paywallOffer(billing(entitled: true, source: "apple", status: "grace"), stripeManaged: false), .subscribed(.apple))
        // In payment retry there is no access, but the subscription still runs: fix the payment, do not buy twice.
        XCTAssertEqual(paywallOffer(billing(entitled: false, source: "stripe", status: "billing_retry"), stripeManaged: false), .subscribed(.altu))
        XCTAssertEqual(paywallOffer(billing(entitled: true, source: "manual", status: "active"), stripeManaged: false), .subscribed(.manual))
        // Billing off (a self-hosted server): nothing about buying, whatever else the state says.
        XCTAssertEqual(paywallOffer(billing(enabled: false, entitled: true), stripeManaged: false), .none)
        XCTAssertEqual(paywallOffer(nil, stripeManaged: false), .none)
    }

    func testLapsed() {
        for status in ["expired", "revoked"] {
            let state = billing(source: "apple", status: status, product: "se.altu.draw.plus.yearly", periodEnd: "2026-11-01T00:00:00+00:00", used: 5)
            let view = planView(state, stripeManaged: false)
            XCTAssertFalse(view.subscribed, status)
            XCTAssertTrue(view.ended, status)
            XCTAssertEqual(view.name, .free, status)
            XCTAssertEqual(paywallOffer(state, stripeManaged: false), .purchase, status)
            XCTAssertFalse(appleSubscriptionRunning(state), status)
        }
    }

    func testTheDeleteWarningForARunningAppStoreSubscription() {
        for status in ["active", "grace", "billing_retry"] {
            XCTAssertTrue(appleSubscriptionRunning(billing(source: "apple", status: status)), status)
            XCTAssertFalse(appleSubscriptionRunning(billing(source: "stripe", status: status)), status)
        }
        XCTAssertFalse(appleSubscriptionRunning(nil))
        XCTAssertFalse(appleSubscriptionRunning(billing()))
    }

    func testReadOnlyOnTheDeviceFollowsTheServersList() async throws {
        let remote = FakeRemote()
        let store = BillingStore(db: DbQueue(MemoryDb()), remote: remote) { _, _ in }
        XCTAssertFalse(store.isReadOnly("a"), "nothing is known yet")
        XCTAssertTrue(store.canAddCanvases(99))

        // Lapsed with five boards: the server froze three, two are read-only.
        remote.billing = billing(source: "apple", status: "expired", readOnly: ["a", "b"], used: 5)
        try await store.refresh()
        XCTAssertTrue(store.limited)
        XCTAssertTrue(store.isReadOnly("a"))
        XCTAssertTrue(store.isReadOnly("b"))
        XCTAssertFalse(store.isReadOnly("c"))
        XCTAssertFalse(store.canAddCanvases(5), "over the limit nothing is added")
        XCTAssertFalse(store.canAddCanvases(3))
        XCTAssertTrue(store.canAddCanvases(2))

        // Subscribed again: nothing is read-only, even if a stale list said so.
        remote.billing = billing(entitled: true, source: "apple", status: "active", readOnly: ["a"], used: 5)
        try await store.refresh()
        XCTAssertFalse(store.limited)
        XCTAssertFalse(store.isReadOnly("a"))
        XCTAssertTrue(store.canAddCanvases(5))

        // Billing off: everything unlocked.
        remote.billing = billing(enabled: false, readOnly: ["a"], used: 9)
        try await store.refresh()
        XCTAssertFalse(store.enabled)
        XCTAssertFalse(store.isReadOnly("a"))
        XCTAssertTrue(store.canAddCanvases(9))
    }

    func testTheReadOnlyListIsKnownOffline() async throws {
        let db = DbQueue(MemoryDb())
        let remote = FakeRemote()
        remote.billing = billing(source: "stripe", status: "expired", readOnly: ["a"], used: 4)
        let first = BillingStore(db: db, remote: remote) { _, _ in }
        try await first.refresh()
        // The next launch, with no network: the device's copy answers.
        let second = BillingStore(db: db, remote: remote) { _, _ in }
        await second.load()
        XCTAssertTrue(second.isReadOnly("a"))
        XCTAssertFalse(second.canAddCanvases(4))
    }

    func testPrices() {
        let yearly = StorePrice(amount: 349, currencyCode: "SEK", display: "349,00 kr")
        let monthly = StorePrice(amount: 49, currencyCode: "SEK", display: "SEK 49.00")
        XCTAssertEqual(priceText(yearly), "349 kr")
        XCTAssertEqual(priceText(monthly), "49 kr")
        XCTAssertEqual(perMonthText(yearly), "29 kr")
        // Another storefront: the App Store's own formatting, never a converted guess.
        let dollars = StorePrice(amount: Decimal(string: "34.99")!, currencyCode: "USD", display: "$34.99")
        XCTAssertEqual(priceText(dollars), "$34.99")
        XCTAssertEqual(perMonthText(dollars), "$2.92")
        XCTAssertEqual(priceText(StorePrice(amount: Decimal(string: "349.50")!, currencyCode: "SEK", display: "349,50 kr")), "349,50 kr")
    }

    func testWhatTheSyncRouteSaid() {
        XCTAssertEqual(appleSyncOutcome(ApiResult(error: nil, json: ["entitled": true, "status": "active"], status: 200)), .linked(entitled: true))
        XCTAssertEqual(appleSyncOutcome(ApiResult(error: nil, json: ["entitled": false, "status": "expired"], status: 200)), .linked(entitled: false))
        XCTAssertEqual(appleSyncOutcome(ApiResult(error: "belongs_to_another_account", status: 409)), .anotherAccount)
        XCTAssertEqual(appleSyncOutcome(ApiResult(error: "invalid_transaction", status: 400)), .rejected)
        XCTAssertEqual(appleSyncOutcome(ApiResult(error: "not_a_subscription", status: 400)), .rejected)
        XCTAssertEqual(appleSyncOutcome(ApiResult(error: "unauthorized", status: 401)), .signInAgain)
        XCTAssertEqual(appleSyncOutcome(ApiResult(error: "not_configured", status: 404)), .notConfigured)
        XCTAssertEqual(appleSyncOutcome(ApiResult(error: "verification_unavailable", status: 503)), .retryLater)
        XCTAssertEqual(appleSyncOutcome(ApiResult(error: "sync_failed", status: 500)), .retryLater)
        XCTAssertEqual(appleSyncOutcome(ApiResult(error: "offline", status: 0)), .retryLater)
    }

    func testTimestamps() {
        XCTAssertEqual(parseTimestamp("2027-01-01T00:00:00+00:00"), Date(timeIntervalSince1970: 1_798_761_600))
        XCTAssertEqual(parseTimestamp("2027-01-01T01:00:00.123456+01:00")?.timeIntervalSince1970 ?? 0, 1_798_761_600.123, accuracy: 0.001)
        XCTAssertNil(parseTimestamp("soon"))
    }

    func testVatLineOnlyInEuAndEeaStorefronts() {
        for code in ["SWE", "DEU", "FRA", "NOR", "ISL", "LIE", "swe"] { XCTAssertTrue(pricesIncludeVat(storefront: code), code) }
        for code in ["USA", "GBR", "CHE", "CAN", "JPN", "SE", ""] { XCTAssertFalse(pricesIncludeVat(storefront: code), code) }
        XCTAssertFalse(pricesIncludeVat(storefront: nil), "an unknown storefront claims nothing")
    }
}
