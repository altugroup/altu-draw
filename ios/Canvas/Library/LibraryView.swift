// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import SwiftUI
import UniformTypeIdentifiers

/// A card dragged onto a folder or a breadcrumb moves there. The drag stays
/// inside the app: its type is the app's own and visible to this process only.
enum LibraryDrag {
    static let type = UTType(exportedAs: "se.altu.draw.library-item")

    static func provider(_ id: String) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .ownProcess) { done in
            done(Data(id.utf8), nil)
            return nil
        }
        return provider
    }

    static func read(_ providers: [NSItemProvider], _ then: @escaping (String) -> Void) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(type.identifier) }) else { return false }
        _ = provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in
            guard let data, let id = String(data: data, encoding: .utf8) else { return }
            DispatchQueue.main.async { then(id) }
        }
        return true
    }
}

/// Whether `id` may go into folder `target`: never into itself or below.
func canMoveInto(_ id: String, _ target: String?, _ byId: [String: LibraryEntry]) -> Bool {
    var at = target
    var seen: Set<String> = []
    while let here = at {
        if here == id || seen.contains(here) { return false }
        seen.insert(here)
        at = byId[here]?.parentId
    }
    return true
}

/// By name: numbers by value, case and accents aside (the web's `byName`).
func libraryByName(_ a: LibraryEntry, _ b: LibraryEntry) -> Bool {
    a.name.compare(b.name, options: [.caseInsensitive, .diacriticInsensitive, .numeric], locale: .current) == .orderedAscending
}

/// The home page: the account's folders and boards, and the Trash. The twin
/// of web/src/app/_components/library/Library.tsx.
struct LibraryView: View {
    let requestedFolder: String?
    let showTrash: Bool
    @ObservedObject private var model = AppModel.shared
    @StateObject private var pictures = LibraryPictures()
    @State private var renaming: String?
    @State private var dialog: Dialog?
    @State private var menuFor: String?
    @State private var accountOpen = false
    @State private var frames: [String: CGRect] = [:]
    @State private var snapshots: [String: Board] = [:]
    @State private var dropTarget: String?
    /// Read once per showing of the list; a day's precision is all it shows.
    @State private var now = nowMs()

    private enum Dialog {
        case move(LibraryEntry)
        case delete(LibraryEntry)
        case purge(TrashItem)
        case emptyTrash
    }

    private static let space = "library"
    private static let rootDrop = "\u{0}root"
    private let strings = Strings.current

    private var library: LibraryStore? { model.account?.library }

