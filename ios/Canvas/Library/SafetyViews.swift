// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import SwiftUI

/// What a report is about (spec/collaboration.md §13.1).
struct ReportTarget: Equatable, Identifiable {
    enum Kind: Equatable { case board, comment, user }

    let kind: Kind
    let boardId: String
    var itemId: String?
    /// The person the report names (Report user; the author of a comment, when known).
    var userId: String?
    var name: String?

    var id: String { "\(kind)-\(boardId)-\(itemId ?? "")-\(userId ?? "")" }
}

/// Someone about to be blocked (§13.2).
struct BlockTarget: Equatable {
    let userId: String
    let name: String
}

/// The app's side of reporting and blocking (§13): the report sheet, the
/// block question and what happens after. The store's part is CanvasStore's
/// Safety.swift. The twin of the web's share/ReportSheet.tsx.
@MainActor
final class SafetyModel: ObservableObject {
    static let shared = SafetyModel()

    @Published var report: ReportTarget?
    @Published var blockAsk: BlockTarget?

    private var strings: Strings { Strings.current }
    private var account: Account? { AppModel.shared.account }

    func ask(report target: ReportTarget) {
        report = target
        // What "Also block" needs to know: whether the person is blocked already.
        if target.userId != nil, let account { Task { _ = try? await account.blockedUsers() } }
    }

    func ask(block userId: String, name: String) {
        blockAsk = BlockTarget(userId: userId, name: name)
    }

    func isBlocked(_ userId: String) -> Bool { account?.blockedIds.contains(userId) == true }

    /// Block without asking (the question was asked, or Also block after a report).
    func block(_ target: BlockTarget) async -> Bool {
        guard let account else { return false }
        do {
            try await account.block(target.userId)
        } catch {
            ShareModel.shared.show(strings.blockFailed)
            return false
        }
        ShareModel.shared.sheet = nil
        ShareModel.shared.show(strings.blockedToast(target.name))
        return true
    }
}

/// The report sheet (§13.1): a reason, optional details, Send; then thanks
/// and, when it names a person not blocked yet, Also block {name}.
struct ReportSheet: View {
    let target: ReportTarget
    @ObservedObject private var safety = SafetyModel.shared
    @State private var reason: ReportReason?
    @State private var details = ""
    @State private var error: String?
    @State private var busy = false
    @State private var sent = false
    @State private var blocked = false
    private var strings: Strings { Strings.current }

    private var title: String {
        switch target.kind {
        case .board: return strings.reportBoardTitle
        case .comment: return strings.reportCommentTitle
        case .user: return strings.reportUserTitle(target.name ?? strings.someone)
        }
    }

    var body: some View {
        LibraryModal(title: title, identifier: "report-sheet", onClose: close) {
            if sent { thanks } else { form }
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(ReportReason.allCases, id: \.self) { option in
                    Button { reason = option } label: {
                        HStack(spacing: 10) {
                            Image(systemName: reason == option ? "largecircle.fill.circle" : "circle")
                                .font(.system(size: 18))
                                .foregroundStyle(Color(reason == option ? Tokens.Color.accentBase : LibraryMetrics.inkSoft))
                            Text(strings.reportReason(option))
                                .font(.canvas(size: Tokens.Font.Size.body, weight: .bold))
                                .foregroundStyle(Color(LibraryMetrics.ink))
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: 36)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PlainPress())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(strings.reportReason(option))
                    .accessibilityIdentifier("report-reason-\(option.rawValue)")
                    .accessibilityValue(reason == option ? "selected" : "")
                    .accessibilityAddTraits(reason == option ? .isSelected : [])
                }
            }
            Text(strings.reportDetails)
                .font(.canvas(size: 13, weight: .bold))
                .foregroundStyle(Color(LibraryMetrics.inkSoft))
            SwiftUI.TextEditor(text: Binding(get: { details }, set: { details = String($0.prefix(REPORT_DETAILS_MAX)) }))
                .font(.canvas(size: Tokens.Font.Size.body))
                .foregroundStyle(Color(LibraryMetrics.ink))
                .scrollContentBackground(.hidden)
                .frame(height: 96)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: Tokens.Radius.control).strokeBorder(Color(LibraryMetrics.line), lineWidth: 1))
                .accessibilityLabel(strings.reportDetails)
                .accessibilityIdentifier("report-details")
            if let error {
                Text(error)
                    .font(.canvas(size: 13.6, weight: .bold))
                    .foregroundStyle(Color(Tokens.Color.libraryDanger))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("report-error")
            }
            DialogActions {
                LibraryButton(kind: .secondary, title: strings.cancel, identifier: "report-cancel", action: close)
                LibraryButton(kind: .primary, title: strings.reportSend, identifier: "report-send", action: send)
                    .disabled(reason == nil || busy)
            }
        }
    }

    private var thanks: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(strings.reportSent)
                .font(.canvas(size: Tokens.Font.Size.body))
                .foregroundStyle(Color(LibraryMetrics.ink))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("report-sent")
            DialogActions {
                if let user = target.userId, !blocked, !safety.isBlocked(user) {
                    LibraryButton(kind: .secondary, title: strings.reportAlsoBlock(target.name ?? strings.someone), identifier: "report-also-block") {
                        guard !busy else { return }
                        busy = true
                        Task {
                            if await safety.block(BlockTarget(userId: user, name: target.name ?? strings.someone)) {
                                blocked = true
                                close()
                            }
                            busy = false
                        }
                    }
                }
                LibraryButton(kind: .primary, title: strings.reportDone, identifier: "report-done", action: close)
            }
        }
    }

    private func close() { safety.report = nil }

    private func send() {
        guard let reason, !busy, let account = AppModel.shared.account else { return }
        busy = true
        error = nil
        let report = AbuseReport(boardId: target.boardId, itemId: target.itemId, reportedUserId: target.userId, reason: reason, details: details)
        Task {
            switch await account.report(report) {
            case .sent: sent = true
            case .offline: error = strings.reportOffline
            case .rateLimited: error = strings.reportRateLimited
            case .failed: error = strings.reportFailed
            }
            busy = false
        }
    }
}

