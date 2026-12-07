// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import SwiftUI

/// One card of the Shared with me page or of a shared folder.
private struct SharedCard: Identifiable, Equatable {
    let id: String
    let kind: LibraryKind
    let name: String
    /// The share root's entry (top level of the page only).
    let entry: SharedEntry?
}

/// The Shared with me page and the shared folders below it
/// (spec/collaboration.md §1.9, §1.8): the share roots in the chosen order,
/// with the owner, the role and the New / Paused / Not saved marks; inside a
/// shared folder its boards and folders, which editors may add to, rename,
/// move and delete. No selecting several (phase 1). The twin of the web's
/// SharedWithMe.tsx.
struct SharedView: View {
    let folder: String?
    @ObservedObject private var model = AppModel.shared
    @ObservedObject private var share = ShareModel.shared
    @StateObject private var pictures = LibraryPictures()
    @State private var snapshots: [String: Board] = [:]
    @State private var dialog: Dialog?
    @State private var renaming: String?
    @State private var busy = false
    private let strings = Strings.current

    private enum Dialog: Equatable {
        case leave(String, String)
        case delete(String, String)
        case move(String, String)
    }

    private var shared: SharedStore? { model.account?.shared }

    var body: some View {
        let _ = model.libraryTick
        let cards = cardsHere()
        let ids = cards.filter { $0.kind == .canvas }.map(\.id).joined(separator: ",")
        VStack(spacing: 0) {
            header
            ScrollView {
                Group {
                    if cards.isEmpty {
                        Text(folder == nil ? strings.sharedEmpty : strings.folderEmpty)
                            .font(.canvas(size: Tokens.Font.Size.body))
                            .foregroundStyle(Color(LibraryMetrics.inkSoft))
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 360)
                            .padding(.top, 80)
                            .accessibilityIdentifier("shared-empty")
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: LibraryMetrics.cardMin), spacing: LibraryMetrics.cardGap, alignment: .top)],
                                  alignment: .leading, spacing: LibraryMetrics.cardGap) {
                            ForEach(cards) { card($0) }
                        }
                    }
                }
                .padding(.horizontal, LibraryMetrics.headerPaddingX)
                .padding(.top, LibraryMetrics.mainPaddingTop)
                .padding(.bottom, LibraryMetrics.mainPaddingBottom)
                .frame(maxWidth: .infinity)
            }
            .background(PageMarker(identifier: "shared-main"))
        }
        .overlay { dialogs }
        .background(Color(Tokens.Color.libraryBackground).ignoresSafeArea())
        .background(PageMarker(identifier: "shared-page"))
        .task(id: "\(ids)|\(model.boardsVersion)") { await readSnapshots(ids) }
        // Read again on arrival and every 30 s while the page shows (§1.9).
        .task(id: folder) {
            while !Task.isCancelled {
                await model.account?.refreshShares()
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
    }

    private func cardsHere() -> [SharedCard] {
        guard let shared else { return [] }
        guard let folder else {
            return sortShared(shared.entries.filter { !$0.gone || $0.setAside }, share.sort).map {
                SharedCard(id: $0.nodeId, kind: $0.kind == .folder ? .folder : .canvas, name: $0.title, entry: $0)
            }
        }
        let children = shared.children(folder)
        return (children.filter { $0.kind == .folder }.sorted(by: libraryByName) + children.filter { $0.kind == .canvas }.sorted(by: libraryByName))
            .map { SharedCard(id: $0.id, kind: $0.kind, name: $0.name, entry: nil) }
    }

    // ── The header ──────────────────────────────────────────────────────

    private var header: some View {
        HStack(spacing: LibraryMetrics.headerGap) {
            BrandMark()
            crumbs
            Spacer(minLength: 0)
            if let folder, shared?.canEdit(folder) == true {
                LibraryButton(kind: .secondary, title: strings.newFolderName, icon: .folderPlus, tint: Tokens.Color.white, identifier: "shared-new-folder") {
                    create(.folder, in: folder)
                }
                LibraryButton(kind: .primary, title: strings.newBoard, icon: .plus, identifier: "shared-new-board") { create(.canvas, in: folder) }
            } else if folder == nil {
                sortPicker
            }
        }
        .padding(.horizontal, LibraryMetrics.headerPaddingX)
        .padding(.vertical, LibraryMetrics.headerPaddingY)
        .background(Color(Tokens.Color.brandNavy).ignoresSafeArea(edges: [.top, .horizontal]))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shared-header")
    }

    private var crumbs: some View {
        let trail = folder.flatMap { shared?.trail($0) } ?? []
        return HStack(spacing: 2) {
            crumb(strings.boards, identifier: "crumb-root", current: false) { model.route = .home }
            IconGlyph(icon: .chevronRight, size: 16).foregroundStyle(Color(Tokens.Color.panelTextMuted))
            crumb(strings.sharedWithMe, identifier: "crumb-shared", current: folder == nil) { model.route = .shared(folder: nil) }
            ForEach(trail, id: \.id) { item in
                IconGlyph(icon: .chevronRight, size: 16).foregroundStyle(Color(Tokens.Color.panelTextMuted))
                crumb(item.name, identifier: "crumb", current: item.id == folder) { model.route = .shared(folder: item.id) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("breadcrumb")
    }

    private func crumb(_ name: String, identifier: String, current: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(name)
                .font(.canvas(size: LibraryMetrics.crumbFont, weight: .bold))
                .lineLimit(1)
                .foregroundStyle(Color(current ? Tokens.Color.white : Tokens.Color.panelText))
                .padding(.horizontal, LibraryMetrics.crumbPaddingX)
                .padding(.vertical, LibraryMetrics.crumbPaddingY)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlainPress())
        .accessibilityLabel(name)
        .accessibilityIdentifier(identifier)
        .accessibilityValue(current ? "current" : "")
    }

    private var sortPicker: some View {
        HStack(spacing: 0) {
            ForEach([SharedSort.lastOpened, .dateShared], id: \.self) { sort in
                Button { share.sort = sort } label: {
                    Text(sort == .lastOpened ? strings.sortLastOpened : strings.sortDateShared)
                        .font(.canvas(size: 13.6, weight: .bold))
                        .foregroundStyle(Color(share.sort == sort ? Tokens.Color.brandNavy : Tokens.Color.panelText))
                        .padding(.horizontal, 12)
                        .frame(minHeight: 32)
                        .background(Capsule().fill(share.sort == sort ? Color(Tokens.Color.white) : .clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(PlainPress())
                .accessibilityIdentifier(sort == .lastOpened ? "sort-last-opened" : "sort-date-shared")
                .accessibilityAddTraits(share.sort == sort ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Capsule().fill(Color(Tokens.Color.brandNavyRaised)))
    }

    // ── Cards ───────────────────────────────────────────────────────────

    private func card(_ card: SharedCard) -> some View {
        let folderCard = card.kind == .folder
        let shape = UnevenRoundedRectangle(topLeadingRadius: 13, bottomLeadingRadius: 0, bottomTrailingRadius: 0, topTrailingRadius: 13)
        return VStack(spacing: 0) {
            Button { open(card) } label: {
                ZStack {
                    Color(folderCard ? Tokens.Color.libraryFolderPreview : Tokens.Color.black)
                    if folderCard {
                        IconGlyph(icon: .folder, size: LibraryMetrics.folderIcon).foregroundStyle(Color(LibraryMetrics.ink))
                    } else if let board = snapshots[card.id] {
                        BoardThumbnail(id: card.id, board: board, version: model.boardsVersion, pictures: pictures)
                    }
                }
                .aspectRatio(4.0 / 3.0, contentMode: .fit)
                .clipShape(shape)
                .contentShape(shape)
            }
            .buttonStyle(PlainPress())
            .accessibilityLabel(card.name)
            .accessibilityIdentifier(folderCard ? "shared-folder-card" : "shared-board-card")
            .overlay(alignment: .topLeading) { marks(card).allowsHitTesting(false) }
            Rectangle().fill(Color(LibraryMetrics.line)).frame(height: 1)
            footer(card)
        }
        .background(RoundedRectangle(cornerRadius: Tokens.Radius.card).fill(Color(Tokens.Color.white)))
        .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.card).strokeBorder(Color(LibraryMetrics.line), lineWidth: 1))
        .shadow(Tokens.Shadow.card)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shared-card")
    }

    @ViewBuilder
    private func marks(_ card: SharedCard) -> some View {
        let shown = card.entry.map(sharedMarks) ?? []
        if !shown.isEmpty {
            HStack(spacing: 4) {
                ForEach(shown, id: \.self) { mark in
                    Text(mark == .new ? strings.markNew : mark == .paused ? strings.markPaused : strings.markNotSaved)
                        .font(.canvas(size: 11.52, weight: .heavy))
                        .foregroundStyle(Color(mark == .new ? Tokens.Color.white : LibraryMetrics.ink))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color(mark == .new ? Tokens.Color.brandLavender : Tokens.Color.white)))
                        .accessibilityIdentifier("shared-mark")
                        .accessibilityValue(mark == .new ? "new" : mark == .paused ? "paused" : "not-saved")
                }
            }
            .padding(8)
        }
    }

    private func footer(_ card: SharedCard) -> some View {
        let role = shared?.role(card.id) ?? .viewer
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                if renaming == card.id {
                    SharedRenameField(initial: card.name) { name in
                        renaming = nil
                        if let name, name != card.name { Task { await shared?.rename(card.id, name) } }
                    }
                } else {
                    Text(card.name)
                        .font(.canvas(size: Tokens.Font.Size.body, weight: .bold))
                        .foregroundStyle(Color(LibraryMetrics.ink))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("card-name")
                }
                menu(card)
            }
            if let entry = card.entry {
                HStack(spacing: 6) {
                    InitialsAvatar(name: entry.ownerName, colour: entry.ownerColour, size: 20)
                    Text(entry.ownerName ?? strings.theOwner)
                        .font(.canvas(size: 12.8))
                        .foregroundStyle(Color(LibraryMetrics.inkSoft))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(strings.roleName(role))
                        .font(.canvas(size: 11.52, weight: .bold))
                        .foregroundStyle(Color(LibraryMetrics.ink))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color(LibraryMetrics.badgeFill)))
                        .fixedSize()
                        .accessibilityIdentifier("role-badge")
                }
            }
        }
        .padding(.leading, 12)
        .padding([.trailing, .vertical], 6)
        .frame(minHeight: LibraryMetrics.footerHeight)
    }

    private func menu(_ card: SharedCard) -> some View {
        let shared = shared
        let editable = card.entry == nil && shared?.canEdit(card.id) == true
        let notSaved = card.entry?.setAside == true || (card.kind == .canvas && shared?.hasSetAside(card.id) == true)
        return Menu {
            Button(strings.open) { open(card) }
            Button(strings.duplicateToMine) { duplicate(card.id) }
            if notSaved {
                Button(strings.saveAsCopy) { saveAsCopy(card.id) }
                Button(strings.discard, role: .destructive) { Task { await shared?.discardSetAside(card.id) } }
            }
            if editable {
                Button(strings.rename) { renaming = card.id }
                Button(strings.moveTo) { dialog = .move(card.id, card.name) }
                Button(strings.deleteAction, role: .destructive) { dialog = .delete(card.id, card.name) }
            }
            if card.entry != nil {
                Button(strings.leave, role: .destructive) { dialog = .leave(card.id, card.name) }
            }
        } label: {
            IconGlyph(icon: .ellipsis)
                .foregroundStyle(Color(LibraryMetrics.inkSoft))
                .frame(width: LibraryMetrics.menuButton, height: LibraryMetrics.menuButton)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(strings.moreActions)
        .accessibilityIdentifier("shared-card-menu")
        .accessibilityValue(card.name)
    }

    // ── Dialogs ─────────────────────────────────────────────────────────

    @ViewBuilder
    private var dialogs: some View {
        switch dialog {
        case .leave(let id, let name):
            LibraryModal(title: strings.leave, identifier: "leave-dialog", onClose: { dialog = nil }) {
                DialogText(text: strings.leaveAsk(name))
                DialogActions {
                    LibraryButton(kind: .secondary, title: strings.cancel, identifier: "dialog-cancel") { dialog = nil }
                    LibraryButton(kind: .destructive, title: strings.leave, identifier: "leave-confirm") {
                        dialog = nil
                        Task {
                            do { try await shared?.leave(id) } catch { share.show(strings.shareFailed) }
                        }
                    }
                }
            }
        case .delete(let id, let name):
            LibraryModal(title: strings.deleteOneTitle(name), identifier: "shared-delete-dialog", onClose: { dialog = nil }) {
                DialogText(text: strings.editorDelete(name, shared?.ownerName(id) ?? strings.theOwner), identifier: "delete-text")
                DialogActions {
                    LibraryButton(kind: .secondary, title: strings.cancel, identifier: "dialog-cancel") { dialog = nil }
                    LibraryButton(kind: .destructive, title: strings.deleteAction, identifier: "delete-confirm") {
                        dialog = nil
                        Task { await shared?.remove(id) }
                    }
                }
            }
        case .move(let id, let name):
            moveDialog(id, name)
        case nil:
            EmptyView()
        }
    }

    /// Move inside the shared tree only: the folders of the same tree this may go into.
    private func moveDialog(_ id: String, _ name: String) -> some View {
        let root = shared?.rootOf(id)
        let targets = ([root].compactMap { $0 } + (root.flatMap { shared?.below($0) }?.filter { $0.kind == .folder }.map(\.id) ?? []))
            .filter { shared?.canMove(id, into: $0) == true }
        return LibraryModal(title: strings.moveOneTitle(name), identifier: "shared-move-dialog", onClose: { dialog = nil }) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(targets, id: \.self) { target in
                    Button {
                        dialog = nil
                        Task { await shared?.move(id, into: target) }
                    } label: {
                        HStack(spacing: 8) {
                            IconGlyph(icon: .folder, size: 16)
                            Text(shared?.get(target)?.name ?? shared?.entry(target)?.title ?? "").font(.canvas(size: Tokens.Font.Size.body)).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(Color(LibraryMetrics.ink))
                        .padding(.horizontal, 10)
                        .frame(minHeight: 38)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PlainPress())
                    .accessibilityIdentifier("move-target")
                }
            }
            DialogActions {
                LibraryButton(kind: .secondary, title: strings.cancel, identifier: "dialog-cancel") { dialog = nil }
            }
        }
    }

    // ── Actions ─────────────────────────────────────────────────────────

    private func open(_ card: SharedCard) {
        if card.kind == .folder {
            model.route = .shared(folder: card.id)
        } else {
            share.requireProfile { model.route = .board(card.id) }
        }
    }

    private func create(_ kind: LibraryKind, in folder: String) {
        Task {
            guard let id = await shared?.create(kind, kind == .folder ? strings.newFolderName : strings.untitledBoard, in: folder) else { return }
            if kind == .canvas { model.route = .board(id) } else { renaming = id }
        }
    }

    private func duplicate(_ id: String) {
        guard !busy, let account = model.account else { return }
        busy = true
        Task {
            let outcome = await account.duplicateToMine(id) { strings.copyName($0) }
            busy = false
            finish(outcome)
        }
    }

    private func saveAsCopy(_ id: String) {
        guard !busy, let account = model.account else { return }
        busy = true
        Task {
            let outcome = await account.saveAsCopy(id) { strings.copyName($0) }
            busy = false
            finish(outcome)
        }
    }

    private func finish(_ outcome: DuplicateOutcome) {
        switch outcome {
        // From Shared with me the page stays, with a short note (collaboration, implementation notes).
        case .done: share.show(strings.duplicated)
        case .paywall: model.openPaywall(.canvases)
        case .failed: share.show(strings.shareFailed)
        }
    }

    private func readSnapshots(_ ids: String) async {
        guard !ids.isEmpty, let boards = model.account?.boards else {
            snapshots = [:]
            return
        }
        var loaded: [String: Board] = [:]
        for id in ids.split(separator: ",").map(String.init) {
            if let board = await boards.stored(id) { loaded[id] = board }
        }
        if Task.isCancelled { return }
        snapshots = loaded
        for board in loaded.values { pictures.ensure(board, model.account?.files) }
    }
}

/// The name field of a card being renamed (Return keeps, Escape gives up).
private struct SharedRenameField: View {
    let initial: String
    let done: (String?) -> Void
    @State private var text = ""
    @State private var ended = false

    var body: some View {
        FocusedField(text: $text, selectAll: true, identifier: "rename-field", onSubmit: finish, onEnd: finish, onEscape: { done(nil) })
            .frame(height: 30)
            .onAppear { text = initial }
    }

    private func finish() {
        guard !ended else { return }
        ended = true
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        done(trimmed.isEmpty ? nil : String(trimmed.prefix(120)))
    }
}
