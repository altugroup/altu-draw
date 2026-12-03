// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import SwiftUI
import UIKit

/// Settings: Account (email, change email, delete account), Export,
/// Subscription (plan, seller, renewal, Manage, Withdraw from contract),
/// This iPad (language, Pencil only) and About. The twin of
/// web/src/app/_components/settings/Settings.tsx; the labels are the ones
/// the legal texts refer to ("Settings → Account → Delete account",
/// "Settings → Export", "Settings → Subscription"), so they change only
/// together with those.
///
/// Nothing about buying is shown when billing is off (a self-hosted server).
struct SettingsView: View {
    let tab: SettingsTab
    @ObservedObject private var model = AppModel.shared
    @ObservedObject private var purchases = PurchaseStore.shared
    @ObservedObject private var exporter = ExportRunner.shared
    @State private var pencilOnly = PencilOnlySettings.shared.getSnapshot().enabled
    @State private var licences = false
    @Environment(\.openURL) private var openURL

    private var strings: Strings { Strings(lang: model.lang) }

    var body: some View {
        if tab == .delete {
            SettingsModal(title: strings.deleteTitle, closeLabel: strings.close, identifier: "delete-account", onClose: { model.settings = nil }) {
                DeleteAccountPanel(strings: strings)
            }
        } else if licences {
            SettingsModal(title: strings.licences, closeLabel: strings.back, identifier: "licences", onClose: { licences = false }) {
                Text(SettingsView.notices)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Color(LibraryMetrics.ink))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("licences-text")
            }
        } else {
            settings
        }
    }

    private var settings: some View {
        let billing = model.state.billing
        return ScrollViewReader { scroll in
            SettingsModal(title: strings.settings, closeLabel: strings.close, identifier: "settings", onClose: { model.settings = nil }) {
                SettingsSection(title: strings.account) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(strings.signedInAs).font(.canvas(size: SettingsMetrics.text)).foregroundStyle(Color(LibraryMetrics.inkSoft))
                        Text(model.state.user?.email ?? "")
                            .font(.canvas(size: SettingsMetrics.text, weight: .bold))
                            .foregroundStyle(Color(LibraryMetrics.ink))
                            .accessibilityIdentifier("settings-email")
                    }
                    ChangeEmailPanel(strings: strings)
                    SettingsButton(title: strings.deleteAccount, kind: .dangerLink, identifier: "delete-account-open") { model.settings = .delete }
                }
                SettingsSection(title: strings.export) { exportPanel }.id("export")
                if let billing, billing.billing_enabled {
                    SettingsSection(title: strings.subscription) { SubscriptionPanel(billing: billing, strings: strings) }
                }
                SettingsSection(title: strings.thisDevice) { device }
                SettingsSection(title: strings.about) { about }
            }
            .onAppear { if tab == .export { scroll.scrollTo("export", anchor: .top) } }
        }
    }

    // ── Export ──────────────────────────────────────────────────────────

    @ViewBuilder private var exportPanel: some View {
        SettingsText(text: strings.exportText)
        SettingsRow {
            SettingsButton(
                title: exporter.progress.map { strings.exportWorking($0.done, $0.total) } ?? strings.exportButton, identifier: "export-run"
            ) { exporter.run(only: nil) }
                .disabled(exporter.progress != nil)
        }
        if exporter.result == .done { SettingsText(text: strings.exportDone, kind: .ok, identifier: "export-done") }
        if exporter.result == .failed { SettingsText(text: strings.exportFailed, kind: .error, identifier: "export-failed") }
    }

    // ── This iPad ───────────────────────────────────────────────────────

    @ViewBuilder private var device: some View {
        HStack(spacing: 8) {
            Text(strings.language)
                .font(.canvas(size: SettingsMetrics.text))
                .foregroundStyle(Color(LibraryMetrics.inkSoft))
                .frame(width: 96, alignment: .leading)
            choice("English", on: model.lang == .en, identifier: "lang-en") { model.setLang(.en) }
            choice("Svenska", on: model.lang == .sv, identifier: "lang-sv") { model.setLang(.sv) }
        }
        SettingsText(text: strings.languageNote, kind: .small, identifier: "lang-note")
        HStack(spacing: 8) {
            Text(strings.pencilOnly)
                .font(.canvas(size: SettingsMetrics.text))
                .foregroundStyle(Color(LibraryMetrics.inkSoft))
                .frame(width: 96, alignment: .leading)
            choice(strings.on, on: pencilOnly, identifier: "pencil-only-on") { setPencilOnly(true) }
            choice(strings.off, on: !pencilOnly, identifier: "pencil-only-off") { setPencilOnly(false) }
        }
        SettingsText(text: strings.pencilOnlyNote, kind: .small, identifier: "pencil-only-note")
    }

    /// The same flag as the board's Pencil only tile (spec §5.4), recorded as the person's choice.
    private func setPencilOnly(_ on: Bool) {
        PencilOnlySettings.shared.setByUser(on)
        pencilOnly = on
    }

    private func choice(_ title: String, on: Bool, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.canvas(size: SettingsMetrics.text, weight: .bold))
                .foregroundStyle(Color(on ? Tokens.Color.white : LibraryMetrics.ink))
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background(RoundedRectangle(cornerRadius: Tokens.Radius.control).fill(on ? Color(Tokens.Color.accentBase) : .clear))
                .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.control).strokeBorder(on ? .clear : Color(LibraryMetrics.line), lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(PlainPress())
        .accessibilityLabel(title)
        .accessibilityValue(on ? "on" : "off")
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }

    // ── About ───────────────────────────────────────────────────────────

    @ViewBuilder private var about: some View {
        SettingsText(text: "Altu Draw · " + strings.version(AppConfig.version, AppConfig.build), identifier: "about-version")
        let links: [(String, URL?, String)] = [
            (strings.terms, AppConfig.terms(model.lang), "about-terms"),
            (strings.privacy, AppConfig.privacy(model.lang), "about-privacy"),
            (strings.support, AppConfig.support(model.lang), "about-support"),
            (strings.sourceCode, AppConfig.sourceURL, "about-source"),
            (strings.contact, AppConfig.contactEmail.flatMap { URL(string: "mailto:\($0)") }, "about-contact"),
        ]
        SettingsRow {
            ForEach(links.filter { $0.1 != nil }, id: \.2) { link in
                SettingsButton(title: link.0, kind: .link, value: link.1!.absoluteString, identifier: link.2) { openURL(link.1!) }
                    .padding(.trailing, 8)
            }
            SettingsButton(title: strings.licences, kind: .link, identifier: "about-licences") { licences = true }
        }
    }

    /// THIRD_PARTY_NOTICES.md of the source this build was made from.
    static let notices: String = Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "md")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "See THIRD_PARTY_NOTICES.md in the source code."
}

