// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import SwiftUI

/// One board from the library, or one shared with this account, open for
/// drawing. The twin of web/src/app/_components/library/CanvasPage.tsx and,
/// for shared boards, share/SharedCanvas.tsx (spec/collaboration.md §1.4, §8).
struct BoardPage: View {
    let id: String
    @ObservedObject private var model = AppModel.shared
    @ObservedObject private var share = ShareModel.shared
    @State private var loaded: Board?
    @State private var problem: String?
    @State private var release: (() -> Void)?
    @State private var busy = false
    private let strings = Strings.current

    /// The board as the page shows it: the account's own, or a shared one.
    private struct Opened: Equatable {
        let title: String
        /// Where "All boards" goes.
        let back: Route
        let shared: Bool
    }

    var body: some View {
        let _ = model.libraryTick
        let opened = resolve()
        Group {
            if share.lost == id {
                // SharedOverlays shows "You no longer have access".
                Color(Tokens.Color.libraryBackground).ignoresSafeArea()
            } else if let opened {
                if let loaded, let account = model.account {
                    BoardScreen(
                        session: BoardSession(
                            title: opened.title, board: loaded, files: AccountFileStore(account.files), stickers: AccountStickers(account.stickers),
                            link: BoardLink(boards: account.boards, id: id, live: account.live, comments: account.comments)
                        ),
                        onClose: { model.route = opened.back },
                        // Read-only on the free plan (spec §17.8), or a shared board
                        // this account may not change now, as the server last said.
                        readOnly: account.isReadOnlyBoard(id),
                        // Saves the server refused for that reason: they are on this device only.
                        unsynced: !opened.shared && model.state.failed > 0 && account.unsyncedReadOnly(id),
                        shared: chrome(account, opened)
                    )
                } else if let problem {
                    NoticePage(title: "This board can't be opened right now", text: problem, link: strings.allBoards) {
                        model.route = opened.back
                    }
                } else {
                    Color.black.ignoresSafeArea()
                }
            } else {
                missing
            }
        }
        // Open the board for as long as it's on screen: the device's copy
        // first, then other devices' changes as the store finds them.
        .task(id: opened != nil) {
            letGo()
            guard opened != nil, let account = model.account else {
                // A board made on another device that this one has not heard of yet.
                await model.account?.refreshShares()
                return
            }
            let handle = account.boards.open(id)
            release = handle.release
            // Shared boards: what the server allows now, the first open, and the live channel.
            if opened?.shared == true {
                Task {
                    await account.checkAccess(id)
                    await account.shared.opened(id)
                }
            }
            account.live.open(id)
            do {
                let board = try await handle.board.value
                if !Task.isCancelled { loaded = board }
            } catch {
                if !Task.isCancelled { problem = (error as? BoardUnavailable)?.message ?? "This board could not be opened." }
            }
        }
        .onDisappear(perform: letGo)
    }

    private func resolve() -> Opened? {
        guard let account = model.account else { return nil }
        if let item = account.library.get(id), item.kind == .canvas {
            return Opened(title: item.name, back: .library(folder: item.parentId, trash: false), shared: false)
        }
        let shared: SharedStore = account.shared
        let row = shared.row(id)
        let entry = shared.entry(id)
        guard row?.kind == .canvas || entry?.kind == .canvas || (row == nil && entry == nil && shared.lastAccess(id).map { $0.state != .gone } == true)
        else { return nil }
        let title = row?.name ?? shared.lastAccess(id)?.title ?? entry?.title ?? ""
        let parent = row?.parent_id.flatMap { shared.row($0) != nil || shared.entry($0) != nil ? $0 : nil }
        return Opened(title: title, back: .shared(folder: parent), shared: true)
    }

