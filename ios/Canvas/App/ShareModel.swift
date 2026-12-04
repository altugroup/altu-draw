// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import SwiftUI

/// What the share dialog is open on.
struct ShareTarget: Equatable, Identifiable {
    let id: String
    let kind: LibraryKind
    let title: String
}

/// The app's side of shared boards and folders (spec/collaboration.md): the
/// share dialog, the profile prompt, opening links (kept in memory until the
/// person has signed in, §1.4), the "You need access" pages and toasts. The
/// store's part is CanvasStore (SharedStore, AccountSharing).
@MainActor
final class ShareModel: ObservableObject {
    static let shared = ShareModel()

    @Published var sheet: ShareTarget?
    @Published var askingProfile = false
    /// Why a link did not open (§1.4).
    @Published var problem: LinkOutcome?
    /// The open board this account lost (§8.1).
    @Published var lost: String?
    @Published var toast: String?
    /// The Shared with me page's order, remembered on the device (§1.9).
    @Published var sort: SharedSort = SharedSort(rawValue: UserDefaults.standard.string(forKey: SharedSort.storageKey) ?? "") ?? .lastOpened {
        didSet { UserDefaults.standard.set(sort.rawValue, forKey: SharedSort.storageKey) }
    }
    /// A link opened while signed out.
    @Published private(set) var pendingLink: SharedLink?
    private var afterProfile: (() -> Void)?
    private weak var account: Account?
    private var toastTask: Task<Void, Never>?

    private var model: AppModel { AppModel.shared }
    private var strings: Strings { Strings.current }

    /// Every sharing control shows only when the server has sharing on (§2.13).
    var on: Bool { model.account?.sharingConfig.sharingEnabled == true }

    func accountChanged(_ next: Account?) {
        guard next !== account else { return }
        account = next
        next?.onNotice = { [weak self] notice in self?.notice(notice) }
        if next != nil, let link = pendingLink {
            pendingLink = nil
            open(link)
        }
        if next == nil {
            sheet = nil
            problem = nil
            lost = nil
        }
    }

    private func notice(_ notice: ShareNotice) {
        switch notice {
        case .ownerOnly: show(strings.ownerOnly)
        case .accessLost(let id): if model.route == .board(id) { lost = id }
        }
    }

    func show(_ text: String) {
        toast = text
        toastTask?.cancel()
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    // ── Links (§1.2, §1.4, §1.8) ────────────────────────────────────────

    func open(_ url: URL) {
        guard let link = parseItemUrl(url) else { return }
        guard account != nil else {
            pendingLink = link
            return
        }
        open(link)
    }

    func open(_ link: SharedLink) {
        guard let account else {
            pendingLink = link
            return
        }
        Task {
            let outcome = await account.openLink(link)
            switch outcome {
            case .open(.board, let id):
                requireProfile { self.model.route = .board(id) }
            case .open(.folder, let id):
                model.route = account.library.get(id) != nil ? .library(folder: id, trash: false) : .shared(folder: id)
            case .profileRequired:
                requireProfile { self.open(link) }
            default:
                problem = outcome
            }
        }
    }

    // ── The profile (§1.4 step 2) ───────────────────────────────────────

    /// Ask for a display name first when the account has no profile yet.
    func requireProfile(_ then: @escaping () -> Void) {
        guard on, let account, account.needsProfile else { return then() }
        afterProfile = then
        askingProfile = true
    }

    func saveProfile(_ name: String, _ colour: Int) async -> Bool {
        guard let account, let clean = cleanDisplayName(name) else { return false }
        do {
            try await account.saveProfile(Profile(displayName: clean, colour: colour))
        } catch {
            show(strings.shareFailed)
            return false
        }
        askingProfile = false
        let next = afterProfile
        afterProfile = nil
        next?()
        return true
    }

    func cancelProfile() {
        askingProfile = false
        afterProfile = nil
    }

    // ── Sharing (§1.6, §3.1) ────────────────────────────────────────────

    /// The owner's Share button: the paywall for an account without Plus
    /// that does not share this yet (§3.1), else the dialog. The profile is
    /// asked for when the server answers `profile_required` (§2.1).
    func share(_ target: ShareTarget) {
        if let billing = model.state.billing, billing.billing_enabled, !billing.entitled, account?.boardIsShared(target.id) != true {
            model.openPaywall(.sharing)
            return
        }
        sheet = target
    }
}