/// Runs an export and hands the file to the share sheet (Settings → Export,
/// and a board's own Export in the library). The archive is the web's
/// (CanvasStore/Export.swift); it is put together on the device and never
/// passes through the web server.
@MainActor
final class ExportRunner: ObservableObject {
    static let shared = ExportRunner()

    enum Result { case done, failed }

    @Published private(set) var progress: ExportProgress?
    @Published private(set) var result: Result?
    /// The file of the last export while it is still on the device.
    private(set) var file: URL?

    func run(only board: String?) {
        guard progress == nil, let account = AppModel.shared.account else { return }
        result = nil
        progress = ExportProgress(done: 0, total: 1)
        if let file { removeExport(file) }
        file = nil
        Task {
            do {
                // The open board's last changes are part of the export.
                await account.boards.saveNow().value
                let url = try await exportAccount(account, only: board) { [weak self] in self?.progress = $0 }
                progress = nil
                file = url
                #if DEBUG
                // The UI tests read the file where it is; the share sheet is shown when they ask for it.
                if UITestBridge.isOn, !UserDefaults.standard.bool(forKey: "uiTestShare") {
                    result = .done
                    return
                }
                #endif
                ShareSheet.present(url) { [weak self] in
                    Task { @MainActor in
                        self?.result = .done
                        removeExport(url)
                        if self?.file == url { self?.file = nil }
                    }
                }
            } catch {
                NSLog("Altu Draw: the export failed: \(error)")
                progress = nil
                result = .failed
            }
        }
    }

