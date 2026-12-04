// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import SwiftUI
import UIKit

/// The share dialog (spec/collaboration.md §1.6, §1.8): for the owner,
/// people by email with roles, invites, general access, the link and the
/// invite message; for a member, the people with access, read only. The
/// twin of the web's ShareDialog.tsx.
struct ShareDialog: View {
    let target: ShareTarget
    let onClose: () -> Void
    @ObservedObject private var model = AppModel.shared
    @ObservedObject private var share = ShareModel.shared
    @State private var people: [SharePerson] = []
    @State private var link: LinkSharing?
    @State private var email = ""
    @State private var role: ShareRole = .editor
    @State private var error: String?
    @State private var busy = false
    @State private var confirm: Confirm?
    @State private var lastInvited: String?
    @State private var suggestions: [(email: String, displayName: String?)] = []
    private let strings = Strings.current

    private enum Confirm: Equatable {
        case link(mode: String, role: ShareRole, text: String)
        case reset
    }

    private var account: Account? { model.account }
    private var owner: Bool { account?.library.get(target.id) != nil }
    private var paused: Bool {
        guard owner, let billing = model.state.billing else { return false }
        return billing.billing_enabled && !billing.entitled
    }

    var body: some View {
        let direct = people.filter { $0.role != .owner && $0.via == nil }
        let inherited = people.filter { $0.role != .owner && $0.via != nil }
        let ownerRow = people.first { $0.role == .owner }
        let title = owner ? (target.kind == .folder ? strings.shareFolderTitle(target.title) : strings.shareTitle(target.title)) : strings.peopleWithAccess
        LibraryModal(title: title, identifier: "share-dialog", onClose: onClose) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if paused { pausedNote }
                    if owner { addPeople }
                    if let error {
                        Text(error)
                            .font(.canvas(size: 13.6, weight: .bold))
                            .foregroundStyle(Color(Tokens.Color.libraryDanger))
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("share-error")
                    }
                    section(strings.peopleWithAccess)
                    personRow(ownerRow, isOwnerRow: true)
                    ForEach(direct) { personRow($0) }
                    if owner {
                        note(strings.peopleCount(direct.count, account?.sharingConfig.shareMaxMembers))
                            .accessibilityIdentifier("share-count")
                    }
                    ForEach(groups(inherited), id: \.0) { group in
                        section(strings.fromFolder(group.1))
                        ForEach(group.2) { personRow($0, readOnly: true) }
                    }
                    if owner, let link { generalAccess(link, direct: direct) }
                    if let confirm { confirmBox(confirm) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 420)
            .scrollBounceBehavior(.basedOnSize)
            actions
        }
        .task { await load() }
        .task(id: email) { await suggest() }
    }

    // ── Parts ───────────────────────────────────────────────────────────

    private func section(_ text: String) -> some View {
        Text(text)
            .font(.canvas(size: 13.6, weight: .heavy))
            .foregroundStyle(Color(LibraryMetrics.ink))
            .padding(.top, 6)
            .accessibilityAddTraits(.isHeader)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.canvas(size: 12.8))
            .foregroundStyle(Color(LibraryMetrics.inkSoft))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var pausedNote: some View {
        VStack(alignment: .leading, spacing: 8) {
            note(strings.sharingPausedOwner)
            LibraryButton(kind: .primary, title: strings.subscribe, identifier: "share-subscribe") { model.openPaywall(.sharing) }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: Tokens.Radius.control).fill(Color(LibraryMetrics.badgeFill)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("share-paused")
    }

    private var addPeople: some View {
        VStack(alignment: .leading, spacing: 8) {
            section(strings.addPeople)
            if target.kind == .folder { note(strings.folderAddNote) }
            HStack(spacing: 8) {
                FocusedField(
                    text: $email, placeholder: strings.addPeopleField, keyboard: .emailAddress, content: .emailAddress, focus: false,
                    label: strings.addPeopleField, identifier: "share-email", onSubmit: { invite(email) }
                )
                .frame(height: 36)
                .padding(.horizontal, 10)
                .background(RoundedRectangle(cornerRadius: Tokens.Radius.control).strokeBorder(Color(LibraryMetrics.line), lineWidth: 1))
                .disabled(paused)
                rolePicker(role, identifier: "share-role", disabled: paused) { role = $0 }
                LibraryButton(kind: .primary, title: strings.invite, identifier: "share-invite") { invite(email) }
                    .disabled(paused || busy || email.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if !suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(suggestions, id: \.email) { row in
                        Button { invite(row.email) } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(row.displayName ?? row.email).font(.canvas(size: Tokens.Font.Size.body, weight: .bold))
                                if row.displayName != nil { Text(row.email).font(.canvas(size: 12.8)).foregroundStyle(Color(LibraryMetrics.inkSoft)) }
                            }
                            .foregroundStyle(Color(LibraryMetrics.ink))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PlainPress())
                        .accessibilityIdentifier("share-suggestion")
                    }
                }
                .background(RoundedRectangle(cornerRadius: Tokens.Radius.control).strokeBorder(Color(LibraryMetrics.line), lineWidth: 1))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("share-suggestions")
            }
        }
    }

    private func rolePicker(_ value: ShareRole, identifier: String, disabled: Bool, _ change: @escaping (ShareRole) -> Void) -> some View {
        Menu {
            Button(strings.canEdit) { change(.editor) }
            Button(strings.canView) { change(.viewer) }
        } label: {
            HStack(spacing: 4) {
                Text(strings.roleName(value)).font(.canvas(size: 13.6, weight: .bold)).lineLimit(1)
                IconGlyph(icon: .chevronDown, size: 14)
            }
            .foregroundStyle(Color(LibraryMetrics.ink))
            .padding(.horizontal, 8)
            .frame(minHeight: 32)
            .fixedSize()
        }
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1)
        .accessibilityLabel(strings.roleName(value))
        .accessibilityIdentifier(identifier)
        .accessibilityValue(value.rawValue)
    }

    @ViewBuilder
    private func personRow(_ row: SharePerson?, isOwnerRow: Bool = false, readOnly: Bool = false) -> some View {
        let invited = row?.status == "invited"
        let name: String = isOwnerRow
            ? (owner ? strings.youOwner : "\(row?.displayName ?? strings.someone) · \(strings.owner)")
            : invited ? strings.invited : (row?.displayName ?? strings.someone)
        let subs = [owner ? row?.email : nil, row?.source == "link" ? strings.joinedWithLink : nil].compactMap { $0 }
        let shownRole: ShareRole = row?.role == .owner || row == nil ? .editor : row!.role
        let manage = owner && !readOnly && !isOwnerRow
        HStack(spacing: 10) {
            InitialsAvatar(name: invited ? nil : row?.displayName, colour: row?.colour, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.canvas(size: Tokens.Font.Size.body, weight: .bold)).foregroundStyle(Color(LibraryMetrics.ink)).lineLimit(1)
                if !subs.isEmpty {
                    Text(subs.joined(separator: " · ")).font(.canvas(size: 12.8)).foregroundStyle(Color(LibraryMetrics.inkSoft)).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if !isOwnerRow, let row {
                if manage, let user = row.userId {
                    rolePicker(shownRole, identifier: "share-member-role", disabled: busy || paused) { next in
                        run {
                            try await account?.remote.setMemberRole(target.id, user, next)
                            // A courtesy: the member re-reads their access at once (collaboration §4.3).
                            await account?.kick(target.id, userId: user, reason: "role")
                        }
                    }
                    textButton(strings.remove, identifier: "share-remove") {
                        run {
                            try await account?.remote.removeMember(target.id, user)
                            await account?.kick(target.id, userId: user, reason: "removed")
                        }
                    }
                } else {
                    note(strings.roleName(shownRole))
                }
                if manage, invited, let address = row.email {
                    textButton(strings.resend, identifier: "share-resend", disabled: paused) {
                        run { _ = try await account?.remote.inviteToNode(target.id, address, shownRole) }
                    }
                    textButton(strings.copyInvite, identifier: "share-copy-invite-row") { copyInvite(address) }
                }
                if manage, row.userId == nil, let invite = row.inviteId {
                    textButton(strings.cancelInvite, identifier: "share-cancel-invite") { run { try await account?.remote.cancelInvite(invite) } }
                }
            }
            safetyButtons(row)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(isOwnerRow ? "share-owner" : "share-person")
        .accessibilityValue(row?.status ?? "")
    }

    /// Report user… and Block user (collaboration §13): anyone listed but this account and invites.
    @ViewBuilder
    private func safetyButtons(_ row: SharePerson?) -> some View {
        if let row, let user = row.userId, user != account?.user.id, row.status != "invited" {
            let shown = row.displayName ?? strings.someone
            // A report needs a board (§13.3): not offered in a folder's dialog.
            if target.kind == .canvas {
                textButton(strings.reportUserAction, identifier: "people-report") {
                    SafetyModel.shared.ask(report: ReportTarget(kind: .user, boardId: target.id, userId: user, name: shown))
                }
            }
            textButton(strings.blockUserAction, identifier: "people-block") { SafetyModel.shared.ask(block: user, name: shown) }
        }
    }

    private func textButton(_ title: String, identifier: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.canvas(size: 12.8, weight: .bold)).foregroundStyle(Color(Tokens.Color.accentBase)).lineLimit(1).fixedSize()
                .frame(minHeight: 32).contentShape(Rectangle())
        }
        .buttonStyle(PlainPress())
        .disabled(busy || disabled)
        .opacity(busy || disabled ? 0.5 : 1)
        .accessibilityIdentifier(identifier)
    }

    private func generalAccess(_ link: LinkSharing, direct: [SharePerson]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            section(strings.generalAccess)
            HStack(spacing: 8) {
                Menu {
                    Button(strings.restricted) { changeAccess("restricted", link.role, link: link, direct: direct) }
                    Button(strings.anyoneWithLink) { changeAccess("link", link.role, link: link, direct: direct) }.disabled(paused)
                } label: {
                    HStack(spacing: 4) {
                        Text(link.anyoneWithLink ? strings.anyoneWithLink : strings.restricted).font(.canvas(size: 13.6, weight: .bold))
                        IconGlyph(icon: .chevronDown, size: 14)
                    }
                    .foregroundStyle(Color(LibraryMetrics.ink))
                    .padding(.horizontal, 8)
                    .frame(minHeight: 32)
                }
                .disabled(busy)
                .accessibilityIdentifier("share-general")
                .accessibilityValue(link.mode)
                if link.anyoneWithLink {
                    rolePicker(link.role, identifier: "share-link-role", disabled: busy || paused) {
                        changeAccess("link", $0, link: link, direct: direct)
                    }
                }
            }
            note(link.anyoneWithLink ? strings.anyoneText : strings.restrictedText)
        }
    }

    private func confirmBox(_ confirm: Confirm) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            note(confirm == .reset ? strings.resetLinkText : { if case .link(_, _, let text) = confirm { return text } else { return "" } }())
            HStack(spacing: 8) {
                LibraryButton(kind: .secondary, title: strings.cancel, identifier: "share-confirm-cancel") { self.confirm = nil }
                LibraryButton(kind: .primary, title: confirm == .reset ? strings.resetLink : strings.continueLabel, identifier: "share-confirm-ok") {
                    self.confirm = nil
                    switch confirm {
                    case .reset: run { _ = try await account?.remote.resetLink(target.id) }
                    case .link(let mode, let role, _): run { _ = try await account?.remote.setLinkAccess(target.id, mode, role) }
                    }
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: Tokens.Radius.control).fill(Color(LibraryMetrics.badgeFill)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("share-confirm")
    }

    private var actions: some View {
        DialogActions {
            if owner {
                LibraryButton(kind: .secondary, title: strings.resetLink, identifier: "share-reset") { confirm = .reset }
                    .disabled(busy || link == nil)
                LibraryButton(kind: .secondary, title: strings.copyInvite, identifier: "share-copy-invite") {
                    if let address = normaliseEmail(email) ?? lastInvited { copyInvite(address) }
                }
                .disabled(lastInvited == nil && normaliseEmail(email) == nil)
            }
            LibraryButton(kind: .secondary, title: strings.copyLink, identifier: "share-copy-link") { copyLink() }
                .disabled(owner && link == nil)
            LibraryButton(kind: .primary, title: strings.close, identifier: "share-close", action: onClose)
        }
    }

    // ── Work ────────────────────────────────────────────────────────────

    private func groups(_ rows: [SharePerson]) -> [(String, String, [SharePerson])] {
        var order: [String] = []
        var named: [String: (String, [SharePerson])] = [:]
        for row in rows {
            guard let via = row.via else { continue }
            if named[via] == nil {
                order.append(via)
                named[via] = (row.viaName ?? "", [])
            }
            named[via]?.1.append(row)
        }
        return order.map { ($0, named[$0]!.0, named[$0]!.1) }
    }

    private func load() async {
        guard let remote = account?.remote else { return }
        do {
            people = try await remote.nodePeople(target.id)
            if owner { link = try await remote.getSharing(target.id) }
        } catch {
            self.error = problemText(error)
        }
    }

    private func suggest() async {
        let typed = email.trimmingCharacters(in: .whitespaces)
        guard owner, !typed.isEmpty, !typed.contains(","), let remote = account?.remote else {
            suggestions = []
            return
        }
        try? await Task.sleep(nanoseconds: 150_000_000)
        guard !Task.isCancelled, let rows = try? await remote.shareSuggestions(typed) else { return }
        suggestions = rows.filter { $0.email != typed.lowercased() }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                try await work()
                await load()
                await account?.refreshShares()
            } catch {
                switch ShareError.of(error) {
                case .profileRequired: share.requireProfile {}
                case .planRequired: model.openPaywall(.sharing)
                default: self.error = problemText(error)
                }
            }
        }
    }

    private func invite(_ address: String) {
        guard let normal = normaliseEmail(address) else {
            error = strings.badAddress
            return
        }
        let as_ = role
        run {
            _ = try await account?.remote.inviteToNode(target.id, normal, as_)
            lastInvited = normal
            email = ""
            suggestions = []
        }
    }

    private func changeAccess(_ mode: String, _ next: ShareRole, link: LinkSharing, direct: [SharePerson]) {
        let linkMembers = direct.filter { $0.source == "link" && $0.userId != nil }.count
        let losing = mode == "restricted" && link.anyoneWithLink
        let lowering = mode == "link" && link.anyoneWithLink && link.role == .editor && next == .viewer
        if (losing || lowering) && linkMembers > 0 {
            confirm = .link(mode: mode, role: next, text: losing ? strings.linkMembersLose(linkMembers) : strings.linkMembersViewOnly(linkMembers))
            return
        }
        run { _ = try await account?.remote.setLinkAccess(target.id, mode, next) }
    }

    private func url(withKey: Bool) -> String {
        let origin = AppConfig.webBaseURL?.absoluteString ?? ""
        return itemUrl(origin, SharedLink(kind: target.kind == .folder ? .folder : .board, id: target.id, key: withKey ? link?.key : nil))
    }

    private func copyLink() {
        UIPasteboard.general.string = url(withKey: owner)
        share.show(strings.linkCopied)
    }

    private func copyInvite(_ address: String) {
        UIPasteboard.general.string = strings.inviteMessage(address, url(withKey: false))
        share.show(strings.inviteCopied)
    }

    private func problemText(_ error: Error) -> String {
        if let remote = error as? RemoteError, remote.code == "22023" { return strings.badAddress }
        switch ShareError.of(error) {
        case .offline: return strings.shareOffline
        case .disabled: return strings.disabledText
        case .full: return strings.boardFull(account?.sharingConfig.shareMaxMembers ?? 30)
        case .rateLimited: return strings.inviteLimited
        default: return strings.shareFailed
        }
    }
}
