// SPDX-License-Identifier: AGPL-3.0-or-later

#if DEBUG
import CanvasStore
import Foundation

/// The App Store of the UI tests. Debug only, and only when the test asks
/// for it: launch environment `UITEST_STOREKIT` is the path of the StoreKit
/// configuration (ios/StoreKit/AltuDrawPlus.storekit), `UITEST_STOREKIT_STATE`
/// a file that holds what this "Apple Account" has bought, so it outlives a
/// sign-out and a relaunch as the real one does.
///
/// Why not StoreKit's own test session: under `xcodebuild` the simulator's
/// storekitd refuses `SKTestSession` for this app ("not installed for
/// development"), from the UI-test runner and from the app alike, and
/// without it the simulator asks the real App Store. So the tests replace
/// StoreKit and nothing else: the prices and the trial come from the same
/// configuration file, and a purchase is a transaction in the form StoreKit
/// testing in Xcode gives it — environment "Xcode", not signed — which the
/// local web server verifies and records exactly as it does a real one
/// (`APPLE_ENVIRONMENT=Xcode`, refused by a production build). StoreKit
/// itself is checked on a device (ios/REAL-DEVICE-CHECKLIST.md).
///
/// The storefront is Sweden unless `UITEST_STOREKIT_COUNTRY` names another
/// (ISO 3166-1 alpha-3).
///
/// The account bridge drives it: `store mode normal|pending|cancel|fail|offline`
/// says how the next purchase goes, `store approve` lets a pending one
/// through (it arrives as an update), `store clear` forgets everything.
@MainActor
final class TestStorefront: Storefront {
    static private(set) var current: TestStorefront?

    static func asked() -> TestStorefront? {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["UITEST_STOREKIT"], !path.isEmpty else { return nil }
        let made = TestStorefront(configuration: URL(fileURLWithPath: path), state: environment["UITEST_STOREKIT_STATE"].map { URL(fileURLWithPath: $0) })
        current = made
        return made
    }

    private struct Bought: Codable {
        var account: String
        var expires: Double
        var id: String
        var offer: Bool
        var original: String
        var product: String
        var purchased: Double
    }

    private struct Saved: Codable {
        var bought: [Bought] = []
        var next = 1
    }

    private struct Product {
        var price: Decimal
        var months: Int
        var trialDays: Int?
    }

    enum Mode: String { case normal, pending, cancel, fail, offline }

    var mode = Mode.normal
    /// How often Apple's list of subscriptions was asked for.
    private(set) var managed = 0
    private var products: [String: Product] = [:]
    private let file: URL?
    private var saved = Saved()
    private var waiting: (plan: PurchaseStore.Plan, account: UUID)?
    private var listeners: [AsyncStream<SignedPurchase>.Continuation] = []

    private init(configuration: URL, state: URL?) {
        file = state
        if let state, let data = try? Data(contentsOf: state), let read = try? JSONDecoder().decode(Saved.self, from: data) { saved = read }
        guard let data = try? Data(contentsOf: configuration), let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        for group in root["subscriptionGroups"] as? [[String: Any]] ?? [] {
            for row in group["subscriptions"] as? [[String: Any]] ?? [] {
                guard let id = row["productID"] as? String, let price = Decimal(string: row["displayPrice"] as? String ?? "") else { continue }
                let offer = row["introductoryOffer"] as? [String: Any]
                products[id] = Product(
                    price: price, months: row["recurringSubscriptionPeriod"] as? String == "P1Y" ? 12 : 1,
                    trialDays: offer?["paymentMode"] as? String == "free" ? TestStorefront.days(offer?["subscriptionPeriod"] as? String ?? "") : nil
                )
            }
        }
    }

    /// "P1W" → 7.
    private static func days(_ period: String) -> Int? {
        guard period.hasPrefix("P"), let unit = period.last, let count = Int(period.dropFirst().dropLast()) else { return nil }
        switch unit {
        case "D": return count
        case "W": return count * 7
        case "M": return count * 30
        case "Y": return count * 365
        default: return nil
        }
    }

    private func save() {
        guard let file, let data = try? JSONEncoder().encode(saved) else { return }
        try? data.write(to: file)
    }

    var transactions: Int { saved.bought.count }

    func clear() {
        saved = Saved()
        waiting = nil
        save()
    }

    // ── Storefront ──────────────────────────────────────────────────────

