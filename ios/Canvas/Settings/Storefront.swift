// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasStore
import Foundation
import StoreKit
import UIKit

/// One plan as the store offers it: the price, and the free trial's length
/// when the plan has one.
struct StoreOffer: Equatable {
    var price: StorePrice
    var trialDays: Int?
}

/// One transaction, as the store signed it: what the web server is handed
/// (`/api/billing/apple/sync`) and verifies itself.
struct SignedPurchase {
    var id: String
    var transaction: String
    var renewal: String?
    /// An auto-renewable subscription (nothing else is handed to the server).
    var subscription: Bool
    var finish: () async -> Void
}

enum BuyResult {
    case bought(SignedPurchase)
    /// Waiting for an approval (Ask to Buy, a bank's check).
    case pending
    case cancelled
}

enum StorefrontError: Error {
    case cancelled, network, other
}

/// What `PurchaseStore` needs of the App Store. The app's is `AppStorefront`
/// (StoreKit 2); Debug builds have a second one for the UI tests
/// (Canvas/Debug/TestStorefront.swift).
@MainActor
protocol Storefront {
    func offers() async throws -> [PurchaseStore.Plan: StoreOffer]
    /// Whether this Apple Account still gets the yearly plan's free trial.
    func trialEligible() async -> Bool
    /// The App Store's country for this Apple Account (ISO 3166-1 alpha-3), when known.
    func country() async -> String?
    func buy(_ plan: PurchaseStore.Plan, account: UUID) async throws -> BuyResult
    /// Everything this Apple Account is entitled to now.
    func entitlements() async -> [SignedPurchase]
    /// Transactions that arrive on their own: a renewal, a purchase approved
    /// later, one made on another device.
    func updates() -> AsyncStream<SignedPurchase>
    /// Ask the store for the Apple Account's transactions again (Restore purchases).
    func refresh() async throws
    /// The Apple Account's own list of subscriptions, over the app.
    func manage() async
}

/// The App Store, through StoreKit 2.
@MainActor
final class AppStorefront: Storefront {
    private var products: [PurchaseStore.Plan: Product] = [:]

    static var scene: UIWindowScene? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    }

    func offers() async throws -> [PurchaseStore.Plan: StoreOffer] {
        let plans = [PurchaseStore.Plan.yearly, .monthly]
        let found = try await Product.products(for: plans.map(\.productId))
        var out: [PurchaseStore.Plan: StoreOffer] = [:]
        for product in found {
            guard let plan = plans.first(where: { $0.productId == product.id }) else { continue }
            products[plan] = product
            let offer = product.subscription?.introductoryOffer
            out[plan] = StoreOffer(
                price: StorePrice(amount: product.price, currencyCode: product.priceFormatStyle.currencyCode, display: product.displayPrice),
                trialDays: offer?.paymentMode == .freeTrial ? offer.map { AppStorefront.days($0.period) } : nil
            )
        }
        return out
    }

    private static func days(_ period: Product.SubscriptionPeriod) -> Int {
        switch period.unit {
        case .day: return period.value
        case .week: return period.value * 7
        case .month: return period.value * 30
        case .year: return period.value * 365
        @unknown default: return period.value
        }
    }

    func trialEligible() async -> Bool {
        guard let subscription = products[.yearly]?.subscription, subscription.introductoryOffer?.paymentMode == .freeTrial else { return false }
        return await subscription.isEligibleForIntroOffer
    }

    func country() async -> String? { await StoreKit.Storefront.current?.countryCode }

    func buy(_ plan: PurchaseStore.Plan, account: UUID) async throws -> BuyResult {
        guard let product = products[plan] else { throw StorefrontError.other }
        do {
            let result: Product.PurchaseResult
            if let scene = AppStorefront.scene {
                result = try await product.purchase(confirmIn: scene, options: [.appAccountToken(account)])
            } else {
                result = try await product.purchase(options: [.appAccountToken(account)])
            }
            switch result {
            case .success(let verification): return .bought(await AppStorefront.signed(verification))
            case .pending: return .pending
            case .userCancelled: return .cancelled
            @unknown default: throw StorefrontError.other
            }
        } catch let error as StorefrontError {
            throw error
        } catch {
            throw AppStorefront.problem(error)
        }
    }

    private static func problem(_ error: Error) -> StorefrontError {
        if error is URLError { return .network }
        if let error = error as? StoreKitError {
            switch error {
            case .networkError: return .network
            case .userCancelled: return .cancelled
            default: return .other
            }
        }
        return .other
    }

    /// The payload whether or not the device could verify it: the server verifies.
    private static func signed(_ result: VerificationResult<StoreKit.Transaction>) async -> SignedPurchase {
        let transaction: StoreKit.Transaction
        switch result {
        case .verified(let value), .unverified(let value, _): transaction = value
        }
        let renewal = transaction.productType == .autoRenewable ? await transaction.subscriptionStatus?.renewalInfo.jwsRepresentation : nil
        return SignedPurchase(
            id: "\(transaction.id)", transaction: result.jwsRepresentation, renewal: renewal, subscription: transaction.productType == .autoRenewable,
            finish: { await transaction.finish() }
        )
    }

    func entitlements() async -> [SignedPurchase] {
        var out: [SignedPurchase] = []
        for await result in StoreKit.Transaction.currentEntitlements { out.append(await AppStorefront.signed(result)) }
        return out
    }

    func updates() -> AsyncStream<SignedPurchase> {
        AsyncStream { continuation in
            let task = Task {
                for await result in StoreKit.Transaction.updates { continuation.yield(await AppStorefront.signed(result)) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func refresh() async throws {
        do { try await AppStore.sync() } catch { throw AppStorefront.problem(error) }
    }

    func manage() async {
        guard let scene = AppStorefront.scene else { return }
        try? await AppStore.showManageSubscriptions(in: scene)
    }
}