    func reset() {
        result = nil
    }
}

// ── Account: change email ───────────────────────────────────────────────

private struct ChangeEmailPanel: View {
    let strings: Strings
    @ObservedObject private var model = AppModel.shared
    @State private var step = Step.closed
    @State private var email = ""
    @State private var code = ""
    @State private var busy = false
    @State private var error: String?

    private enum Step { case closed, email, code, done }

    private var address: String { email.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        switch step {
        case .closed, .done:
            if step == .done { SettingsText(text: strings.emailChanged, kind: .ok, identifier: "change-email-done") }
            SettingsRow {
                SettingsButton(title: strings.changeEmail, identifier: "change-email-open") {
                    email = ""
                    code = ""
                    error = nil
                    step = .email
                }
            }
        case .email, .code:
            if step == .email {
                SettingsField(label: strings.newEmail, text: $email, identifier: "change-email-field", onSubmit: submit)
            } else {
                SettingsText(text: strings.changeEmailCodeSent(address), identifier: "change-email-sent")
                SettingsField(label: strings.code, text: $code, code: true, identifier: "change-email-code", onSubmit: submit)
            }
            if let error { SettingsText(text: error, kind: .error, identifier: "change-email-error") }
            SettingsRow {
                SettingsButton(
                    title: step == .email ? (busy ? strings.sending : strings.sendCode) : strings.confirm, kind: .primary, identifier: "change-email-submit",
                    action: submit
                )
                .disabled(busy || (step == .email ? address.isEmpty : code.count != 6))
                SettingsButton(title: strings.cancel, identifier: "change-email-cancel") { step = .closed }.disabled(busy)
            }
        }
    }

    private func submit() {
        guard !busy, let auth = model.store?.auth else { return }
        let address = address
        let asking = step
        if asking == .email ? address.isEmpty : code.count != 6 { return }
        busy = true
        error = nil
        Task {
            let problem = asking == .email ? await auth.requestEmailChange(address) : await auth.confirmEmailChange(address, code)
            busy = false
            if let problem { error = strings.authProblem(problem) } else { step = asking == .email ? .code : .done }
        }
    }
}

// ── Subscription ────────────────────────────────────────────────────────

/// Apple's page for refund requests, where a withdrawal from an App Store
/// purchase is made (terms §6.1).
let APPLE_REFUND = URL(string: "https://reportaproblem.apple.com")!

private struct SubscriptionPanel: View {
    let billing: BillingState
    let strings: Strings
    @ObservedObject private var model = AppModel.shared
    @State private var withdrawing = false
    @Environment(\.openURL) private var openURL

    private func name(_ plan: PlanName) -> String {
        switch plan {
        case .free: return strings.planFree
        case .monthly: return strings.planMonthly
        case .yearly: return strings.planYearly
        case .manual: return strings.planManual
        }
    }