    func offers() async throws -> [PurchaseStore.Plan: StoreOffer] {
        if mode == .offline { throw StorefrontError.network }
        var out: [PurchaseStore.Plan: StoreOffer] = [:]
        for plan in [PurchaseStore.Plan.yearly, .monthly] {
            guard let product = products[plan.productId] else { continue }
            // A Swedish storefront, as the configuration says: "349,00 kr".
            let display = "\(product.price),00 kr"
            out[plan] = StoreOffer(price: StorePrice(amount: product.price, currencyCode: "SEK", display: display), trialDays: product.trialDays)
        }
        return out
    }

    /// One free trial per Apple Account and subscription group.
    func trialEligible() async -> Bool { saved.bought.isEmpty }

    /// Sweden, as the web's prices are; `UITEST_STOREKIT_COUNTRY` names another storefront.
    func country() async -> String? { ProcessInfo.processInfo.environment["UITEST_STOREKIT_COUNTRY"] ?? "SWE" }

    func buy(_ plan: PurchaseStore.Plan, account: UUID) async throws -> BuyResult {
        switch mode {
        case .offline: throw StorefrontError.network
        case .fail: throw StorefrontError.other
        case .cancel: return .cancelled
        case .pending:
            waiting = (plan, account)
            return .pending
        case .normal: return .bought(signed(record(plan, account)))
        }
    }

    private func record(_ plan: PurchaseStore.Plan, _ account: UUID) -> Bought {
        let product = products[plan.productId]
        let now = Date().timeIntervalSince1970 * 1000
        let trial = saved.bought.isEmpty ? product?.trialDays : nil
        let length = trial.map { Double($0) * 86400e3 } ?? Double(product?.months ?? 1) * 30 * 86400e3
        let id = "\(saved.next)"
        saved.next += 1
        // One subscription per group: a second purchase continues the first.
        let original = saved.bought.first?.original ?? id
        let bought = Bought(
            account: account.uuidString.lowercased(), expires: now + length, id: id, offer: trial != nil, original: original, product: plan.productId, purchased: now
        )
        saved.bought.append(bought)
        save()
        return bought
    }

    private static func part(_ value: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])) ?? Data()
        return data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    private func signed(_ bought: Bought) -> SignedPurchase {
        let now = Date().timeIntervalSince1970 * 1000
        let header = TestStorefront.part(["alg": "ES256", "kid": "Apple_Xcode_Key", "typ": "JWT"])
        var transaction: [String: Any] = [
            "appAccountToken": bought.account, "bundleId": Bundle.main.bundleIdentifier ?? "", "currency": "SEK", "deviceVerification": "", "deviceVerificationNonce": UUID().uuidString.lowercased(),
            "environment": "Xcode", "expiresDate": bought.expires, "inAppOwnershipType": "PURCHASED", "isUpgraded": false, "originalPurchaseDate": bought.purchased,
            "originalTransactionId": bought.original, "productId": bought.product, "purchaseDate": bought.purchased, "quantity": 1, "signedDate": now,
            "storefront": "SWE", "storefrontId": "143456", "subscriptionGroupIdentifier": "22653054", "transactionId": bought.id,
            "transactionReason": "PURCHASE", "type": "Auto-Renewable Subscription",
        ]
        if bought.offer {
            transaction["offerType"] = 1
            transaction["offerDiscountType"] = "FREE_TRIAL"
        }
        let renewal: [String: Any] = [
            "autoRenewProductId": bought.product, "autoRenewStatus": 1, "environment": "Xcode", "originalTransactionId": bought.original, "productId": bought.product,
            "recentSubscriptionStartDate": bought.purchased, "renewalDate": bought.expires, "signedDate": now,
        ]
        let signature = TestStorefront.part(["test": true])
        return SignedPurchase(
            id: bought.id, transaction: "\(header).\(TestStorefront.part(transaction)).\(signature)", renewal: "\(header).\(TestStorefront.part(renewal)).\(signature)",
            subscription: true, finish: {}
        )
    }

    func entitlements() async -> [SignedPurchase] {
        let now = Date().timeIntervalSince1970 * 1000
        // The newest transaction of the subscription, while it runs.
        return saved.bought.last.map { $0.expires > now ? [signed($0)] : [] } ?? []
    }

    func updates() -> AsyncStream<SignedPurchase> {
        AsyncStream { continuation in listeners.append(continuation) }
    }

    func refresh() async throws {
        if mode == .offline { throw StorefrontError.network }
    }

    func manage() async {
        managed += 1
    }

    /// The pending purchase is approved: it arrives as an update, as StoreKit sends it.
    func approve() {
        guard let waiting else { return }
        self.waiting = nil
        let purchase = signed(record(waiting.plan, waiting.account))
        for listener in listeners { listener.yield(purchase) }
    }
}
#endif
