// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import SwiftUI

/// The paywall sheet (checklist B2, B6, §H2; App Review guideline 3.1.2):
/// shown when a free-plan limit is reached, from a read-only board and from
/// Settings. It can always be dismissed. The twin of
/// web/src/app/_components/settings/Paywall.tsx, with the App Store as the
/// seller.
///
/// Before the purchase it states: what is bought, the price charged per
/// period — for the yearly plan also per month — the trial's length and the
/// price after it, that it renews until cancelled and where to cancel, what
/// happens after cancelling, with links to the Terms and the Privacy Policy,
/// and Restore purchases. The prices are the App Store's for the customer's
/// storefront. The buttons state the payment obligation.
///
/// An account that already has Plus (bought here, on the web, or granted) is
/// told so and is offered no purchase; nothing here leads to a checkout on
/// the web. Never shown when billing is off.
struct PaywallView: View {
    let reason: PaywallReason
    @ObservedObject private var model = AppModel.shared
    @ObservedObject private var purchases = PurchaseStore.shared
    @State private var plan = PurchaseStore.Plan.yearly
    @Environment(\.openURL) private var openURL

    private var strings: Strings { Strings(lang: model.lang) }

    var body: some View {
        let billing = model.state.billing
        let max = billing?.limits.max_canvases
        let offer = paywallOffer(billing, stripeManaged: AppConfig.stripeManaged)
        SettingsModal(title: strings.paywallTitle, closeLabel: strings.notNow, identifier: "paywall", onClose: close) {
            SettingsText(
                text: reason == .sharing
                    ? strings.paywallSharing
                    : reason == .canvases && max != nil
                    ? strings.paywallLimit(max!)
                    : reason == .bytes && billing?.limits.max_bytes != nil ? strings.paywallBytes : strings.paywallIntro,
                identifier: "paywall-reason"
            )
            if let max { SettingsText(text: strings.paywallAfterCancel(max), identifier: "paywall-after-cancel") }
            switch offer {
            case .purchase: purchase
            case .subscribed(let seller): subscribed(seller)
            case .none: EmptyView()
            }
            SettingsRow {
                SettingsButton(title: strings.notNow, identifier: "paywall-not-now", action: close)
            }
        }
        .task {
            purchases.message = nil
            await purchases.loadProducts()
        }
    }

    private func close() {
        model.paywall = nil
    }

    // ── Buying ──────────────────────────────────────────────────────────

    @ViewBuilder private var purchase: some View {
        let yearly = purchases.price(.yearly)
        let monthly = purchases.price(.monthly)
        let trial = purchases.trialEligible ? purchases.trialDays : nil
        let busy = purchases.busy != nil
        VStack(alignment: .leading, spacing: 10) {
            option(
                .yearly, name: strings.yearly, price: yearly.map { strings.yearlyPrice(priceText($0), perMonth: perMonthText($0)) },
                note: yearly.flatMap { price in trial.map { strings.trialNote(days: $0, priceText(price)) } }
            )
            option(.monthly, name: strings.monthly, price: monthly.map { strings.monthlyPrice(priceText($0)) }, note: nil)
        }
        .disabled(busy)
        if purchases.load == .loading || purchases.load == .idle {
            SettingsText(text: strings.loadingPrices, kind: .small, identifier: "paywall-loading")
        }
        if let text = problem { SettingsText(text: text, kind: .error, identifier: "paywall-error") }
        let chosen = plan == .yearly ? yearly : monthly
        SettingsButton(
            title: purchases.busy == .buying
                ? strings.purchasing
                : chosen.map { price in
                    plan == .monthly
                        ? strings.monthlyButton(priceText(price))
                        : trial.map { strings.trialButton(days: $0, priceText(price)) } ?? strings.yearlyButton(priceText(price))
                } ?? strings.paywallTitle,
            kind: .primary, tall: true, wide: true, identifier: "paywall-buy"
        ) { Task { await purchases.buy(plan) } }
            .disabled(busy || chosen == nil)
        legal
        SettingsRow {
            SettingsButton(title: purchases.busy == .restoring ? strings.restoring : strings.restorePurchases, kind: .link, identifier: "paywall-restore") {
                Task { await purchases.restore() }
            }
            .disabled(busy)
        }
    }

    private var problem: String? {
        if purchases.load == .failed, purchases.message == nil { return strings.notAvailable }
        switch purchases.message {
        case nil: return nil
        case .notAvailable: return strings.notAvailable
        case .offline: return strings.offline
        case .otherAccount: return strings.purchaseOtherAccount
        case .pending: return strings.purchasePending
        case .notLinked: return strings.purchaseNotLinked
        case .failed: return strings.purchaseFailed
        case .nothingToRestore: return strings.nothingToRestore
        case .already: return strings.alreadySubscribed
        }
    }

