// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import SwiftUI
import UIKit

/// Settings: Account (email, sign-in methods, change email, delete account), Export,
/// Subscription (plan, seller, renewal, Manage, Withdraw from contract),
/// This iPad (language, Pencil only, page layout for imports) and About. The twin of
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
    /// The page layout for imports (spec §10.3), kept on this device.
    @ObservedObject private var importLayouts = ImportLayoutSettings.shared
    @State private var licences = false
    /// Settings → Account → "Name others see" (collaboration §2.1) being changed.
    @State private var editingProfile = false
    @State private var coloursReset = false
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
                    methodsLine
                    if ShareModel.shared.on { nameOthersSee }
                    if ShareModel.shared.on { BlockedUsersSection(strings: strings) }
                    ChangeEmailPanel(strings: strings)
                    changeEmailHint
                    colours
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
            .overlay {
                if editingProfile { ProfilePrompt(editing: model.account?.profile) { editingProfile = false } }
            }
        }
    }

    /// The display name and colour others see on shared boards (collaboration
    /// §2.1), changed with the profile dialog. Only while sharing is on.
    private var nameOthersSee: some View {
        let profile = model.account?.profile
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 8) {
                Text(strings.nameOthersSee).font(.canvas(size: SettingsMetrics.text)).foregroundStyle(Color(LibraryMetrics.inkSoft))
                if let profile { InitialsAvatar(name: profile.displayName, colour: profile.colour, size: 22) }
                Text(profile?.displayName ?? strings.notSetYet)
                    .font(.canvas(size: SettingsMetrics.text, weight: .bold))
                    .foregroundStyle(Color(LibraryMetrics.ink))
                    .accessibilityIdentifier("settings-profile-name")
                SettingsButton(title: strings.change, kind: .link, identifier: "settings-profile-change") { editingProfile = true }
            }
            Text(strings.nameOthersSeeNote)
                .font(.canvas(size: 12.5))
                .foregroundStyle(Color(LibraryMetrics.inkSoft))
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("settings-profile")
    }

    // ── Sign-in methods ─────────────────────────────────────────────────

    private var email: String { model.state.user?.email ?? "" }
    private var methods: [SignInMethod] { CanvasStore.signInMethods(identities: model.identities ?? [], email: email) }
    /// Said only for an account that uses Apple or Google: one made by emailed
    /// code has nothing to list beyond the address above.
    private var providerMethods: [SignInMethod] { methods.filter { $0.kind != .email } }

    private func methodName(_ kind: SignInMethodKind) -> String {
        switch kind {
        case .email: strings.methodEmail
        case .apple: strings.methodApple
        case .google: strings.methodGoogle
        }
    }

    @ViewBuilder private var methodsLine: some View {
        if !providerMethods.isEmpty {
            let list = methods.map { method in
                method.kind != .email && !method.email.isEmpty ? "\(methodName(method.kind)) (\(method.email))" : methodName(method.kind)
            }
            SettingsText(text: "\(strings.signInMethods): " + list.joined(separator: " · "), identifier: "sign-in-methods")
        }
        if isAppleRelay(email) { SettingsText(text: strings.relayNote, identifier: "relay-note") }
    }

    @ViewBuilder private var changeEmailHint: some View {
        if !providerMethods.isEmpty {
            let names = providerMethods.map { methodName($0.kind) }.joined(separator: model.lang == .sv ? " och " : " and ")
            SettingsText(text: isAppleRelay(email) ? strings.changeEmailRelay : strings.changeEmailProvider(names), identifier: "change-email-hint")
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

    // ── Colours (spec §9.3): the account's, so under Account here ─────────

    @ViewBuilder private var colours: some View {
        SettingsText(text: strings.coloursNote, kind: .small, identifier: "colours-note")
        SettingsButton(title: strings.coloursReset, identifier: "settings-reset-colours") {
            ColourPrefsModel.shared.reset()
            coloursReset = true
        }
        if coloursReset { SettingsText(text: strings.coloursResetDone, kind: .ok, identifier: "settings-reset-colours-done") }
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
        HStack(spacing: 8) {
            Text(strings.pageLayout)
                .font(.canvas(size: SettingsMetrics.text))
                .foregroundStyle(Color(LibraryMetrics.inkSoft))
                .frame(width: 96, alignment: .leading)
            choice(strings.pageLayoutHorizontal, on: importLayouts.layout == .horizontal, identifier: "settings-layout-horizontal") {
                importLayouts.set(.horizontal)
            }
            choice(strings.pageLayoutVertical, on: importLayouts.layout == .vertical, identifier: "settings-layout-vertical") {
                importLayouts.set(.vertical)
            }
        }
        SettingsText(text: strings.pageLayoutNote, kind: .small, identifier: "page-layout-note")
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
///
/// An account that uses Sign in with Apple proves it with Apple instead
/// (where this build offers Apple): the system's sheet signs in once more as
/// the same account, and its single-use authorization code goes with the
/// deletion for the server to revoke the sign-in at Apple (Apple's rule for
/// apps that offer Sign in with Apple). The code is held in memory only.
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
    /// Apple's single-use authorization code of the confirmation, for the
    /// server to revoke Sign in with Apple with. Memory only; never stored.
    @State private var appleCode: String?
    /// Confirmed with Apple instead of an emailed code.
    @State private var confirmedWithApple = false
    /// How often the server could not reach Apple (nothing deleted): once, try again; twice, "Delete anyway" (GDPR art. 17).
    @State private var appleFailures = 0

    private enum Step { case warn, code }

    private var email: String { model.state.user?.email ?? "" }
    private var appleWarning: Bool { apple ?? appleSubscriptionRunning(model.state.billing) }
    private var usesApple: Bool { model.identities?.contains { $0.provider == AuthProvider.apple.rawValue } ?? false }
    /// An account that uses Sign in with Apple confirms with Apple where this build offers it.
    private var withApple: Bool { usesApple && AppConfig.authProviders.contains(.apple) }

    var body: some View {
        SettingsText(text: strings.deleteText, identifier: "delete-text")
        // What this account shares goes for everyone (collaboration §8.4).
        if ShareModel.shared.on, let account = model.account {
            let owned = account.shared.ownedCounts.compactMap { id, people in account.library.get(id).map { (name: $0.name, people: people) } }
                .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
            if !owned.isEmpty {
                SettingsText(text: strings.deleteSharedIntro, kind: .error, identifier: "delete-shared-intro")
                ForEach(owned, id: \.name) { item in
                    SettingsText(text: "• \(item.name) — \(strings.peopleN(item.people))", identifier: "delete-shared-item")
                }
            }
        }
        if appleWarning {
            SettingsText(text: strings.deleteApple, kind: .error, identifier: "delete-apple-warning")
            SettingsRow {
                SettingsButton(title: strings.deleteManageApple, identifier: "delete-manage-apple") { Task { await PurchaseStore.shared.manage() } }
            }
        }
        if step == .warn, withApple { SettingsText(text: strings.deleteAppleStep, identifier: "delete-apple-step") }
        if usesApple, !withApple { SettingsText(text: strings.deleteAppleManual, identifier: "delete-apple-manual") }
        if step == .code {
            if confirmedWithApple {
                SettingsText(text: strings.deleteAppleReady, kind: .ok, identifier: "delete-apple-ready")
            } else {
                SettingsText(text: strings.deleteCodeStep(email), identifier: "delete-code-step")
                if !verified { SettingsField(label: strings.code, text: $code, code: true, identifier: "delete-code") }
            }
        }
        if appleFailures == 1 { SettingsText(text: strings.deleteAppleRetry, kind: .error, identifier: "delete-apple-retry") }
        if appleFailures >= 2 { SettingsText(text: strings.deleteAppleUnreachable, kind: .error, identifier: "delete-apple-unreachable") }
        if let error { SettingsText(text: error, kind: .error, identifier: "delete-error") }
        SettingsRow {
            if step == .warn {
                SettingsButton(title: strings.deleteExportFirst, identifier: "delete-export-first") { model.settings = .export }.disabled(busy)
                if withApple {
                    AppleSignInButton(type: .continue, identifier: "delete-apple", enabled: !busy, action: confirmWithApple)
                        .frame(width: 220, height: ProviderButtonMetrics.height)
                } else {
                    SettingsButton(title: busy ? strings.sending : strings.sendCode, kind: .danger, identifier: "delete-send-code", action: send).disabled(busy)
                }
            } else {
                SettingsButton(title: busy ? strings.deleting : strings.deleteConfirm, kind: .danger, identifier: "delete-confirm") { erase() }
                    .disabled(busy || (!verified && code.count != 6))
                if appleFailures >= 2 {
                    SettingsButton(title: strings.deleteAnyway, kind: .danger, identifier: "delete-anyway") { erase(skipAppleRevoke: true) }.disabled(busy)
                }
            }
            SettingsButton(title: strings.cancel, identifier: "delete-cancel") { model.settings = .account }.disabled(busy)
        }
        .task { if model.identities == nil { await model.loadIdentities() } }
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

    /// Sign in with Apple once more, as the same account: that proves it is
    /// the owner asking, and gives the code the server revokes with.
    private func confirmWithApple() {
        guard let auth = model.store?.auth, let user = model.state.user?.id else { return }
        busy = true
        error = nil
        Task {
            let (outcome, given) = await SocialSignIn.apple(auth: auth, expectedUserId: user)
            busy = false
            switch outcome {
            case .signedIn:
                appleCode = (given ?? "").isEmpty ? nil : given
                confirmedWithApple = true
                verified = true
                code = ""
                step = .code
            case .cancelled:
                break
            case .otherAccount:
                error = strings.signInOtherAccount
            case .failed(let message):
                let said = strings.authProblem(message)
                error = said == strings.offline ? said : strings.signInFailed(AuthProvider.apple.name)
            }
        }
    }

    private func erase(skipAppleRevoke: Bool = false) {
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
            var body: [String: Any] = ["acknowledge_apple": appleWarning, "confirm": true]
            if let appleCode { body["apple"] = ["client": "native", "code": appleCode] }
            if skipAppleRevoke { body["skip_apple_revoke"] = true }
            let result = await model.api.call("/api/account/delete", body)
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
            } else if result.json["step"] as? String == "apple" {
                // Apple could not be reached; nothing was deleted. The same press tries again (a code Apple
                // has already used is refused by Apple then, and the server deletes all the same).
                verified = true
                appleFailures += 1
            } else if result.error == "reauth_required" {
                // Too long ago: confirm again.
                verified = false
                confirmedWithApple = false
                appleCode = nil
                step = .warn
                error = strings.wrongCode
            } else {
                error = result.error == "offline" ? strings.offline : strings.notAvailable
                verified = true
            }
        }
    }
}