    var body: some View {
        let _ = model.libraryTick
        let items = library?.getItems() ?? []
        let byId = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // A folder that's gone (deleted here or on another device) falls back
        // to the top level rather than showing an empty page.
        let folderId = requestedFolder.flatMap { byId[$0]?.kind == .folder ? $0 : nil }
        let inHere = items.filter { resolveParent($0, byId) == folderId }
        let folders = inHere.filter { $0.kind == .folder }.sorted(by: libraryByName)
        let canvases = inHere.filter { $0.kind == .canvas }.sorted(by: libraryByName)
        let trash = library?.getTrash() ?? []
        let ids = canvases.map(\.id).joined(separator: ",")
        let billing = model.state.billing
        let readOnly = Set(billing.map { $0.billing_enabled && !$0.entitled ? ($0.read_only_canvases ?? []) : [] } ?? [])

        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    header(trail: trail(folderId, byId), folderId: folderId, trash: trash, byId: byId, width: width)
                    ScrollView {
                        Group {
                            if showTrash {
                                trashList(trash)
                            } else if folders.isEmpty && canvases.isEmpty {
                                empty(folderId, height: proxy.size.height)
                            } else {
                                grid(folders + canvases, readOnly: readOnly, byId: byId, narrow: width <= 560)
                            }
                        }
                        .padding(.horizontal, LibraryMetrics.headerPaddingX)
                        .padding(.top, LibraryMetrics.mainPaddingTop)
                        .padding(.bottom, LibraryMetrics.mainPaddingBottom)
                        .frame(maxWidth: .infinity)
                    }
                    // An element of its own behind the content: an identifier
                    // on the scroll view itself would replace those of the
                    // containers inside it.
                    .background(PageMarker(identifier: "library-main"))
                }
                floating(width: width, readOnly: readOnly, byId: byId)
                dialogs(items: items, byId: byId)
            }
            .coordinateSpace(name: LibraryView.space)
            .onPreferenceChange(FramesKey.self) { frames = $0 }
        }
        .background(Color(Tokens.Color.libraryBackground).ignoresSafeArea())
        .background(PageMarker(identifier: "library-page"))
        .task(id: "\(ids)|\(model.boardsVersion)") { await readSnapshots(ids) }
        .task(id: ids) {
            if !ids.isEmpty { await model.account?.boards.refresh(ids.split(separator: ",").map(String.init)) }
        }
        .onAppear { model.account?.libraryWatchers += 1 }
        .onDisappear { model.account?.libraryWatchers -= 1 }
        .onChange(of: showTrash) { _, _ in now = nowMs() }
    }

    private func trail(_ folderId: String?, _ byId: [String: LibraryEntry]) -> [LibraryEntry] {
        var out: [LibraryEntry] = []
        var id = folderId
        while let here = id, let folder = byId[here], !out.contains(folder) {
            out.insert(folder, at: 0)
            id = resolveParent(folder, byId)
        }
        return out
    }

    /// The boards on screen as this device has them, re-read when a stored
    /// board changes.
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

    // ── Changes ─────────────────────────────────────────────────────────

    /// Whether the plan has room for `more` boards; shows the paywall when
    /// not. The server decides in the end (its SQL refuses a board over the
    /// limit); asking first saves making a board that would be held back.
    private func roomFor(_ more: Int) -> Bool {
        guard let account = model.account else { return false }
        if account.billing.canAddCanvases(account.library.liveCanvases(), more) { return true }
        model.openPaywall(.canvases)
        return false
    }

    private func newBoard(_ folderId: String?) {
        guard roomFor(1), let library else { return }
        model.route = .board(library.create(.canvas, "Untitled board", folderId))
    }

    private func newFolder(_ folderId: String?) {
        guard let library else { return }
        renaming = library.create(.folder, "New folder", folderId)
    }

    private func move(_ id: String, into target: String?, _ byId: [String: LibraryEntry]) {
        dropTarget = nil
        if id != target, canMoveInto(id, target, byId) { library?.update(id, parentId: .some(target)) }
    }

    private func dropBinding(_ target: String?) -> Binding<Bool> {
        let name = target ?? LibraryView.rootDrop
        return Binding(
            get: { dropTarget == name },
            set: { over in
                if over { dropTarget = name } else if dropTarget == name { dropTarget = nil }
            }
        )
    }

    // ── Header ──────────────────────────────────────────────────────────

    private func header(trail: [LibraryEntry], folderId: String?, trash: [TrashItem], byId: [String: LibraryEntry], width: Double) -> some View {
        let crumbs = breadcrumb(trail, folderId: folderId, byId: byId, width: width)
        let buttons = actions(folderId: folderId, trash: trash, width: width)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: LibraryMetrics.headerGap) {
                crumbs
                Spacer(minLength: 0)
                buttons
            }
            VStack(alignment: .leading, spacing: LibraryMetrics.headerGap) {
                crumbs
                buttons
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, LibraryMetrics.headerPaddingX)
        .padding(.vertical, LibraryMetrics.headerPaddingY)
        .background(Color(Tokens.Color.panelBackground).ignoresSafeArea(edges: [.top, .horizontal]))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("library-header")
    }

    private func breadcrumb(_ trail: [LibraryEntry], folderId: String?, byId: [String: LibraryEntry], width: Double) -> some View {
        HStack(spacing: 2) {
            crumb("Boards", target: nil, current: false, byId: byId, width: width)
            ForEach(trail, id: \.id) { folder in
                IconGlyph(icon: .chevronRight, size: 16).foregroundStyle(Color(Tokens.Color.panelTextMuted))
                crumb(folder.name, target: folder.id, current: folder.id == folderId && !showTrash, byId: byId, width: width)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Folders")
        .accessibilityIdentifier("breadcrumb")
    }

    private func crumb(_ name: String, target: String?, current: Bool, byId: [String: LibraryEntry], width: Double) -> some View {
        let over = dropTarget == (target ?? LibraryView.rootDrop)
        return Button {
            model.route = .library(folder: target, trash: false)
        } label: {
            Text(name)
                .font(.canvas(size: LibraryMetrics.crumbFont, weight: .bold))
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(Color(current || over ? Tokens.Color.white : Tokens.Color.panelText))
                .padding(.horizontal, LibraryMetrics.crumbPaddingX)
                .padding(.vertical, LibraryMetrics.crumbPaddingY)
                .frame(maxWidth: width * 0.4, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)
                .background(RoundedRectangle(cornerRadius: Tokens.Radius.control).fill(over ? Color(Tokens.Color.panelRaised) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(PlainPress())
        .onDrop(of: [LibraryDrag.type], isTargeted: dropBinding(target)) { providers in
            LibraryDrag.read(providers) { move($0, into: target, byId) }
        }
        .accessibilityLabel(name)
        .accessibilityIdentifier(target == nil ? "crumb-root" : "crumb")
        .accessibilityValue(current ? "current" : "")
    }

    private func actions(folderId: String?, trash: [TrashItem], width: Double) -> some View {
        let compact = width <= 560
        return HStack(spacing: LibraryMetrics.actionsGap) {
            Button {
                model.route = .library(folder: nil, trash: true)
            } label: {
                HStack(spacing: 6) {
                    IconGlyph(icon: .trash2, size: LibraryMetrics.buttonIcon)
                    if width > 720 { Text(strings.trash).font(.canvas(size: LibraryMetrics.trashFont, weight: .bold)).lineLimit(1) }
                    if !trash.isEmpty {
                        Text("\(trash.count)")
                            .font(.canvas(size: 12, weight: .bold))
                            .padding(.horizontal, 6)
                            .frame(minWidth: 20, minHeight: 20)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Color(Tokens.Color.panelRaised)))
                            .accessibilityIdentifier("trash-count")
                    }
                }
                .foregroundStyle(Color(Tokens.Color.panelTextStrong))
                .padding(.horizontal, 10)
                .frame(minHeight: LibraryMetrics.buttonHeight)
                .background(RoundedRectangle(cornerRadius: Tokens.Radius.control).fill(showTrash ? Color(Tokens.Color.panelRaised) : .clear))
                .opacity(showTrash ? 1 : 0.85)
                .contentShape(Rectangle())
            }
            .buttonStyle(PlainPress())
            .accessibilityLabel(strings.trash)
            .accessibilityIdentifier("open-trash")
            .accessibilityValue(showTrash ? "current" : "\(trash.count)")
            LibraryButton(
                kind: .secondary, title: "New folder", icon: .folderPlus, tint: Tokens.Color.panelTextStrong, compact: compact,
                identifier: "new-folder"
            ) {
                if showTrash { model.route = .library(folder: nil, trash: false) }
                newFolder(showTrash ? nil : folderId)
            }
            LibraryButton(kind: .primary, title: "New board", icon: .plus, compact: compact, identifier: "new-board") {
                newBoard(showTrash ? nil : folderId)
            }
            AccountButton(open: accountOpen) {
                menuFor = nil
                accountOpen.toggle()
            }
            .noteFrame("account", in: LibraryView.space)
            .padding(.leading, 4)
            .overlay(alignment: .leading) { Rectangle().fill(Color(LibraryMetrics.syncLine)).frame(width: 1) }
        }
    }

    // ── The grid ────────────────────────────────────────────────────────

    private func empty(_ folderId: String?, height: Double) -> some View {
        VStack(spacing: 14) {
            Text(folderId == nil ? "No boards yet." : "This folder is empty.")
                .font(.canvas(size: Tokens.Font.Size.body, weight: .semibold))
                .foregroundStyle(Color(LibraryMetrics.inkSoft))
                .accessibilityIdentifier("library-empty")
            LibraryButton(kind: .primary, title: "New board", icon: .plus, identifier: "new-board-empty") { newBoard(folderId) }
        }
        .padding(.top, height * 0.12)
    }

    private func grid(_ items: [LibraryEntry], readOnly: Set<String>, byId: [String: LibraryEntry], narrow: Bool) -> some View {
        let gap = narrow ? LibraryMetrics.cardGapNarrow : LibraryMetrics.cardGap
        let least = narrow ? LibraryMetrics.cardMinNarrow : LibraryMetrics.cardMin
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: least), spacing: gap, alignment: .top)], alignment: .leading, spacing: gap) {
            ForEach(items, id: \.id) { item in
                card(item, readOnly: readOnly.contains(item.id), byId: byId)
            }
        }
    }

    private func card(_ item: LibraryEntry, readOnly: Bool, byId: [String: LibraryEntry]) -> some View {
        let folder = item.kind == .folder
        let over = folder && dropTarget == item.id
        let shape = UnevenRoundedRectangle(topLeadingRadius: 13, bottomLeadingRadius: 0, bottomTrailingRadius: 0, topTrailingRadius: 13)
        let card = VStack(spacing: 0) {
            Button {
                if renaming != nil { return }
                model.route = folder ? .library(folder: item.id, trash: false) : .board(item.id)
            } label: {
                ZStack {
                    Color(folder ? Tokens.Color.libraryFolderPreview : Tokens.Color.black)
                    if folder {
                        IconGlyph(icon: .folder, size: LibraryMetrics.folderIcon).foregroundStyle(Color(Tokens.Color.accentBase))
                    } else if let board = snapshots[item.id] {
                        BoardThumbnail(id: item.id, board: board, version: model.boardsVersion, pictures: pictures)
                    }
                }
                .aspectRatio(4.0 / 3.0, contentMode: .fit)
                .clipShape(shape)
                .contentShape(shape)
            }
            .buttonStyle(PlainPress())
            .accessibilityLabel(item.name)
            .accessibilityIdentifier(folder ? "folder-card" : "board-card")
            .accessibilityValue(snapshots[item.id].map { "\($0.strokes.count) strokes" } ?? "")
            Rectangle().fill(Color(LibraryMetrics.line)).frame(height: 1)
            HStack(spacing: 4) {
                if renaming == item.id {
                    RenameField(initial: item.name) { name in
                        renaming = nil
                        if let name, name != item.name { library?.update(item.id, name: name) }
                    }
                } else {
                    Text(item.name)
                        .font(.canvas(size: Tokens.Font.Size.body, weight: .bold))
                        .foregroundStyle(Color(LibraryMetrics.ink))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("card-name")
                }
                if readOnly {
                    Text(strings.readOnlyBadge)
                        .font(.canvas(size: 11.52, weight: .bold))
                        .foregroundStyle(Color(LibraryMetrics.ink))
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color(LibraryMetrics.badgeFill)))
                        .fixedSize()
                        .accessibilityIdentifier("read-only-badge")
                }
                Button {
                    accountOpen = false
                    menuFor = menuFor == item.id ? nil : item.id
                } label: {
                    IconGlyph(icon: .ellipsis)
                        .foregroundStyle(Color(menuFor == item.id ? LibraryMetrics.ink : LibraryMetrics.inkSoft))
                        .frame(width: LibraryMetrics.menuButton, height: LibraryMetrics.menuButton)
                        .background(
                            RoundedRectangle(cornerRadius: Tokens.Radius.control).fill(menuFor == item.id ? Color(LibraryMetrics.menuTriggerOn) : .clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlainPress())
                .noteFrame("menu-\(item.id)", in: LibraryView.space)
                .accessibilityLabel("More actions")
                .accessibilityIdentifier("card-menu")
                .accessibilityValue(item.name)
            }
            .padding(.leading, 12)
            .padding([.trailing, .vertical], 6)
            .frame(minHeight: LibraryMetrics.footerHeight)
        }
        .background(RoundedRectangle(cornerRadius: Tokens.Radius.card).fill(Color(Tokens.Color.white)))
        .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.card).strokeBorder(Color(LibraryMetrics.line), lineWidth: 1))
        .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.card + 2).strokeBorder(over ? Color(Tokens.Color.accentBase) : .clear, lineWidth: 2).padding(-4))
        .shadow(Tokens.Shadow.card)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("library-card")
        return Group {
            if renaming == item.id {
                card
            } else if folder {
                card
                    .onDrag { LibraryDrag.provider(item.id) }
                    .onDrop(of: [LibraryDrag.type], isTargeted: dropBinding(item.id)) { providers in
                        LibraryDrag.read(providers) { move($0, into: item.id, byId) }
                    }
            } else {
                card.onDrag { LibraryDrag.provider(item.id) }
            }
        }
    }

    // ── Menus over the page ─────────────────────────────────────────────

    @ViewBuilder
    private func floating(width: Double, readOnly: Set<String>, byId: [String: LibraryEntry]) -> some View {
        if let id = menuFor, let item = byId[id], let trigger = frames["menu-\(id)"] {
            dismissLayer { menuFor = nil }
            itemMenu(item, readOnly: readOnly.contains(id))
                .fixedSize()
                .alignmentGuide(.leading) { $0.width - trigger.maxX }
                .alignmentGuide(.top) { $0.height - (trigger.minY - 4) }
        }
        if accountOpen, let trigger = frames["account"] {
            dismissLayer { accountOpen = false }
            AccountPanel(windowWidth: width) { accountOpen = false }
                .fixedSize(horizontal: true, vertical: true)
                .alignmentGuide(.leading) { $0.width - min(trigger.maxX, width - 8) }
                .alignmentGuide(.top) { _ in -(trigger.maxY + 6) }
                .preferredColorScheme(.dark)
        }
    }

    private func dismissLayer(_ action: @escaping () -> Void) -> some View {
        Color.black.opacity(0.001)
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
            .accessibilityHidden(true)
    }

    private func itemMenu(_ item: LibraryEntry, readOnly: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            menuRow("Rename", .pencil, identifier: "menu-rename", disabled: readOnly) { renaming = item.id }
            menuRow("Move to…", .folderInput, identifier: "menu-move") { dialog = .move(item) }
            // iPad only: this board alone, in the format of Settings → Export, to the share sheet.
            if item.kind == .canvas {
                menuRow(strings.exportBoard, .chevronDown, identifier: "menu-export") { ExportRunner.shared.run(only: item.id) }
            }
            menuRow("Delete", .trash2, identifier: "menu-delete", danger: true) { dialog = .delete(item) }
        }
        .padding(6 + 1)
        .frame(minWidth: 160, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10).fill(Color(Tokens.Color.white)).strokeBorder(Color(LibraryMetrics.menuBorder), lineWidth: 1)
        )
        .shadow(LibraryMetrics.menuShadow)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("item-menu")
    }

    private func menuRow(_ title: String, _ icon: CanvasIcon, identifier: String, danger: Bool = false, disabled: Bool = false, action: @escaping () -> Void)
        -> some View {
        Button {
            menuFor = nil
            action()
        } label: {
            HStack(spacing: 8) {
                IconGlyph(icon: icon, size: 15)
                Text(title).font(.canvas(size: Tokens.Font.Size.body)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Color(danger ? Tokens.Color.libraryDanger : LibraryMetrics.ink))
            .padding(.horizontal, 10)
            .frame(minWidth: 146, minHeight: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(MenuRowPress())
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1)
        .accessibilityLabel(title)
        .accessibilityIdentifier(identifier)
        .accessibilityHint(disabled ? strings.readOnlyNoRename : "")
    }

    // ── Dialogs ─────────────────────────────────────────────────────────

    @ViewBuilder
    private func dialogs(items: [LibraryEntry], byId: [String: LibraryEntry]) -> some View {
        switch dialog {
        case .move(let item):
            moveDialog(item, items: items, byId: byId)
        case .delete(let item):
            LibraryModal(title: "Delete “\(item.name)”?", onClose: { dialog = nil }) {
                DialogText(text: item.kind == .folder ? strings.toTrashFolder(inside(item, items)) : strings.toTrashCanvas, identifier: "delete-text")
                DialogActions {
                    LibraryButton(kind: .secondary, title: "Cancel", identifier: "dialog-cancel") { dialog = nil }
                    LibraryButton(kind: .destructive, title: "Delete", identifier: "delete-confirm") {
                        library?.remove(item.id)
                        dialog = nil
                    }
                }
            }
        case .purge(let item):
            purgeDialog(title: "\(strings.deleteNow)?", text: strings.deleteNowConfirm(item.name), confirm: strings.deleteNow) {
                library?.purgeNow(item.id)
            }
        case .emptyTrash:
            purgeDialog(title: "\(strings.emptyTrash)?", text: strings.emptyTrashConfirm, confirm: strings.emptyTrash) { library?.emptyTrash() }
        case nil:
            EmptyView()
        }
    }

    private func purgeDialog(title: String, text: String, confirm: String, action: @escaping () -> Void) -> some View {
        LibraryModal(title: title, onClose: { dialog = nil }) {
            DialogText(text: text)
            DialogActions {
                LibraryButton(kind: .secondary, title: strings.cancel, identifier: "dialog-cancel") { dialog = nil }
                LibraryButton(kind: .destructive, title: confirm, identifier: "purge-confirm") {
                    action()
                    dialog = nil
                }
            }
        }
    }

    /// How many items go to the Trash with a folder.
    private func inside(_ item: LibraryEntry, _ items: [LibraryEntry]) -> Int {
        var doomed: Set<String> = [item.id]
        var grew = true
        while grew {
            grew = false
            for other in items {
                if let parent = other.parentId, doomed.contains(parent), !doomed.contains(other.id) {
                    doomed.insert(other.id)
                    grew = true
                }
            }
        }
        return doomed.count - 1
    }

    private func moveDialog(_ item: LibraryEntry, items: [LibraryEntry], byId: [String: LibraryEntry]) -> some View {
        let current = resolveParent(item, byId)
        func pathOf(_ folder: LibraryEntry) -> String {
            var names = [folder.name]
            var at = resolveParent(folder, byId)
            while let here = at, names.count < 32, let parent = byId[here] {
                names.insert(parent.name, at: 0)
                at = resolveParent(parent, byId)
            }
            return names.joined(separator: " / ")
        }
        let targets: [(id: String?, label: String)] = [(nil, "Boards (top level)")] + items
            .filter { $0.kind == .folder && canMoveInto(item.id, $0.id, byId) }
            .map { (id: Optional($0.id), label: pathOf($0)) }
            .sorted { $0.label.localizedCompare($1.label) == .orderedAscending }
        return LibraryModal(title: "Move “\(item.name)”", onClose: { dialog = nil }) {
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(Array(targets.enumerated()), id: \.offset) { _, target in
                        let disabled = target.id == current
                        Button {
                            library?.update(item.id, parentId: .some(target.id))
                            dialog = nil
                        } label: {
                            HStack(spacing: 8) {
                                IconGlyph(icon: .folder, size: 16)
                                Text(target.label).font(.canvas(size: Tokens.Font.Size.body)).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .foregroundStyle(Color(disabled ? LibraryMetrics.inkSoft : LibraryMetrics.ink))
                            .padding(.horizontal, 10)
                            .frame(minHeight: 38)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(MenuRowPress(radius: Tokens.Radius.control))
                        .disabled(disabled)
                        .opacity(disabled ? 0.6 : 1)
                        .accessibilityLabel(target.label)
                        .accessibilityIdentifier("move-target")
                    }
                }
            }
            .frame(maxHeight: 340)
            .scrollBounceBehavior(.basedOnSize)
            DialogActions {
                LibraryButton(kind: .secondary, title: "Cancel", identifier: "dialog-cancel") { dialog = nil }
            }
        }
    }

    // ── Recently deleted ────────────────────────────────────────────────

    private func daysLeft(_ item: TrashItem) -> Int {
        let day = 24.0 * 60 * 60 * 1000
        return max(0, Int(((item.deletedAt + Double(TRASH_DAYS) * day - now) / day).rounded(.up)))
    }

    private func trashList(_ items: [TrashItem]) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(strings.trash)
                        .font(.canvas(size: 20.8, weight: .bold))
                        .foregroundStyle(Color(LibraryMetrics.ink))
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("trash-title")
                    Text(items.isEmpty ? strings.trashEmpty : strings.trashIntro)
                        .font(.canvas(size: Tokens.Font.Size.body))
                        .foregroundStyle(Color(LibraryMetrics.inkSoft))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("trash-intro")
                }
                Spacer(minLength: 0)
                if !items.isEmpty {
                    LibraryButton(kind: .destructive, title: strings.emptyTrash, identifier: "empty-trash") { dialog = .emptyTrash }
                }
            }
            VStack(spacing: 8) {
                ForEach(items) { item in
                    HStack(spacing: 10) {
                        IconGlyph(icon: item.kind == .folder ? .folder : .pencil).foregroundStyle(Color(LibraryMetrics.ink))
                        Text(item.name + (item.inside > 0 ? " (+\(item.inside))" : ""))
                            .font(.canvas(size: Tokens.Font.Size.body, weight: .bold))
                            .foregroundStyle(Color(LibraryMetrics.ink))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityIdentifier("trash-name")
                        Text(strings.daysLeft(daysLeft(item)))
                            .font(.canvas(size: 13.6))
                            .foregroundStyle(Color(LibraryMetrics.inkSoft))
                            .lineLimit(1)
                            .accessibilityIdentifier("trash-days")
                        LibraryButton(kind: .secondary, title: strings.restore, icon: .rotateCcw, iconSize: 15, identifier: "trash-restore") {
                            if roomFor(library?.canvasesIn(item.id) ?? 0) { library?.restore(item.id) }
                        }
                        LibraryButton(kind: .secondary, title: strings.deleteNow, icon: .trash2, iconSize: 15, identifier: "trash-delete-now") {
                            dialog = .purge(item)
                        }
                    }
                    .padding(.horizontal, 14 + 1)
                    .padding(.vertical, 10 + 1)
                    .background(
                        RoundedRectangle(cornerRadius: Tokens.Radius.card)
                            .fill(Color(Tokens.Color.white))
                            .strokeBorder(Color(LibraryMetrics.line), lineWidth: 1)
                    )
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("trash-row")
                }
            }
        }
        .frame(maxWidth: LibraryMetrics.trashWidth, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("trash")
    }
}