    var body: some View {
        let view = planView(billing, stripeManaged: AppConfig.stripeManaged)
        if !view.subscribed {
            SettingsFact(name: strings.plan, value: strings.planFree, identifier: "plan-name")
            if view.ended {
                SettingsText(text: view.maxCanvases.map { strings.statusEnded($0) } ?? strings.statusEndedNoLimit, identifier: "status-ended")
            }
            if let max = view.maxCanvases { SettingsText(text: strings.freeUsage(view.usedCanvases, max), identifier: "free-usage") }
            SettingsRow {
                SettingsButton(title: strings.upgrade, kind: .primary, identifier: "upgrade") { model.openPaywall(.settings) }
            }
        } else {
            let seller = view.seller ?? .manual
            VStack(alignment: .leading, spacing: 4) {
                SettingsFact(name: strings.plan, value: name(view.name), identifier: "plan-name")
                SettingsFact(
                    name: strings.seller,
                    value: seller == .apple ? strings.sellerApple : seller == .link ? strings.sellerLink : seller == .altu ? strings.sellerAltu : strings.sellerManual,
                    identifier: "plan-seller"
                )
                if let date = view.periodEnd {
                    SettingsFact(name: view.willRenew ? strings.renews : strings.ends, value: SubscriptionPanel.day(date, strings.lang), identifier: "plan-date")
                }
            }
            if view.status == "grace" { SettingsText(text: strings.statusGrace, identifier: "status-grace") }
            if view.status == "billing_retry" { SettingsText(text: strings.statusRetry, identifier: "status-retry") }
            switch seller {
            case .apple:
                SettingsText(text: strings.helperApple, identifier: "plan-helper")
                SettingsRow {
                    // Apple's own list of subscriptions, over the app.
                    SettingsButton(title: strings.manageSubscription, value: strings.manageInAppStore, identifier: "manage-subscription") {
                        Task { await PurchaseStore.shared.manage() }
                    }
                    // Apple handles withdrawal and refunds: its own page, never the web's withdrawal route.
                    SettingsButton(title: strings.withdrawFromContract, value: APPLE_REFUND.absoluteString, identifier: "withdraw") { openURL(APPLE_REFUND) }
                }
            case .link:
                SettingsText(text: strings.helperLink, identifier: "plan-helper")
                SettingsText(text: manageOnWebText(strings), identifier: "manage-on-web")
            case .altu:
                SettingsText(text: manageOnWebText(strings), identifier: "manage-on-web")
                SettingsRow {
                    SettingsButton(title: strings.withdrawHere, identifier: "withdraw") { withdrawing = true }
                }
                if withdrawing {
                    WithdrawPanel(email: model.state.user?.email ?? "", plan: name(view.name), strings: strings) { withdrawing = false }
                }
            case .manual:
                EmptyView()
            }
        }
    }

    /// "2 December 2027" / "2 december 2027" (the web's `toLocaleDateString`).
    static func day(_ date: Date, _ lang: Lang, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: lang == .sv ? "sv_SE" : "en_GB")
        formatter.timeZone = timeZone
        formatter.dateFormat = "d MMMM yyyy"
        return formatter.string(from: date)
    }
}

/// The statutory withdrawal function for a subscription the operator sold
/// on the web (checklist B3; the web's `Withdraw`): the contract and the
/// account are shown, one explicit button confirms, and a receipt with the
/// date and time is emailed at once. Never offered for an App Store purchase.
private struct WithdrawPanel: View {
    let email: String
    let plan: String
    let strings: Strings
    let onClose: () -> Void
    @State private var state = Stage.loading
    @State private var deadline = ""
    @State private var busy = false

    private enum Stage { case loading, eligible, late, done, error }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch state {
            case .loading: EmptyView()
            case .eligible: SettingsText(text: strings.withdrawExplain(email, plan, deadline), identifier: "withdraw-explain")
            case .late: SettingsText(text: strings.withdrawTooLate, identifier: "withdraw-late")
            case .done: SettingsText(text: strings.withdrawDone, kind: .ok, identifier: "withdraw-done")
            case .error: SettingsText(text: strings.notAvailable, kind: .error, identifier: "withdraw-error")
            }
            SettingsRow {
                if state == .eligible {
                    SettingsButton(title: strings.confirmWithdrawal, kind: .danger, identifier: "withdraw-confirm", action: confirm).disabled(busy)
                }
                SettingsButton(title: state == .done ? strings.close : strings.cancel, identifier: "withdraw-close", action: onClose).disabled(busy)
            }
        }
        .accessibilityElement(children: .contain)
        .task {
            let result = await AppModel.shared.api.call("/api/billing/stripe/withdraw", [:])
            if result.error == "already_withdrawn" {
                state = .done
            } else if result.error == "too_late" || result.json["eligible"] as? Bool == false {
                state = .late
            } else if result.error != nil {
                state = .error
            } else {
                // `last_day` is the last calendar day in Stockholm (YYYY-MM-DD):
                // shown as that date wherever the iPad is.
                let day = result.json["last_day"] as? String ?? ""
                let parser = DateFormatter()
                parser.locale = Locale(identifier: "en_US_POSIX")
                parser.timeZone = TimeZone(identifier: "UTC")
                parser.dateFormat = "yyyy-MM-dd"
                let date = parser.date(from: day) ?? (result.json["deadline"] as? String).flatMap(parseTimestamp) ?? Date()
                deadline = SubscriptionPanel.day(date, strings.lang, timeZone: TimeZone(identifier: "UTC")!)
                state = .eligible
            }
        }
    }

    private func confirm() {
        busy = true
        Task {
            let result = await AppModel.shared.api.call("/api/billing/stripe/withdraw", ["confirm": true, "email": email, "lang": strings.lang.rawValue])
            busy = false
            if let error = result.error, error != "already_withdrawn" {
                state = error == "too_late" ? .late : .error
            } else {
                state = .done
                try? await AppModel.shared.account?.billing.refresh()
            }
        }
    }
}