/// "Block {name}?" (§13.2).
struct BlockConfirm: View {
    let target: BlockTarget
    @ObservedObject private var safety = SafetyModel.shared
    @State private var busy = false
    private var strings: Strings { Strings.current }

    var body: some View {
        LibraryModal(title: strings.blockTitle(target.name), identifier: "block-confirm", onClose: { safety.blockAsk = nil }) {
            DialogText(text: strings.blockText)
            DialogActions {
                LibraryButton(kind: .secondary, title: strings.cancel, identifier: "block-cancel") { safety.blockAsk = nil }
                LibraryButton(kind: .destructive, title: strings.block, identifier: "block-confirm-button") {
                    guard !busy else { return }
                    busy = true
                    Task {
                        _ = await safety.block(target)
                        safety.blockAsk = nil
                        busy = false
                    }
                }
                .disabled(busy)
            }
        }
    }
}

/// Settings → Account → Blocked users (§13.2): each with Unblock.
struct BlockedUsersSection: View {
    let strings: Strings
    @State private var list: [BlockedUser]?
    @State private var busy = false
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(strings.blockedUsers)
                .font(.canvas(size: SettingsMetrics.text))
                .foregroundStyle(Color(LibraryMetrics.inkSoft))
            if failed {
                Text(strings.blockedListFailed)
                    .font(.canvas(size: 12.5, weight: .bold))
                    .foregroundStyle(Color(Tokens.Color.libraryDanger))
                    .accessibilityIdentifier("blocked-error")
            }
            if let list {
                if list.isEmpty {
                    Text(strings.blockedEmpty)
                        .font(.canvas(size: 12.5))
                        .foregroundStyle(Color(LibraryMetrics.inkSoft))
                        .accessibilityIdentifier("blocked-empty")
                }
                ForEach(list) { person in
                    HStack(spacing: 8) {
                        InitialsAvatar(name: person.displayName ?? "?", colour: person.colour, size: 22)
                        Text(person.displayName ?? strings.formerMember)
                            .font(.canvas(size: SettingsMetrics.text, weight: .bold))
                            .foregroundStyle(Color(LibraryMetrics.ink))
                            .accessibilityIdentifier("blocked-name")
                        Spacer(minLength: 0)
                        SettingsButton(title: strings.unblock, kind: .link, identifier: "blocked-unblock") { unblock(person.userId) }
                            .disabled(busy)
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("blocked-user")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("blocked-users")
        .task { await load() }
    }

    private func load() async {
        guard let account = AppModel.shared.account else { return }
        do {
            list = try await account.blockedUsers()
            failed = false
        } catch {
            failed = true
            list = list ?? []
        }
    }

    private func unblock(_ user: String) {
        guard let account = AppModel.shared.account else { return }
        busy = true
        Task {
            do {
                try await account.unblock(user)
                list?.removeAll { $0.userId == user }
                failed = false
            } catch {
                failed = true
            }
            busy = false
        }
    }
}
