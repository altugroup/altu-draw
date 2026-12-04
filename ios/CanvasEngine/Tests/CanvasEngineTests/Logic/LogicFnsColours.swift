// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
@testable import CanvasEngine

/// The account's quick and custom colours (spec §9.3): the twin of
/// web/src/test/logic/fns/colours.ts.

private func strings(_ json: JSON) throws -> [String] { try json.array().map { try $0.string() } }

private func out(_ list: [String]) -> JSON { .array(list.map(JSON.string)) }

/// A JSON value as Foundation sees it (what the store hands `normalizeColourPrefs`).
private func foundation(_ json: JSON) -> Any? {
    switch json {
    case .null: return nil
    case .bool(let value): return value
    case .number(let value): return value
    case .string(let value): return value
    case .array(let items): return items.map { foundation($0) as Any }
    case .object(let fields): return fields.mapValues { foundation($0) as Any }
    }
}

private func target(_ json: JSON) throws -> QuickDropTarget {
    guard let kind = QuickDropTarget.Kind(rawValue: try json.str("kind")) else { throw JSON.AccessError(description: "unknown drop kind") }
    return QuickDropTarget(index: try json.get("index").int(), kind: kind)
}

private func prefs(_ value: ColourPrefs) -> JSON { ["custom": out(value.custom), "quick": out(value.quick)] }

let COLOUR_LOGIC_FNS: [String: LogicFn] = {
    var fns: [String: LogicFn] = [:]
    fns["quickColours.constants"] = { _ in
        [
            "CUSTOM_COLOURS_MAX": .out(CUSTOM_COLOURS_MAX), "DEFAULT_COLOUR_PREFS": prefs(DEFAULT_COLOUR_PREFS),
            "QUICK_COLOURS_MAX": .out(QUICK_COLOURS_MAX), "QUICK_COLOURS_MIN": .out(QUICK_COLOURS_MIN),
        ]
    }
    fns["quickColours.parseHexColour"] = { i in parseHexColour(try i.str("text")).map(JSON.string) ?? .null }
    fns["quickColours.isHexColour"] = { i in .bool(isHexColour(foundation(try i.get("value")))) }
    fns["quickColours.quickColoursFull"] = { i in .bool(quickColoursFull(try strings(i.get("quick")), try i.str("colour"))) }
    fns["quickColours.quickDropTarget"] = { i in
        let t = quickDropTarget(try i.list("centres").map { try $0.double() }, try i.num("x"), try i.get("full").bool())
        return ["index": .out(t.index), "kind": .string(t.kind.rawValue)]
    }
    fns["quickColours.dropQuickColour"] = { i in
        out(dropQuickColour(try strings(i.get("quick")), try i.str("colour"), try target(i.get("target"))))
    }
    fns["quickColours.moveQuickColour"] = { i in
        out(moveQuickColour(try strings(i.get("quick")), try i.get("from").int(), try i.get("to").int()))
    }
    fns["quickColours.removeQuickColour"] = { i in out(removeQuickColour(try strings(i.get("quick")), try i.get("index").int())) }
    fns["quickColours.addCustomColour"] = { i in out(addCustomColour(try strings(i.get("custom")), try i.str("colour"))) }
    fns["quickColours.editCustomColour"] = { i in
        out(editCustomColour(try strings(i.get("custom")), try i.get("index").int(), try i.str("colour")))
    }
    fns["quickColours.removeCustomColour"] = { i in out(removeCustomColour(try strings(i.get("custom")), try i.get("index").int())) }
    fns["quickColours.normalizeColourPrefs"] = { i in prefs(normalizeColourPrefs(foundation(try i.get("value")))) }
    return fns
}()