/// A row of the card menu or the move list: a soft fill while pressed.
private struct MenuRowPress: ButtonStyle {
    var radius = 7.0

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(RoundedRectangle(cornerRadius: radius).fill(configuration.isPressed ? Color(LibraryMetrics.menuHover) : .clear))
    }
}

/// The name of a card while it is renamed: focused with the name selected;
/// Return or leaving the field keeps the trimmed name, Escape gives up.
private struct RenameField: View {
    let initial: String
    let onDone: (String?) -> Void
    @State private var value: String
    @State private var done = false

    init(initial: String, onDone: @escaping (String?) -> Void) {
        self.initial = initial
        self.onDone = onDone
        _value = State(initialValue: initial)
    }

    private func finish(_ name: String?) {
        if done { return }
        done = true
        onDone(name)
    }

    private var trimmed: String? {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    var body: some View {
        FocusedField(
            text: $value, font: .canvas(size: 16, weight: .bold), colour: UIColor(Color(LibraryMetrics.ink)), selectAll: true, label: "Name",
            identifier: "rename-field", onSubmit: { finish(trimmed) }, onEnd: { finish(trimmed) }, onEscape: { finish(nil) }
        )
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 32, maxHeight: 32)
        .background(
            RoundedRectangle(cornerRadius: Tokens.Radius.md).fill(Color(Tokens.Color.white)).strokeBorder(Color(Tokens.Color.accentBase), lineWidth: 1)
        )
    }
}
