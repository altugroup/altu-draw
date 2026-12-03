// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import SwiftUI

/// One board from the library, open for drawing. The twin of
/// web/src/app/_components/library/CanvasPage.tsx.
struct BoardPage: View {
    let id: String
    @ObservedObject private var model = AppModel.shared
    @State private var loaded: Board?
    @State private var problem: String?
    @State private var release: (() -> Void)?

    var body: some View {
        let _ = model.libraryTick
        let library = model.account?.library
        let item = library?.get(id).flatMap { $0.kind == .canvas ? $0 : nil }
        Group {
            if let item {
                if let loaded, let account = model.account {
                    BoardScreen(
                        session: BoardSession(
                            title: item.name, board: loaded, files: AccountFileStore(account.files), stickers: AccountStickers(account.stickers),
                            link: BoardLink(boards: account.boards, id: id)
                        ),
                        onClose: { model.route = .library(folder: item.parentId, trash: false) },
                        // Read-only on the free plan (spec §17.8), as the server last said.
                        readOnly: account.billing.isReadOnly(id),
                        // Saves the server refused for that reason: they are on this device only.
                        unsynced: model.state.failed > 0 && account.unsyncedReadOnly(id)
                    )
                } else if let problem {
                    NoticePage(title: "This board can't be opened right now", text: problem, link: "All boards") {
                        model.route = .library(folder: item.parentId, trash: false)
                    }
                } else {
                    Color.black.ignoresSafeArea()
                }
            } else {
                let deleted = library?.isDeleted(id) ?? false
                // Until the library has been read from the server once, "not
                // found" is not known yet.
                if !deleted && library?.synced != true && model.state.blocked == nil {
                    Color(Tokens.Color.libraryBackground).ignoresSafeArea()
                } else {
                    NoticePage(
                        title: deleted ? "This board was deleted" : "Board not found",
                        text: deleted
                            ? "It was deleted here or on another of your devices."
                            : model.state.blocked != nil
                                ? "This device has no copy of it. Connect to the internet and open it again."
                                : "It is not in your account. It may belong to another account.",
                        link: "All boards"
                    ) { model.route = .home }
                }
            }
        }
        // Open the board for as long as it's on screen: the device's copy
        // first, then other devices' changes as the store finds them.
        .task(id: item != nil) {
            letGo()
            guard item != nil, let boards = model.account?.boards else {
                // A board made on another device that this one has not heard of yet.
                try? await model.account?.library.refresh()
                return
            }
            let opened = boards.open(id)
            release = opened.release
            do {
                let board = try await opened.board.value
                if !Task.isCancelled { loaded = board }
            } catch {
                if !Task.isCancelled { problem = (error as? BoardUnavailable)?.message ?? "This board could not be opened." }
            }
        }
        .onDisappear(perform: letGo)
    }

    private func letGo() {
        release?()
        release = nil
        loaded = nil
        problem = nil
    }
}