    @ViewBuilder
    private var missing: some View {
        let library = model.account?.library
        let deleted = library?.isDeleted(id) ?? false
        let sharing = share.on
        // Until the library (and, with sharing on, Shared with me) has been
        // read from the server once, "not found" is not known yet.
        if !deleted && (library?.synced != true || (sharing && model.account?.shared.synced != true)) && model.state.blocked == nil {
            Color(Tokens.Color.libraryBackground).ignoresSafeArea()
        } else if sharing && !deleted && model.state.blocked == nil {
            // With sharing on, a board this account cannot reach may be someone
            // else's: "You need access" (collaboration §1.4).
            NoticePage(title: strings.needAccessTitle, text: strings.needAccessText, link: strings.allBoards) { model.route = .home }
        } else {
            NoticePage(
                title: deleted ? "This board was deleted" : "Board not found",
                text: deleted
                    ? "It was deleted here or on another of your devices."
                    : model.state.blocked != nil
                        ? "This device has no copy of it. Connect to the internet and open it again."
                        : "It is not in your account. It may belong to another account.",
                link: strings.allBoards
            ) { model.route = .home }
        }
    }

    // ── A shared board's Share button, banner and chip (§1.6, §3.2, §8.2) ──

    private func chrome(_ account: Account, _ opened: Opened) -> BoardShareChrome? {
        guard share.on else { return nil }
        let button = AnyView(
            IconButton(icon: .circleUser, label: strings.share, identifier: "share-button") {
                let target = ShareTarget(id: id, kind: .canvas, title: opened.title)
                if opened.shared { share.sheet = target } else { share.share(target) }
            }
        )
        guard opened.shared else { return BoardShareChrome(extra: button) }
        let shared: SharedStore = account.shared
        let access = shared.lastAccess(id)
        let paused = shared.paused(id)
        let viewer = shared.role(id) == .viewer
        let setAside = shared.hasSetAside(id)
        let liveFull = access?.liveEligible == false
        let readOnly = account.isReadOnlyBoard(id)
        // Past the live-editor limit (§6.1): watching until someone leaves.
        let watching = !paused && !viewer && account.live.overLimit(id)
        let notice: AnyView? = readOnly || setAside || liveFull
            ? AnyView(
                Group {
                    if paused { Text(strings.pausedNotice) } else if viewer { Text(strings.viewerNotice) } else if watching {
                        Text(strings.editorLimit(account.live.editors(id))).accessibilityIdentifier("share-editor-limit")
                    }
                    if setAside { Text(strings.setAsideNotice).accessibilityIdentifier("share-set-aside") }
                    if liveFull { Text(strings.liveLimitNotice(account.sharingConfig.shareMaxMembers ?? 30)) }
                    if setAside || paused || viewer {
                        Button { copy(save: setAside) } label: {
                            Text(setAside ? strings.saveAsCopy : strings.duplicateToMine)
                                .font(.canvas(size: ToolbarMetrics.triggerFont, weight: .bold))
                                .foregroundStyle(Color(Tokens.Color.white))
                                .padding(.horizontal, ToolbarMetrics.textButtonPadding)
                                .frame(minHeight: Tokens.Size.toolbarButton)
                                .background(RoundedRectangle(cornerRadius: Tokens.Radius.control).fill(Color(Tokens.Color.statusDanger)))
                        }
                        .buttonStyle(PlainPress())
                        .disabled(busy)
                        .accessibilityIdentifier("share-duplicate")
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            )
            : nil
        return BoardShareChrome(extra: button, notice: notice, readOnlyLabel: paused ? strings.pausedChip : watching ? strings.watchingChip : strings.viewOnlyChip)
    }

    private func copy(save: Bool) {
        guard let account = model.account, !busy else { return }
        busy = true
        Task {
            let outcome = save
                ? await account.saveAsCopy(id) { strings.copyName($0) }
                : await account.duplicateToMine(id) { strings.copyName($0) }
            busy = false
            switch outcome {
            case .done(let copy): model.route = .board(copy)
            case .paywall: model.openPaywall(.canvases)
            case .failed: share.show(strings.shareFailed)
            }
        }
    }

    private func letGo() {
        model.account?.live.close(id)
        release?()
        release = nil
        loaded = nil
        problem = nil
    }
}
