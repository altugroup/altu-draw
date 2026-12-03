// SPDX-License-Identifier: AGPL-3.0-or-later

/// The pure part of the library (folders and canvases).
/// Mirrors web/src/app/_lib/store/library.ts (`LibraryItem`, `resolveParent`).

public enum LibraryKind: String, Equatable, Sendable, CaseIterable {
    case folder
    case canvas
}

public struct LibraryItem: Equatable, Sendable {
    /// Milliseconds since 1970.
    public var createdAt: Double
    public var id: String
    public var kind: LibraryKind
    public var name: String
    /// The folder this sits in; nil at the top level.
    public var parentId: String?
    public var sortOrder: Double

    public init(createdAt: Double, id: String, kind: LibraryKind, name: String, parentId: String?, sortOrder: Double) {
        self.createdAt = createdAt
        self.id = id
        self.kind = kind
        self.name = name
        self.parentId = parentId
        self.sortOrder = sortOrder
    }
}

/// Where an item really sits. A parent that was deleted, or a loop two devices
/// made by moving folders into each other at once, puts it at the top level.
public func resolveParent(_ item: LibraryItem, _ byId: [String: LibraryItem]) -> String? {
    var seen: Set<String> = [item.id]
    var parentId = item.parentId
    // An empty id ends the walk, as it does in JavaScript (`while (parentId)`).
    while let current = parentId, !current.isEmpty {
        guard let parent = byId[current], parent.kind == .folder, !seen.contains(current) else { return nil }
        seen.insert(current)
        parentId = parent.parentId
    }
    return item.parentId
}
