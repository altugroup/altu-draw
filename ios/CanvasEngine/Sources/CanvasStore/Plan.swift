// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

// What the account's plan means for the screens: Settings → Subscription,
// the paywall and the delete-account warning. Pure functions of the server's
// `get_billing_state` (docs/billing-contract.md) — the server is the source
// of truth for the entitlement, never the device's own StoreKit state. The
// rules are the ones of web/src/app/_components/settings/Settings.tsx and
// Paywall.tsx, so both apps say the same about the same account.

/// Who sold the subscription, which decides where managing and withdrawing
/// happen (checklist B1).
public enum PlanSeller: String, Sendable {
    /// The App Store.
    case apple
    /// Link (Stripe Managed Payments), on the web.
    case link
    /// The operator, through plain Stripe, on the web.
    case altu
    /// Granted by the service.
    case manual
}

public enum PlanName: String, Sendable {
    case free, monthly, yearly, manual
}

/// What Settings → Subscription shows.
public struct PlanView: Equatable, Sendable {
    /// A subscription the account has now (active, in its grace period, or
    /// in payment retry), or is otherwise entitled by.
    public var subscribed: Bool
    /// The account had a subscription and it is over (the free plan again).
    public var ended: Bool
    public var name: PlanName
    public var seller: PlanSeller?
    public var periodEnd: Date?
    public var willRenew: Bool
    public var status: String?
    public var maxCanvases: Int?
    public var usedCanvases: Int
}

private func isCurrent(_ status: String?) -> Bool {
    status == "active" || status == "grace" || status == "billing_retry"
}

public func planName(_ billing: BillingState) -> PlanName {
    if billing.source == "manual" { return .manual }
    let product = (billing.product_id ?? "").lowercased()
    if product.contains("year") { return .yearly }
    if product.contains("month") { return .monthly }
    return .manual
}

/// `stripeManaged`: whether the web sells through Stripe Managed Payments
/// (Link is the seller) or the operator sells directly.
public func planView(_ billing: BillingState, stripeManaged: Bool) -> PlanView {
    let source = billing.source
    if source == nil || (!isCurrent(billing.status) && !billing.entitled) {
        return PlanView(
            subscribed: false, ended: source != nil, name: .free, seller: nil, periodEnd: nil, willRenew: false, status: billing.status,
            maxCanvases: billing.limits.max_canvases, usedCanvases: billing.usage.canvases
        )
    }
    let seller: PlanSeller = source == "apple" ? .apple : source == "manual" ? .manual : stripeManaged ? .link : .altu
    return PlanView(
        subscribed: true, ended: false, name: planName(billing), seller: seller, periodEnd: billing.period_end.flatMap(parseTimestamp),
        willRenew: billing.will_renew, status: billing.status, maxCanvases: billing.limits.max_canvases, usedCanvases: billing.usage.canvases
    )
}

/// The account has an App Store subscription that keeps billing after the
/// account is deleted (checklist H4): the delete dialog warns first.
public func appleSubscriptionRunning(_ billing: BillingState?) -> Bool {
    guard let billing else { return false }
    return billing.source == "apple" && isCurrent(billing.status)
}

/// What the paywall offers.
public enum PaywallOffer: Equatable, Sendable {
    /// Nothing about buying exists (billing is off: a self-hosted server).
    case none
    /// The App Store purchase.
    case purchase
    /// The account already has Plus; `seller` says where it is managed.
    case subscribed(PlanSeller)
}

/// Whether the App Store's prices in a storefront include VAT, so that the
/// paywall may say "Price incl. VAT.": the EU and the EEA, where a consumer
/// price is the price with VAT. `storefront` is the App Store's country code
/// (ISO 3166-1 alpha-3, as StoreKit gives it). Elsewhere — and when the
/// storefront is not known — nothing is claimed.
public func pricesIncludeVat(storefront: String?) -> Bool {
    guard let storefront else { return false }
    return vatStorefronts.contains(storefront.uppercased())
}

