// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import SwiftUI
import UniformTypeIdentifiers

/// Cards dragged onto a folder or a breadcrumb move there (what may go where:
/// `movePlan`, CanvasEngine/LibrarySelection.swift). The drag stays inside
/// the app: its type is the app's own and visible to this process only.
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
    /// The card under the pointer (trackpad or mouse): teal edge, lifted.
    @State private var hovered: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Read once per showing of the list; a day's precision is all it shows.
    @State private var now = nowMs()
    // ── Selecting several (spec §17.2) ──
    @State private var selecting = false
    @State private var chosen: [String] = []
    @State private var toast: LibraryToast?
    @State private var dropInvalid = false
    @State private var springTask: Task<Void, Never>?
    /// Refused drops so far, per target: each one shakes it once.
    @State private var shakes: [String: Int] = [:]
    /// A refused target's red edge (with reduced motion, instead of the shake).
    @State private var flashed: String?
    /// The folder that just took a drop, bouncing.
    @State private var bounced: String?
    @StateObject private var drag = LibraryDragState()
    @ObservedObject private var share = ShareModel.shared

    private enum Dialog {
        case move([String])
        /// Into a shared folder: its people will see what moves (collaboration §1.8).
        case moveShared(folder: String, ids: [String], target: String)
        case delete(LibraryEntry)
        case deleteMany([String])
        case purge(TrashItem)
        case emptyTrash
    }

    private static let space = "library"
    private static let rootDrop = "\u{0}root"
    private static let trashDrop = "\u{0}trash"
    /// How long a dragged pile hovers over a folder before the folder opens.
    private static let springOpen = Duration.milliseconds(700)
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
        let order = (folders + canvases).map(\.id)
        let selected = order.filter { chosen.contains($0) }
        let counts = items.reduce(into: [String: Int]()) { counts, item in
            if let parent = resolveParent(item, byId) { counts[parent, default: 0] += 1 }
        }

        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    header(trail: trail(folderId, byId), folderId: folderId, trash: trash, byId: byId, width: width, empty: order.isEmpty, count: selected.count)
                    ScrollView {
                        Group {
                            if showTrash {
                                trashList(trash)
                            } else if folders.isEmpty && canvases.isEmpty {
                                empty(folderId, height: proxy.size.height)
                            } else {
                                grid(folders + canvases, readOnly: readOnly, counts: counts, selected: Set(selected), narrow: width <= 560)
                            }
                        }
                        .padding(.horizontal, LibraryMetrics.headerPaddingX)
                        .padding(.top, LibraryMetrics.mainPaddingTop)
                        .padding(.bottom, LibraryMetrics.mainPaddingBottom + (selecting ? 80 : 0))
                        .frame(maxWidth: .infinity)
                    }
                    // An element of its own behind the content: an identifier
                    // on the scroll view itself would replace those of the
                    // containers inside it.
                    .background(PageMarker(identifier: "library-main"))
                }
                floating(width: width, readOnly: readOnly, byId: byId)
                bottom(order: order, selected: selected)
                shortcuts(order: order)
                dialogs(items: items, byId: byId, folderId: folderId)
            }
            .background(
                LibraryDragHost(
                    begin: { beginDrag(at: $0) }, add: { addToDrag(at: $0, current: $1) },
                    frameOf: { frames["card-\($0)"] }, ended: { endDrag() }
                )
            )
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
        .onChange(of: showTrash) { _, _ in
            now = nowMs()
            exitSelection()
        }
        // A selection belongs to one page.
        .onChange(of: requestedFolder) { _, _ in exitSelection() }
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
        model.route = .board(library.create(.canvas, strings.untitledBoard, folderId, background: LastBackground.forNewBoard()))
    }

    private func newFolder(_ folderId: String?) {
        guard let library else { return }
        renaming = library.create(.folder, strings.newFolderName, folderId)
    }

    // ── Selecting several, moving and deleting together (spec §17.2) ──

    /// The page's items in the order shown.
    private func pageOrder() -> [String] {
        let items = library?.getItems() ?? []
        let byId = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let folderId = requestedFolder.flatMap { byId[$0]?.kind == .folder ? $0 : nil }
        let inHere = items.filter { resolveParent($0, byId) == folderId }
        return inHere.filter { $0.kind == .folder }.sorted(by: libraryByName).map(\.id)
            + inHere.filter { $0.kind == .canvas }.sorted(by: libraryByName).map(\.id)
    }

    private var springAnimation: Animation? { reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8) }

    private func exitSelection() {
        selecting = false
        chosen = []
    }

    private func toggle(_ id: String) {
        let order = pageOrder()
        selecting = true
        chosen = toggleSelected(chosen.filter { order.contains($0) }, id)
        LibraryHaptics.selected()
    }

    private func show(_ next: LibraryToast) {
        toast = next
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(6))
            if toast?.id == next.id { toast = nil }
        }
    }

    /// Move items to Recently deleted as one change, with an Undo toast.
    private func removeWithUndo(_ ids: [String]) {
        guard let library else { return }
        let roots = selectionRoots(ids, library.getItems())
        guard !roots.isEmpty else { return }
        let changed = withAnimation(springAnimation) { library.removeMany(roots) }
        if !changed.isEmpty { show(LibraryToast(text: strings.movedToTrash(roots.count), undo: changed)) }
    }

    /// Undo is a restore (§17.2): with no room on the plan for its boards, the
    /// paywall opens and they stay in Recently deleted.
    private func undo(_ ids: [String]) {
        toast = nil
        guard let library else { return }
        let boards = library.canvasesAmong(ids)
        if boards > 0, !roomFor(boards) { return }
        withAnimation(springAnimation) { library.undoRemove(ids) }
    }

    /// Move items as one change; how many move (nil: refused).
    @discardableResult
    private func moveIds(_ ids: [String], _ target: String?, confirmed: Bool = false) -> Int? {
        guard let library, let plan = movePlan(ids, target, library.getItems()) else { return nil }
        if plan.isEmpty { return 0 }
        if !confirmed, let above = sharedAncestor(target), let target,
           plan.contains(where: { sharedAncestor(library.get($0)?.parentId) != above })
        {
            dialog = .moveShared(folder: above, ids: ids, target: target)
            return 0
        }
        withAnimation(springAnimation) { library.moveMany(ids, into: target) }
        return plan.count
    }

    /// The nearest own folder (or the item itself) that has people of its
    /// own (collaboration §1.8, §1.9); nil with sharing off.
    private func sharedAncestor(_ id: String?) -> String? {
        guard share.on, let account = model.account else { return nil }
        var at = id
        var seen = Set<String>()
        while let here = at, seen.insert(here).inserted {
            if (account.shared.ownedCounts[here] ?? 0) > 0 { return here }
            at = library?.get(here)?.parentId
        }
        return nil
    }

    /// A refused drop: a gentle shake (a red edge with reduced motion), a warning, and why.
    private func refuse(_ key: String) {
        LibraryHaptics.refused()
        if reduceMotion {
            flashed = key
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(400))
                if flashed == key { flashed = nil }
            }
        } else {
            withAnimation(.linear(duration: 0.36)) { shakes[key, default: 0] += 1 }
        }
        show(LibraryToast(text: strings.dropRefused))
    }

    private func dropOn(_ target: String?, _ ids: [String]) {
        springTask?.cancel()
        let key = target ?? LibraryView.rootDrop
        switch dropVerdict(ids, target, library?.getItems() ?? []) {
        case .invalid:
            refuse(key)
        case .move:
            moveIds(ids, target)
            LibraryHaptics.dropped()
            if !reduceMotion {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.4)) { bounced = key }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(260))
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { bounced = nil }
                }
            }
            exitSelection()
        case .none:
            break
        }
    }

    /// A folder card, a breadcrumb (`folder: false`) or the top level as a drop target.
    private func dropDelegate(_ target: String?, folder: Bool) -> LibraryDropDelegate {
        let name = target ?? LibraryView.rootDrop
        return LibraryDropDelegate(
            entered: {
                dropTarget = name
                let invalid = dropVerdict(drag.ids, target, library?.getItems() ?? []) == .invalid
                dropInvalid = invalid
                // Held over a folder, it opens, to drop into a folder inside.
                if folder, let target, !invalid {
                    springTask?.cancel()
                    springTask = Task { @MainActor in
                        try? await Task.sleep(for: LibraryView.springOpen)
                        if Task.isCancelled { return }
                        dropTarget = nil
                        model.route = .library(folder: target, trash: false)
                    }
                }
            },
            exited: {
                if dropTarget == name { dropTarget = nil }
                if folder { springTask?.cancel() }
            },
            drop: { dropOn(target, $0) },
            drag: drag
        )
    }

    /// Dropping on Recently deleted deletes, with Undo.
    private func trashDelegate() -> LibraryDropDelegate {
        LibraryDropDelegate(
            entered: {
                dropTarget = LibraryView.trashDrop
                dropInvalid = false
            },
            exited: { if dropTarget == LibraryView.trashDrop { dropTarget = nil } },
            drop: { ids in
                removeWithUndo(ids)
                LibraryHaptics.dropped()
                exitSelection()
            },
            drag: drag
        )
    }

    /// The card under a point of the library's space, if nothing floats over it there.
    private func cardAt(_ point: CGPoint) -> String? {
        for name in ["selection-bar", "toast"] where frames[name]?.contains(point) == true { return nil }
        return frames.first { $0.key.hasPrefix("card-") && $0.value.contains(point) }.map { String($0.key.dropFirst(5)) }
    }

    /// A long press on a card: it is selected (selection starts if need be),
    /// and it lifts with everything selected on the page.
    private func beginDrag(at point: CGPoint) -> [String] {
        guard !showTrash, renaming == nil, dialog == nil, menuFor == nil, !accountOpen, model.settings == nil, model.paywall == nil,
              let id = cardAt(point) else { return [] }
        let order = pageOrder()
        let wasSelected = selecting && chosen.contains(id)
        // A selected card lifts the whole selection; any other card lifts
        // alone (and joins the selection, as a long press selects it).
        let lifted = wasSelected ? order.filter { chosen.contains($0) } : [id]
        if !wasSelected {
            let before = selecting ? chosen : []
            chosen = order.filter { before.contains($0) || $0 == id }
            LibraryHaptics.selected()
        }
        selecting = true
        let ids = selectionRoots(lifted, library?.getItems() ?? [])
        drag.ids = ids
        // After the lift has taken its picture of the cards.
        DispatchQueue.main.async { drag.dragging = Set(ids) }
        return ids
    }

    /// While dragging, a tap on another card adds it to the pile.
    private func addToDrag(at point: CGPoint, current: [String]) -> String? {
        guard let id = cardAt(point), !current.contains(id), !drag.ids.contains(id) else { return nil }
        let order = pageOrder()
        selecting = true
        chosen = order.filter { chosen.contains($0) || $0 == id }
        drag.ids.append(id)
        drag.dragging.insert(id)
        LibraryHaptics.selected()
        return id
    }

    private func endDrag() {
        drag.ids = []
        drag.dragging = []
        dropTarget = nil
        springTask?.cancel()
    }

    // ── Header ──────────────────────────────────────────────────────────

    private func header(
        trail: [LibraryEntry], folderId: String?, trash: [TrashItem], byId: [String: LibraryEntry], width: Double, empty: Bool, count: Int
    ) -> some View {
        let crumbs = breadcrumb(trail, folderId: folderId, byId: byId, width: width)
        let buttons = actions(folderId: folderId, trash: trash, width: width, empty: empty, count: count)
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
        .background(Color(Tokens.Color.brandNavy).ignoresSafeArea(edges: [.top, .horizontal]))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("library-header")
    }

    /// The mark and "Altu Draw" (the name only above 560 pt), a line, then the folders.
    private func breadcrumb(_ trail: [LibraryEntry], folderId: String?, byId: [String: LibraryEntry], width: Double) -> some View {
        HStack(spacing: 14) {
            HStack(spacing: LibraryMetrics.brandGap) {
                BrandMark()
                if width > 560 {
                    Text("Altu Draw")
                        .font(.canvas(size: LibraryMetrics.brandFont, weight: .heavy))
                        .kerning(-0.01 * LibraryMetrics.brandFont)
                        .foregroundStyle(Color(Tokens.Color.white))
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .padding(.trailing, 14)
            .overlay(alignment: .trailing) { Rectangle().fill(Color(Tokens.Color.brandNavyRaised)).frame(width: 1) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Altu Draw")
            .accessibilityIdentifier("library-brand")
            crumbs(trail, folderId: folderId, byId: byId, width: width)
        }
    }

    private func crumbs(_ trail: [LibraryEntry], folderId: String?, byId: [String: LibraryEntry], width: Double) -> some View {
        HStack(spacing: 2) {
            crumb(strings.boards, target: nil, current: false, byId: byId, width: width)
            ForEach(trail, id: \.id) { folder in
                IconGlyph(icon: .chevronRight, size: 16).foregroundStyle(Color(Tokens.Color.panelTextMuted))
                crumb(folder.name, target: folder.id, current: folder.id == folderId && !showTrash, byId: byId, width: width)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(strings.folders)
        .accessibilityIdentifier("breadcrumb")
    }

    private func crumb(_ name: String, target: String?, current: Bool, byId: [String: LibraryEntry], width: Double) -> some View {
        let over = dropTarget == (target ?? LibraryView.rootDrop)
        let refused = (over && dropInvalid) || flashed == (target ?? LibraryView.rootDrop)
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
                .background(RoundedRectangle(cornerRadius: Tokens.Radius.control).fill(over ? Color(Tokens.Color.brandNavyRaised) : .clear))
                .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.control).strokeBorder(refused ? Color(Tokens.Color.libraryDanger) : .clear, lineWidth: 2))
                .contentShape(Rectangle())
        }
        .buttonStyle(PlainPress())
        .modifier(Shake(animatableData: CGFloat(shakes[target ?? LibraryView.rootDrop] ?? 0)))
        .onDrop(of: [LibraryDrag.type], delegate: dropDelegate(target, folder: false))
        .accessibilityLabel(name)
        .accessibilityIdentifier(target == nil ? "crumb-root" : "crumb")
        .accessibilityValue(current ? "current" : "")
    }

    private func actions(folderId: String?, trash: [TrashItem], width: Double, empty: Bool, count: Int) -> some View {
        let compact = width <= 560
        return HStack(spacing: LibraryMetrics.actionsGap) {
            if share.on { sharedLink(width: width) }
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
                            .foregroundStyle(Color(Tokens.Color.brandNavy))
                            .background(RoundedRectangle(cornerRadius: 10).fill(Color(Tokens.Color.brandLavender)))
                            .accessibilityIdentifier("trash-count")
                    }
                }
                .foregroundStyle(Color(Tokens.Color.panelTextStrong))
                .padding(.horizontal, 10)
                .frame(minHeight: LibraryMetrics.buttonHeight)
                .background(
                    RoundedRectangle(cornerRadius: Tokens.Radius.control)
                        .fill(showTrash || dropTarget == LibraryView.trashDrop ? Color(Tokens.Color.brandNavyRaised) : .clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Tokens.Radius.control)
                        .strokeBorder(dropTarget == LibraryView.trashDrop ? Color(Tokens.Color.brandLavender) : .clear, lineWidth: 2)
                )
                .opacity(showTrash || dropTarget == LibraryView.trashDrop ? 1 : 0.85)
                .contentShape(Rectangle())
            }
            .buttonStyle(PlainPress())
            .onDrop(of: [LibraryDrag.type], delegate: trashDelegate())
            .accessibilityLabel(strings.trash)
            .accessibilityIdentifier("open-trash")
            .accessibilityValue(showTrash ? "current" : "\(trash.count)")
            if !showTrash, selecting {
                // While selecting, the count takes the Select button's place.
                Text(strings.selectedCount(count))
                    .font(.canvas(size: Tokens.Font.Size.body, weight: .heavy))
                    .foregroundStyle(Color(Tokens.Color.white))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 6)
                    .accessibilityIdentifier("selection-count")
            } else if !showTrash, !empty {
                LibraryButton(
                    kind: .secondary, title: strings.select, icon: .listChecks, tint: Tokens.Color.panelTextStrong, compact: compact,
                    identifier: "select-button"
                ) {
                    menuFor = nil
                    selecting = true
                }
            }
            LibraryButton(
                kind: .secondary, title: strings.newFolderName, icon: .folderPlus, tint: Tokens.Color.panelTextStrong, compact: compact,
                identifier: "new-folder"
            ) {
                if showTrash { model.route = .library(folder: nil, trash: false) }
                newFolder(showTrash ? nil : folderId)
            }
            LibraryButton(kind: .primary, title: strings.newBoard, icon: .plus, compact: compact, identifier: "new-board") {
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
            BrandMark(size: LibraryMetrics.emptyMark)
                .background(
                    RoundedRectangle(cornerRadius: 16 + 8).fill(Color(Tokens.Color.brandLavender)).padding(-8)
                )
                .padding(.bottom, 4)
            Text(folderId == nil ? strings.noBoardsYet : strings.folderEmpty)
                .font(.canvas(size: Tokens.Font.Size.title, weight: .bold))
                .foregroundStyle(Color(LibraryMetrics.ink))
                .accessibilityIdentifier("library-empty")
            LibraryButton(kind: .primary, title: strings.newBoard, icon: .plus, identifier: "new-board-empty") { newBoard(folderId) }
        }
        .padding(.top, height * 0.12)
    }

    private func grid(_ items: [LibraryEntry], readOnly: Set<String>, counts: [String: Int], selected: Set<String>, narrow: Bool) -> some View {
        let gap = narrow ? LibraryMetrics.cardGapNarrow : LibraryMetrics.cardGap
        let least = narrow ? LibraryMetrics.cardMinNarrow : LibraryMetrics.cardMin
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: least), spacing: gap, alignment: .top)], alignment: .leading, spacing: gap) {
            ForEach(items, id: \.id) { item in
                card(item, readOnly: readOnly.contains(item.id), count: counts[item.id] ?? 0, isSelected: selecting && selected.contains(item.id))
            }
        }
    }

    private func card(_ item: LibraryEntry, readOnly: Bool, count: Int, isSelected: Bool) -> some View {
        let folder = item.kind == .folder
        let over = folder && dropTarget == item.id
        let refused = (over && dropInvalid) || flashed == item.id
        let lifted = hovered == item.id || isSelected
        let dragged = drag.dragging.contains(item.id)
        let shape = UnevenRoundedRectangle(topLeadingRadius: 13, bottomLeadingRadius: 0, bottomTrailingRadius: 0, topTrailingRadius: 13)
        let card = VStack(spacing: 0) {
            Button {
                if renaming != nil { return }
                if selecting {
                    withAnimation(springAnimation) { toggle(item.id) }
                    return
                }
                model.route = folder ? .library(folder: item.id, trash: false) : .board(item.id)
            } label: {
                ZStack {
                    Color(folder ? Tokens.Color.libraryFolderPreview : Tokens.Color.black)
                    if folder {
                        IconGlyph(icon: .folder, size: LibraryMetrics.folderIcon).foregroundStyle(Color(LibraryMetrics.ink))
                    } else if let board = snapshots[item.id] {
                        BoardThumbnail(id: item.id, board: board, version: model.boardsVersion, pictures: pictures)
                    }
                    if isSelected { Color(Tokens.Color.brandLavender).opacity(0.3).allowsHitTesting(false) }
                }
                .overlay(alignment: .topLeading) {
                    if selecting { SelectCheck(selected: isSelected).padding(8) }
                }
                .overlay(alignment: .bottomTrailing) {
                    if folder, count > 0 {
                        Text("\(count)")
                            .font(.canvas(size: 12, weight: .heavy))
                            .foregroundStyle(Color(LibraryMetrics.ink))
                            .padding(.horizontal, 8)
                            .frame(minWidth: 24, minHeight: 22)
                            .background(Capsule().fill(Color(Tokens.Color.white)).strokeBorder(Color(LibraryMetrics.line), lineWidth: 1))
                            .padding(10)
                            .accessibilityLabel(strings.items(count))
                            .accessibilityIdentifier("folder-count")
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
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            // Outside the button's label, so it is an element of its own.
            .overlay(alignment: .topTrailing) {
                if sharedAncestor(item.id) != nil {
                    SharedBadge(people: model.account?.shared.ownedCounts[item.id] ?? 0).padding(8).allowsHitTesting(false)
                }
            }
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
                if !selecting {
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
                .accessibilityLabel(strings.moreActions)
                .accessibilityIdentifier("card-menu")
                .accessibilityValue(item.name)
                }
            }
            .padding(.leading, 12)
            .padding([.trailing, .vertical], 6)
            .frame(minHeight: LibraryMetrics.footerHeight)
        }
        .background(RoundedRectangle(cornerRadius: Tokens.Radius.card).fill(Color(Tokens.Color.white)))
        .overlay(
            RoundedRectangle(cornerRadius: Tokens.Radius.card)
                .strokeBorder(
                    Color(isSelected ? Tokens.Color.brandNavy : hovered == item.id ? Tokens.Color.brandLavender : LibraryMetrics.line),
                    lineWidth: isSelected ? 2 : 1
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: Tokens.Radius.card + 2)
                .strokeBorder(refused ? Color(Tokens.Color.libraryDanger) : over ? Color(Tokens.Color.accentBase) : .clear, lineWidth: 2)
                .padding(-4)
        )
        .shadow(lifted ? Tokens.Shadow.cardHover : Tokens.Shadow.card)
        .offset(y: reduceMotion ? 0 : isSelected ? -3 : hovered == item.id ? -2 : 0)
        .opacity(dragged ? 0.4 : 1)
        .scaleEffect(reduceMotion ? 1 : dragged ? 0.96 : bounced == item.id ? 1.05 : 1)
        .modifier(Shake(animatableData: CGFloat(shakes[item.id] ?? 0)))
        .animation(.easeOut(duration: Tokens.Duration.fast), value: hovered == item.id)
        .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.6), value: isSelected)
        .animation(reduceMotion ? nil : .easeOut(duration: Tokens.Duration.fast), value: dragged)
        .onHover { inside in
            if inside { hovered = item.id } else if hovered == item.id { hovered = nil }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("library-card")
        .noteFrame("card-\(item.id)", in: LibraryView.space)
        // Dragging starts in `LibraryDragHost` (a long press, with the selection).
        return Group {
            if folder {
                card.onDrop(of: [LibraryDrag.type], delegate: dropDelegate(item.id, folder: true))
            } else {
                card
            }
        }
    }

    /// "Shared with me", with how many shares are new (collaboration §1.9).
    private func sharedLink(width: Double) -> some View {
        let unopened = model.account?.shared.unopened ?? 0
        return Button {
            model.route = .shared(folder: nil)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "person.2").font(.system(size: 14, weight: .semibold))
                if width > 720 { Text(strings.sharedWithMe).font(.canvas(size: LibraryMetrics.trashFont, weight: .bold)).lineLimit(1) }
                if unopened > 0 {
                    Text("\(unopened)")
                        .font(.canvas(size: 12, weight: .bold))
                        .padding(.horizontal, 6)
                        .frame(minWidth: 20, minHeight: 20)
                        .foregroundStyle(Color(Tokens.Color.brandNavy))
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color(Tokens.Color.brandLavender)))
                        .accessibilityIdentifier("shared-new-count")
                }
            }
            .foregroundStyle(Color(Tokens.Color.panelTextStrong))
            .padding(.horizontal, 10)
            .frame(minHeight: LibraryMetrics.buttonHeight)
            .opacity(0.85)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainPress())
        .accessibilityLabel(strings.sharedWithMe)
        .accessibilityIdentifier("open-shared")
        .accessibilityValue("\(unopened)")
    }

    // ── The selection bar and the toast ───────────────────────────────

    private func bottom(order: [String], selected: [String]) -> some View {
        VStack(spacing: 10) {
            Spacer(minLength: 0)
            if let toast {
                UndoToastView(toast: toast) { undo(toast.undo ?? []) }
                    .noteFrame("toast", in: LibraryView.space)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
            if selecting, !showTrash {
                SelectionBar(
                    count: selected.count, allSelected: !order.isEmpty && selected.count == order.count, empty: order.isEmpty,
                    selectAll: {
                        let all = !order.isEmpty && selected.count == order.count
                        withAnimation(springAnimation) { chosen = all ? [] : order }
                    },
                    move: { dialog = .move(selected) },
                    delete: { dialog = .deleteMany(selected) },
                    done: { withAnimation(springAnimation) { exitSelection() } }
                )
                .noteFrame("selection-bar", in: LibraryView.space)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(springAnimation, value: selecting)
        .animation(springAnimation, value: toast)
    }

    /// ⌘A selects everything on the page (§15, the library); Escape and
    /// Delete are on the selection bar's Done and Delete.
    @ViewBuilder
    private func shortcuts(order: [String]) -> some View {
        if !showTrash, !order.isEmpty, renaming == nil, dialog == nil {
            Button("") {
                selecting = true
                chosen = order
            }
            .keyboardShortcut("a", modifiers: .command)
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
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
            menuRow(strings.rename, .pencil, identifier: "menu-rename", disabled: readOnly) { renaming = item.id }
            menuRow(strings.moveTo, .folderInput, identifier: "menu-move") { dialog = .move([item.id]) }
            if share.on {
                menuRow(strings.share, .circleUser, identifier: "share-item") {
                    share.share(ShareTarget(id: item.id, kind: item.kind, title: item.name))
                }
            }
            // iPad only: this board alone, in the format of Settings → Export, to the share sheet.
            if item.kind == .canvas {
                menuRow(strings.exportBoard, .chevronDown, identifier: "menu-export") { ExportRunner.shared.run(only: item.id) }
            }
            menuRow(strings.deleteAction, .trash2, identifier: "menu-delete", danger: true) { dialog = .delete(item) }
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
    private func dialogs(items: [LibraryEntry], byId: [String: LibraryEntry], folderId: String?) -> some View {
        switch dialog {
        case .move(let ids):
            moveDialog(ids, items: items, byId: byId, folderId: folderId)
        case .moveShared(let folder, let ids, let target):
            LibraryModal(title: strings.moveTo, identifier: "move-shared-dialog", onClose: { dialog = nil }) {
                DialogText(text: strings.moveIntoShared(byId[folder]?.name ?? ""), identifier: "move-shared-text")
                DialogActions {
                    LibraryButton(kind: .secondary, title: strings.cancel, identifier: "dialog-cancel") { dialog = nil }
                    LibraryButton(kind: .primary, title: strings.move, identifier: "move-shared-confirm") {
                        dialog = nil
                        moveIds(ids, target, confirmed: true)
                        exitSelection()
                    }
                }
            }
        case .deleteMany(let ids):
            LibraryModal(title: strings.deleteItemsTitle(selectionRoots(ids, items).count), onClose: { dialog = nil }) {
                DialogText(text: strings.deleteItemsText, identifier: "delete-text")
                DialogActions {
                    LibraryButton(kind: .secondary, title: strings.cancel, identifier: "dialog-cancel") { dialog = nil }
                    LibraryButton(kind: .destructive, title: strings.deleteAction, identifier: "delete-many-confirm") {
                        dialog = nil
                        removeWithUndo(ids)
                        exitSelection()
                    }
                }
            }
        case .delete(let item):
            LibraryModal(title: strings.deleteOneTitle(item.name), onClose: { dialog = nil }) {
                DialogText(text: item.kind == .folder ? strings.toTrashFolder(inside(item, items)) : strings.toTrashCanvas, identifier: "delete-text")
                if share.on, let people = model.account?.shared.ownedCounts[item.id], people > 0 {
                    DialogText(text: strings.ownerDeleteShared(people), identifier: "delete-shared-text").padding(.top, 8)
                }
                DialogActions {
                    LibraryButton(kind: .secondary, title: strings.cancel, identifier: "dialog-cancel") { dialog = nil }
                    LibraryButton(kind: .destructive, title: strings.deleteAction, identifier: "delete-confirm") {
                        dialog = nil
                        removeWithUndo([item.id])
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

    /// "Move to…" for one item or the selection: the top level, every folder
    /// the items may go into (where they all are already: disabled), and
    /// "New folder…", which makes a folder here, moves them in and names it.
    private func moveDialog(_ ids: [String], items: [LibraryEntry], byId: [String: LibraryEntry], folderId: String?) -> some View {
        func pathOf(_ folder: LibraryEntry) -> String {
            var names = [folder.name]
            var at = resolveParent(folder, byId)
            while let here = at, names.count < 32, let parent = byId[here] {
                names.insert(parent.name, at: 0)
                at = resolveParent(parent, byId)
            }
            return names.joined(separator: " / ")
        }
        let roots = selectionRoots(ids, items)
        let one = roots.count == 1 ? byId[roots[0]] : nil
        let folders: [(id: String?, label: String, verdict: DropVerdict)] = items
            .filter { $0.kind == .folder }
            .map { (id: Optional($0.id), label: pathOf($0), verdict: dropVerdict(roots, $0.id, items)) }
            .filter { $0.verdict != .invalid }
            .sorted { $0.label.localizedCompare($1.label) == .orderedAscending }
        let targets = [(id: String?.none, label: strings.moveTopLevel, verdict: dropVerdict(roots, nil, items))] + folders
        return LibraryModal(title: one.map { strings.moveOneTitle($0.name) } ?? strings.moveItemsTitle(roots.count), onClose: { dialog = nil }) {
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(Array(targets.enumerated()), id: \.offset) { _, target in
                        let disabled = target.verdict != .move
                        moveRow(target.label, .folder, identifier: "move-target", disabled: disabled) {
                            dialog = nil
                            moveIds(roots, target.id)
                            exitSelection()
                        }
                    }
                    moveRow(strings.moveNewFolder, .folderPlus, identifier: "move-new-folder", disabled: false) {
                        dialog = nil
                        guard let library else { return }
                        let id = library.create(.folder, strings.newFolderName, folderId)
                        library.moveMany(roots, into: id)
                        exitSelection()
                        renaming = id
                    }
                }
            }
            .frame(maxHeight: 340)
            .scrollBounceBehavior(.basedOnSize)
            DialogActions {
                LibraryButton(kind: .secondary, title: strings.cancel, identifier: "dialog-cancel") { dialog = nil }
            }
        }
    }

    private func moveRow(_ label: String, _ icon: CanvasIcon, identifier: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                IconGlyph(icon: icon, size: 16)
                Text(label).font(.canvas(size: Tokens.Font.Size.body)).lineLimit(1)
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
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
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
            text: $value, font: .canvas(size: 16, weight: .bold), colour: UIColor(Color(LibraryMetrics.ink)), selectAll: true, label: Strings.current.name,
            identifier: "rename-field", onSubmit: { finish(trimmed) }, onEnd: { finish(trimmed) }, onEscape: { finish(nil) }
        )
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 32, maxHeight: 32)
        .background(
            RoundedRectangle(cornerRadius: Tokens.Radius.md).fill(Color(Tokens.Color.white)).strokeBorder(Color(Tokens.Color.accentBase), lineWidth: 1)
        )
    }
}