    private func option(_ which: PurchaseStore.Plan, name: String, price: String?, note: String?) -> some View {
        let selected = plan == which
        LookProbe.note("plan-\(which.rawValue)", [
            "price": SettingsMetrics.planPrice, "priceWeight": 800.0, "name": SettingsMetrics.note, "note": SettingsMetrics.note,
            "text": SettingsMetrics.text, "small": SettingsMetrics.small, "button": SettingsMetrics.cta, "title": SettingsMetrics.title,
        ])
        // Not a Button: each of its texts stays an element of its own (the
        // price is read as the price), and the option itself is the overlay below.
        return HStack(alignment: .top, spacing: 12) {
                Circle()
                    .strokeBorder(Color(selected ? Tokens.Color.accentBase : LibraryMetrics.inkSoft), lineWidth: selected ? 6 : 1.5)
                    .frame(width: 18, height: 18)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.canvas(size: SettingsMetrics.note, weight: .bold))
                        .foregroundStyle(Color(LibraryMetrics.inkSoft))
                    if let price {
                        Text(price)
                            .font(.canvas(size: SettingsMetrics.planPrice, weight: .heavy))
                            .foregroundStyle(Color(LibraryMetrics.ink))
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("plan-\(which.rawValue)-price")
                    }
                    if let note {
                        Text(note)
                            .font(.canvas(size: SettingsMetrics.note))
                            .foregroundStyle(Color(LibraryMetrics.inkSoft))
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("plan-\(which.rawValue)-note")
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14))
            .overlay(
                RoundedRectangle(cornerRadius: Tokens.Radius.card)
                    .strokeBorder(Color(selected ? Tokens.Color.accentBase : LibraryMetrics.line), lineWidth: 2)
            )
            .contentShape(Rectangle())
            .onTapGesture { plan = which }
        .accessibilityElement(children: .contain)
        .overlay(alignment: .topLeading) {
            // The option itself, for VoiceOver and the UI tests: its name, and whether it is chosen.
            Color.clear
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .onTapGesture { plan = which }
                .accessibilityElement()
                .accessibilityLabel(name)
                .accessibilityValue(selected ? "selected" : "")
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("plan-\(which.rawValue)")
        }
    }

    /// "Renews automatically …" and the sentence with the two links.
    private var legal: some View {
        VStack(alignment: .leading, spacing: 4) {
            SettingsText(text: strings.underButton(vat: purchases.vatIncluded), kind: .small, identifier: "paywall-under-button")
            HStack(spacing: 0) {
                ForEach(Array(strings.paywallLegal.enumerated()), id: \.offset) { _, part in
                    switch part {
                    case .text(let text):
                        Text(text).font(.canvas(size: SettingsMetrics.small)).foregroundStyle(Color(LibraryMetrics.inkSoft))
                    case .terms(let text):
                        link(text, AppConfig.terms(model.lang), "paywall-terms")
                    case .privacy(let text):
                        link(text, AppConfig.privacy(model.lang), "paywall-privacy")
                    }
                }
            }
            .accessibilityElement(children: .contain)
        }
    }

    /// Without a link target the words stay plain (a self-hosted build names none).
    @ViewBuilder private func link(_ text: String, _ url: URL?, _ identifier: String) -> some View {
        if let url {
            Button { openURL(url) } label: {
                Text(text).font(.canvas(size: SettingsMetrics.small, weight: .bold)).foregroundStyle(Color(Tokens.Color.accentBase))
            }
            .buttonStyle(PlainPress())
            .accessibilityAddTraits(.isLink)
            .accessibilityValue(url.absoluteString)
            .accessibilityIdentifier(identifier)
        } else {
            Text(text).font(.canvas(size: SettingsMetrics.small)).foregroundStyle(Color(LibraryMetrics.inkSoft)).accessibilityIdentifier(identifier)
        }
    }

    // ── Already subscribed ──────────────────────────────────────────────

    @ViewBuilder private func subscribed(_ seller: PlanSeller) -> some View {
        SettingsText(text: strings.alreadySubscribed, kind: .ok, identifier: "paywall-subscribed")
        switch seller {
        case .apple:
            SettingsText(text: strings.helperApple, identifier: "paywall-helper")
            SettingsRow {
                SettingsButton(title: strings.manageSubscription, identifier: "paywall-manage") { Task { await purchases.manage() } }
            }
        case .link, .altu:
            SettingsText(text: manageOnWebText(strings), identifier: "manage-on-web")
        case .manual:
            EmptyView()
        }
    }
}

/// Where a subscription bought on the web is managed: said, never linked
/// (the iPad sells through the App Store and leads to no checkout elsewhere).
func manageOnWebText(_ strings: Strings) -> String {
    AppConfig.webBaseURL?.host.map { strings.manageOnWeb($0) } ?? strings.manageOnWebNoHost
}