// ── Delete account ──────────────────────────────────────────────────────

/// Delete account (checklist A2, §H4; the web's `DeleteAccount`): the
/// warning, then a code sent to the account's own address proves it is the
/// owner asking, then the server erases the files, the rows and the account,
/// and this device is wiped.
private struct DeleteAccountPanel: View {
    let strings: Strings
    @ObservedObject private var model = AppModel.shared
    @State private var step = Step.warn
    @State private var code = ""
    @State private var busy = false
    @State private var error: String?
    @State private var verified = false
    /// Known from the plan, or learned from the server when it refuses.
    @State private var apple: Bool?

    private enum Step { case warn, code }

    private var email: String { model.state.user?.email ?? "" }
    private var appleWarning: Bool { apple ?? appleSubscriptionRunning(model.state.billing) }

    var body: some View {
        SettingsText(text: strings.deleteText, identifier: "delete-text")
        if appleWarning {
            SettingsText(text: strings.deleteApple, kind: .error, identifier: "delete-apple-warning")
            SettingsRow {
                SettingsButton(title: strings.deleteManageApple, identifier: "delete-manage-apple") { Task { await PurchaseStore.shared.manage() } }
            }
        }
        if step == .code {
            SettingsText(text: strings.deleteCodeStep(email), identifier: "delete-code-step")
            if !verified { SettingsField(label: strings.code, text: $code, code: true, identifier: "delete-code") }
        }
        if let error { SettingsText(text: error, kind: .error, identifier: "delete-error") }
        SettingsRow {
            if step == .warn {
                SettingsButton(title: strings.deleteExportFirst, identifier: "delete-export-first") { model.settings = .export }.disabled(busy)
                SettingsButton(title: busy ? strings.sending : strings.sendCode, kind: .danger, identifier: "delete-send-code", action: send).disabled(busy)
            } else {
                SettingsButton(title: busy ? strings.deleting : strings.deleteConfirm, kind: .danger, identifier: "delete-confirm", action: erase)
                    .disabled(busy || (!verified && code.count != 6))
            }
            SettingsButton(title: strings.cancel, identifier: "delete-cancel") { model.settings = .account }.disabled(busy)
        }
    }

    private func send() {
        guard let auth = model.store?.auth else { return }
        busy = true
        error = nil
        Task {
            let problem = await auth.sendReauthCode()
            busy = false
            if let problem {
                error = strings.authProblem(problem)
            } else {
                code = ""
                step = .code
            }
        }
    }

    private func erase() {
        guard let store = model.store else { return }
        busy = true
        error = nil
        Task {
            // A code already used a moment ago (the Apple warning came in between) is not asked for twice.
            if !code.isEmpty, let problem = await store.auth.verifyCode(email, code) {
                busy = false
                error = strings.authProblem(problem)
                return
            }
            code = ""
            let result = await model.api.call("/api/account/delete", ["acknowledge_apple": appleWarning, "confirm": true])
            if result.json["deleted"] as? Bool == true {
                await store.accountDeleted()
                model.settings = nil
                return
            }
            busy = false
            if result.error == "apple_subscription_active" {
                // The warning is shown; pressing delete again goes through.
                apple = true
                verified = true
            } else if result.error == "reauth_required" {
                verified = false
                step = .warn
                error = strings.wrongCode
            } else {
                error = result.error == "offline" ? strings.offline : strings.notAvailable
                verified = true
            }
        }
    }
}