private let vatStorefronts: Set<String> = [
    // EU
    "AUT", "BEL", "BGR", "HRV", "CYP", "CZE", "DNK", "EST", "FIN", "FRA", "DEU", "GRC", "HUN", "IRL", "ITA", "LVA", "LTU", "LUX", "MLT", "NLD",
    "POL", "PRT", "ROU", "SVK", "SVN", "ESP", "SWE",
    // EEA
    "ISL", "LIE", "NOR",
]

/// The iPad sells through the App Store only. An account that already has
/// Plus — from the App Store, from the web, or granted — is shown that, and
/// never a second purchase (the App Store would charge beside a running web
/// subscription).
public func paywallOffer(_ billing: BillingState?, stripeManaged: Bool) -> PaywallOffer {
    guard let billing, billing.billing_enabled else { return .none }
    let view = planView(billing, stripeManaged: stripeManaged)
    if view.subscribed, let seller = view.seller { return .subscribed(seller) }
    return .purchase
}

/// A `timestamptz` as PostgREST writes it (ISO 8601 with an offset, with or
/// without fractional seconds).
public func parseTimestamp(_ text: String) -> Date? {
    let precise = ISO8601DateFormatter()
    precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = precise.date(from: text) { return date }
    let plain = ISO8601DateFormatter()
    plain.formatOptions = [.withInternetDateTime]
    return plain.date(from: text)
}

// ── Prices ──────────────────────────────────────────────────────────────

/// A price as the App Store states it for the customer's storefront.
public struct StorePrice: Equatable, Sendable {
    public var amount: Decimal
    public var currencyCode: String
    /// The App Store's own formatting (`Product.displayPrice`).
    public var display: String

    public init(amount: Decimal, currencyCode: String, display: String) {
        self.amount = amount
        self.currencyCode = currencyCode
        self.display = display
    }
}

private func isWhole(_ amount: Decimal) -> Bool {
    var value = amount
    var rounded = Decimal()
    NSDecimalRound(&rounded, &value, 0, .plain)
    return rounded == amount
}

/// The price in the sentence's own words. Swedish kronor in whole kronor are
/// written as the web writes them ("349 kr"), in both languages; any other
/// amount or currency as the App Store formats it for the storefront.
public func priceText(_ price: StorePrice) -> String {
    if price.currencyCode == "SEK", isWhole(price.amount) { return "\(NSDecimalNumber(decimal: price.amount).intValue) kr" }
    return price.display
}

/// A yearly price per month, for "about … /month": rounded to whole kronor,
/// or to the currency's usual decimals elsewhere.
public func perMonthText(_ yearly: StorePrice, locale: Locale = Locale(identifier: "en_US")) -> String {
    var twelfth = yearly.amount / 12
    if yearly.currencyCode == "SEK" {
        var rounded = Decimal()
        NSDecimalRound(&rounded, &twelfth, 0, .plain)
        return "\(NSDecimalNumber(decimal: rounded).intValue) kr"
    }
    let formatter = NumberFormatter()
    formatter.numberStyle = .currency
    formatter.currencyCode = yearly.currencyCode
    formatter.locale = locale
    return formatter.string(from: NSDecimalNumber(decimal: twelfth)) ?? yearly.display
}

// ── Linking an App Store purchase ───────────────────────────────────────

/// What `/api/billing/apple/sync` said (docs/BILLING.md), as what the app does next.
public enum AppleSyncOutcome: Equatable, Sendable {
    /// Linked to this account; `entitled` is the server's answer.
    case linked(entitled: Bool)
    /// The purchase belongs to another Altu Draw account (409). Nothing changed.
    case anotherAccount
    /// The server could not be reached or could not check now: try again later.
    case retryLater
    /// No valid session: sign in again.
    case signInAgain
    /// The server has no Apple billing (a self-hosted copy, or no server address in the build).
    case notConfigured
    /// The server will never accept this transaction (400): do not retry.
    case rejected
}

public func appleSyncOutcome(_ result: ApiResult) -> AppleSyncOutcome {
    if result.error == nil { return .linked(entitled: result.json["entitled"] as? Bool ?? false) }
    switch (result.status, result.error) {
    case (409, _): return .anotherAccount
    case (401, _): return .signInAgain
    case (404, _): return .notConfigured
    case (400, _): return .rejected
    default: return .retryLater
    }
}
