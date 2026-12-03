// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasStore
import SwiftUI

/// Altu Draw Plus through the App Store: the two products of the
/// subscription group "Altu Draw Plus", buying, restoring, and the listener
/// for transactions that arrive on their own (a renewal, a purchase approved
/// later, one made on another device). StoreKit itself is behind `Storefront`.
///
/// **The device never decides who has Plus.** Every transaction is handed to
/// the web server (`/api/billing/apple/sync`), which verifies Apple's
/// signature and writes the account's subscription; the app then reads
/// `get_billing_state` like the web does (docs/billing-contract.md). What
/// StoreKit holds locally only says which transactions to hand over.
///
/// Every purchase carries the account's id as `appAccountToken`, so Apple's
/// notifications find the account by themselves.
@MainActor
final class PurchaseStore: ObservableObject {
    static let shared = PurchaseStore()

    enum Plan: String {
        case yearly, monthly

        var productId: String { self == .yearly ? "se.altu.draw.plus.yearly" : "se.altu.draw.plus.monthly" }
    }

    enum Load { case idle, loading, loaded, failed }

    /// What to tell the person; the view puts it in words.
    enum Message: Equatable {
        case notAvailable, offline, otherAccount, pending, notLinked, failed, nothingToRestore, already
    }

    enum Busy { case buying, restoring }

    @Published private(set) var offers: [Plan: StoreOffer] = [:]
    @Published private(set) var load = Load.idle
    /// Whether the App Store grants this Apple Account the yearly plan's free trial.
    @Published private(set) var trialEligible = false
    /// Whether the storefront's prices include VAT (the EU and the EEA): only then does the paywall say so.
    @Published private(set) var vatIncluded = false
    @Published private(set) var busy: Busy?
    @Published var message: Message?

    let storefront: Storefront
    private var listening: Task<Void, Never>?
    private var synced: Set<String> = []

    private var model: AppModel { AppModel.shared }
    private var billingOn: Bool { model.state.billing?.billing_enabled == true }

    private init() {
        #if DEBUG
        storefront = TestStorefront.asked() ?? AppStorefront()
        #else
        storefront = AppStorefront()
        #endif
    }

    /// Listen for transactions from the moment the app starts.
    func start() {
        guard listening == nil else { return }
        let updates = storefront.updates()
        listening = Task { [weak self] in
            for await purchase in updates {
                await self?.handOver(purchase, finish: true)
                try? await AppModel.shared.account?.billing.refresh()
            }
        }
    }

    /// An account was opened on this device.
    func accountOpened() {
        synced = []
        Task { await syncEntitlements(force: true) }
    }

    /// The app came to the front: a purchase the server has not heard of yet
    /// (it was unreachable) is handed over again.
    func front() {
        guard model.state.billing?.entitled == false else { return }
        Task { await syncEntitlements(force: false) }
    }

    // ── Products ────────────────────────────────────────────────────────

    func loadProducts() async {
        guard load != .loading else { return }
        if load != .loaded {
            load = .loading
            do {
                let found = try await storefront.offers()
                offers = found
                load = found[.yearly] != nil && found[.monthly] != nil ? .loaded : .failed
            } catch {
                load = .failed
            }
        }
        trialEligible = offers[.yearly]?.trialDays != nil ? await storefront.trialEligible() : false
        vatIncluded = pricesIncludeVat(storefront: await storefront.country())
    }

    func price(_ plan: Plan) -> StorePrice? { offers[plan]?.price }

    /// The yearly plan's free trial, in days.
    var trialDays: Int? { offers[.yearly]?.trialDays }

    // ── Buying ──────────────────────────────────────────────────────────

    func buy(_ plan: Plan) async {
        guard busy == nil else { return }
        guard offers[plan] != nil, let user = model.state.user, let token = UUID(uuidString: user.id) else {
            message = .notAvailable
            return
        }
        busy = .buying
        message = nil
        defer { busy = nil }
        do {
            switch try await storefront.buy(plan, account: token) {
            case .bought(let purchase):
                let outcome = await handOver(purchase, finish: true)
                await finished(outcome, nothing: .notLinked)
            case .pending:
                message = .pending
            case .cancelled:
                break
            }
        } catch StorefrontError.cancelled {
            return
        } catch StorefrontError.network {
            message = .offline
        } catch {
            message = .failed
        }
    }

    /// Restore purchases: ask the App Store for this Apple Account's
    /// transactions again and hand them to the server.
    func restore() async {
        guard busy == nil else { return }
        busy = .restoring
        message = nil
        defer { busy = nil }
        do { try await storefront.refresh() } catch StorefrontError.cancelled {
            return
        } catch {
            // What the device already holds is still worth handing over.
        }
        var outcomes: [AppleSyncOutcome] = []
        for purchase in await storefront.entitlements() { outcomes.append(await handOver(purchase, finish: false)) }
        let best = outcomes.first { $0 == .linked(entitled: true) } ?? outcomes.first { $0 == .anotherAccount } ?? outcomes.first
        await finished(best, nothing: .nothingToRestore)
    }

    /// After a purchase or a restore: read the plan from the server, close
    /// the paywall when it is unlocked, or say what happened.
    private func finished(_ outcome: AppleSyncOutcome?, nothing: Message) async {
        switch outcome {
        case .linked(entitled: true):
            try? await model.account?.billing.refresh()
            if model.state.billing?.entitled == true { model.paywall = nil } else { message = .notLinked }
        case .linked(entitled: false), nil:
            try? await model.account?.billing.refresh()
            message = nothing == .notLinked ? .failed : nothing
        case .anotherAccount:
            message = .otherAccount
        case .retryLater:
            message = .notLinked
        case .signInAgain, .notConfigured, .rejected:
            message = .notAvailable
        }
    }

    // ── The server ──────────────────────────────────────────────────────

    /// Everything the App Store says this Apple Account is entitled to now.
    private func syncEntitlements(force: Bool) async {
        guard model.state.user != nil, model.api.configured else { return }
        // The plan must be known first, from the server and not from what this
        // device remembers: with billing off nothing is handed over.
        if force || model.state.billing == nil { try? await model.account?.billing.refresh() }
        guard billingOn else { return }
        var linked = false
        for purchase in await storefront.entitlements() {
            if !force, synced.contains(purchase.id) { continue }
            if case .linked = await handOver(purchase, finish: false) { linked = true }
        }
        if linked { try? await model.account?.billing.refresh() }
    }

    /// Hand one transaction to the server, which verifies it itself; finish
    /// it whatever the server answers (an unfinished one would only come
    /// back at every launch; `entitlements` still lists it for a later try).
    @discardableResult
    private func handOver(_ purchase: SignedPurchase, finish: Bool) async -> AppleSyncOutcome {
        guard purchase.subscription, model.state.user != nil else {
            if finish { await purchase.finish() }
            return .rejected
        }
        var body: [String: Any] = ["signedTransaction": purchase.transaction]
        if let renewal = purchase.renewal { body["signedRenewalInfo"] = renewal }
        let outcome = appleSyncOutcome(await model.api.call("/api/billing/apple/sync", body))
        if case .linked = outcome { synced.insert(purchase.id) }
        if finish { await purchase.finish() }
        return outcome
    }

    // ── Apple's own screens ─────────────────────────────────────────────

    /// Apple's list of the Apple Account's subscriptions, over the app.
    func manage() async {
        await storefront.manage()
        // Cancelled or changed there: the server hears from Apple; ask it again.
        try? await model.account?.billing.refresh()
    }
}
