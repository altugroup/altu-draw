// SPDX-License-Identifier: AGPL-3.0-or-later

/// Selecting several folders and boards in the library, and moving or
/// deleting them together (spec §17.2 "Selecting several"). The twin of
/// web/src/app/_lib/store/librarySelection.ts, checked by the vectors in
/// fixtures/logic/library.

/// What dropping (or "Move to…") the selection on a folder does.
public enum DropVerdict: String, Equatable, Sendable {
    /// At least one item moves.
    case move
    /// Everything is already there: nothing changes, nothing is refused.
    case none
    /// A folder would go into itself or into a folder inside it: refused (the gentle shake).
    case invalid
}

/// Tap or ⌘-click: `id` leaves the selection, or joins it at the end.
public func toggleSelected(_ selected: [String], _ id: String) -> [String] {
    selected.contains(id) ? selected.filter { $0 != id } : selected + [id]
}

/// Shift-click: everything from the anchor to `target`, in the page's order,
/// joins the selection. Without an anchor on the page only `target` joins.
/// The result is in page order; ids not on the page are dropped.
public func selectRange(_ order: [String], _ selected: [String], _ anchor: String?, _ target: String) -> [String] {
    guard let end = order.firstIndex(of: target) else { return order.filter { selected.contains($0) } }
    let start = anchor.flatMap { order.firstIndex(of: $0) }
    let from = start.map { min($0, end) } ?? end
    let to = start.map { max($0, end) } ?? end
    var keep = Set(selected)
    for index in from...to { keep.insert(order[index]) }
    return order.filter { keep.contains($0) }
}

private func mapOf(_ items: [LibraryItem]) -> [String: LibraryItem] {
    var byId: [String: LibraryItem] = [:]
    for item in items where byId[item.id] == nil { byId[item.id] = item }
    return byId
}

/// The selected items that are not inside another selected folder, in the
/// order given, each once: what a move or a delete acts on, and what the
/// counts count. Ids not in the library are left out.
public func selectionRoots(_ ids: [String], _ items: [LibraryItem]) -> [String] {
    let byId = mapOf(items)
    let chosen = Set(ids.filter { byId[$0] != nil })
    var out: [String] = []
    for id in ids where chosen.contains(id) && !out.contains(id) {
        var inside = false
        var seen: Set<String> = [id]
        var at = resolveParent(byId[id]!, byId)
        while let here = at, !here.isEmpty, !seen.contains(here) {
            if chosen.contains(here) {
                inside = true
                break
            }
            seen.insert(here)
            at = byId[here].flatMap { resolveParent($0, byId) }
        }
        if !inside { out.append(id) }
    }
    return out
}

/// Moving the selection into `target` (a folder id, or nil for the top
/// level): the ids that actually change folder, or nil when the move is
/// refused — `target` is not a folder of the library, or it is one of the
/// selected folders or inside one.
public func movePlan(_ ids: [String], _ target: String?, _ items: [LibraryItem]) -> [String]? {
    let byId = mapOf(items)
    if let target, byId[target]?.kind != .folder { return nil }
    let roots = selectionRoots(ids, items)
    // The target and every folder above it, by the stored parents.
    var above: Set<String> = []
    var at = target
    while let here = at, !here.isEmpty, !above.contains(here) {
        above.insert(here)
        at = byId[here]?.parentId
    }
    if roots.contains(where: { above.contains($0) }) { return nil }
    return roots.filter { resolveParent(byId[$0]!, byId) != target }
}

/// `movePlan` as one word: what a drop on `target` does.
public func dropVerdict(_ ids: [String], _ target: String?, _ items: [LibraryItem]) -> DropVerdict {
    guard let plan = movePlan(ids, target, items) else { return .invalid }
    return plan.isEmpty ? .none : .move
}
