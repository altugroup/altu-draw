// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
@testable import CanvasEngine

/// Selecting several items in the library and moving them (spec §17.2
/// "Selecting several"): the twin of web/src/test/logic/fns/librarySelection.ts.

private func strings(_ json: JSON) throws -> [String] { try json.array().map { try $0.string() } }

private func optionalString(_ json: JSON) throws -> String? { json.isNull ? nil : try json.string() }

private func item(_ json: JSON) throws -> LibraryItem {
    guard let kind = LibraryKind(rawValue: try json.str("kind")) else { throw JSON.AccessError(description: "unknown library kind") }
    return LibraryItem(
        createdAt: try json.num("createdAt"), id: try json.str("id"), kind: kind, name: try json.str("name"),
        parentId: try optionalString(json.get("parentId")), sortOrder: try json.num("sortOrder")
    )
}

private func out(_ ids: [String]) -> JSON { .array(ids.map(JSON.string)) }

let LIBRARY_SELECTION_LOGIC_FNS: [String: LogicFn] = {
    var fns: [String: LogicFn] = [:]
    fns["librarySelection.toggleSelected"] = { i in
        out(toggleSelected(try strings(i.get("selected")), try i.str("id")))
    }
    fns["librarySelection.selectRange"] = { i in
        out(selectRange(try strings(i.get("order")), try strings(i.get("selected")), try optionalString(i.get("anchor")), try i.str("target")))
    }
    fns["librarySelection.selectionRoots"] = { i in
        out(selectionRoots(try strings(i.get("ids")), try i.list("items").map(item)))
    }
    fns["librarySelection.movePlan"] = { i in
        movePlan(try strings(i.get("ids")), try optionalString(i.get("target")), try i.list("items").map(item)).map(out) ?? .null
    }
    fns["librarySelection.dropVerdict"] = { i in
        .string(dropVerdict(try strings(i.get("ids")), try optionalString(i.get("target")), try i.list("items").map(item)).rawValue)
    }
    return fns
}()
