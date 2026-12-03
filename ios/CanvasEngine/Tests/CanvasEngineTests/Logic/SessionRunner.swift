// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
@testable import CanvasEngine

/// A whole board session, headless: the real `BoardEngine` mounted with
/// `mountBoard`, driven by pointer, wheel and key events on a virtual clock.
/// The twin of web/src/test/logic/fns/session.ts (which does the same through
/// a stand-in DOM).

private func bad(_ what: String) -> JSON.AccessError { JSON.AccessError(description: what) }

private func flag(_ op: JSON, _ key: String) -> Bool { op[key] == .bool(true) }

func runSession(_ i: JSON) throws -> JSON {
    let clock = VirtualClock()
    let view = i["view"]
    let dpr = try view?.num("dpr") ?? 1
    let engine = BoardEngine(try Board(i.get("board")), clock: clock, createId: countingIdSource())
    let pencilOnly = PencilOnlyStore(state: try i["pencilOnly"].map { try PencilOnlyState($0) } ?? PencilOnlyState())
    let mount = mountBoard(engine, pencilOnly: pencilOnly, touchscreen: flag(i, "touchscreen"))
    mount.resize(width: try view?.num("width") ?? 1024, height: try view?.num("height") ?? 768, dpr: dpr)
    defer {
        mount.unmount()
        engine.dispose()
    }

    var down: Set<Int> = []
    var edit: LiveEdit?
    var editIds: [String] = []
    var clipboardText: String?

    func pointerEvent(_ op: JSON, _ type: String) throws -> PointerEvent {
        let id = try op.get("id").int()
        guard let kind = PointerKind(rawValue: try op.str("kind")) else { throw bad("unknown pointer kind") }
        var event = PointerEvent(pointerId: id, kind: kind, position: Point(x: try op.num("x"), y: try op.num("y")))
        event.altKey = flag(op, "altKey")
        event.ctrlKey = flag(op, "ctrlKey")
        event.metaKey = flag(op, "metaKey")
        event.shiftKey = flag(op, "shiftKey")
        event.button = try op["button"]?.int() ?? 0
        event.buttons = try op["buttons"]?.int() ?? (type == "up" || type == "cancel" ? 0 : down.contains(id) || type == "down" ? 1 : 0)
        event.detail = try op["detail"]?.int() ?? (type == "down" ? 1 : 0)
        if let coalesced = op["coalesced"], !coalesced.isNull {
            event.coalesced = try coalesced.array().map { pair in
                let xy = try pair.array()
                return Point(x: try xy[0].double(), y: try xy[1].double())
            }
        }
        return event
    }

    func snapshot() -> JSON {
        let history = engine.historyPosition
        return [
            "at": .out(clock.now),
            "board": engine.board.json,
            "camera": engine.camera.json,
            "history": ["index": .out(history.index), "length": .out(history.length)],
            "lastPointer": engine.lastPointer?.json ?? .null,
            "live": engine.localLive?.json ?? .null,
            "pencilOnly": pencilOnly.getSnapshot().json,
            "pressConsumed": .bool(engine.pressConsumed),
            "preview": sessionPreviewJson(engine.preview.circle),
            "ui": engine.state.json,
            "unsaved": .bool(!sameBoard(engine.board, engine.committedBoard)),
        ]
    }

    func applyRemote(_ op: JSON) throws {
        let remove = Set(try op["remove"]?.array().map { try $0.string() } ?? [])
        let onlyCurrent = flag(op, "onlyCurrent")
        let images = try op["images"]?.array().map { try BoardImage($0) } ?? []
        let strokes = try op["strokes"]?.array().map { try Stroke($0) } ?? []
        let texts = try op["texts"]?.array().map { try TextBox($0) } ?? []
        func put<T>(_ list: [T], _ incoming: [T], _ current: Bool, _ id: (T) -> String) -> [T] {
            var next = list.filter { !remove.contains(id($0)) }
            for item in incoming {
                if let index = next.firstIndex(where: { id($0) == id(item) }) {
                    next[index] = item
                } else if current || !onlyCurrent {
                    next.append(item)
                }
            }
            return next
        }
        engine.applyRemote { board, current in
            var next = board
            next.images = put(board.images, images, current) { $0.id }
            next.strokes = put(board.strokes, strokes, current) { $0.id }
            next.texts = put(board.texts, texts, current) { $0.id }
            return next
        }
    }

    func call(_ method: String, _ args: [JSON]) throws {
        func arg(_ index: Int) throws -> JSON {
            guard index < args.count else { throw bad("session: \(method) needs argument \(index)") }
            return args[index]
        }
        func choice<T: RawRepresentable>(_ index: Int) throws -> T where T.RawValue == String {
            guard let value = T(rawValue: try arg(index).string()) else { throw bad("session: bad argument for \(method)") }
            return value
        }
        switch method {
        case "centerOn": engine.centerOn(try Point(arg(0)))
        case "clearBoard": engine.clearBoard()
        case "deactivateImage": engine.deactivateImage()
        case "deleteActiveImage": engine.deleteActiveImage()
        case "dismissNotice": engine.dismissNotice()
        case "escape": engine.escape()
        case "finishOpenActions": engine.finishOpenActions()
        case "forgetShownHeight": engine.forgetShownHeight(try arg(0).string())
        case "noteShownHeight": engine.noteShownHeight(try arg(0).string(), try arg(1).double())
        case "redo": engine.redo()
        case "resetCamera": engine.resetCamera()
        case "select": engine.select(try arg(0).array().map { try $0.string() })
        case "setBrush": engine.setBrush(try choice(0))
        case "setCamera": engine.setCamera(try Camera(arg(0)))
        case "setColor": engine.setColor(try arg(0).string())
        case "setEditingText": engine.setEditingText(try arg(0).isNull ? nil : arg(0).string())
        case "setOpacity": engine.setOpacity(try arg(0).double())
        case "setShape": engine.setShape(try choice(0))
        case "setSize": engine.setSize(try arg(0).double())
        case "setSliderPreview": engine.setSliderPreview(try arg(0).bool())
        case "setTool": engine.setTool(try choice(0))
        case "showNotice": engine.showNotice(try arg(0).string())
        case "toggleGrid": engine.toggleGrid()
        case "toggleHints": engine.toggleHints()
        case "toggleLatex": engine.toggleLatex()
        case "undo": engine.undo()
        case "zoomAt": engine.zoomAt(try Point(arg(0)), try arg(1).double())
        case "zoomAtCenter": engine.zoomAtCenter(try arg(0).double())
        default: throw bad("session: BoardEngine.\(method) is not callable here")
        }
    }

    var returned: [JSON] = []
    var snapshots: [JSON] = []
    for op in try i.list("ops") {
        var result: JSON = .null
        let name = try op.str("op")
        switch name {
        case "down", "move", "up", "cancel", "leave":
            let event = try pointerEvent(op, name)
            switch name {
            case "down":
                mount.pointerDown(event)
                down.insert(event.pointerId)
            case "move": mount.pointerMove(event)
            case "up":
                mount.pointerUp(event)
                down.remove(event.pointerId)
            case "cancel":
                mount.pointerCancel(event)
                down.remove(event.pointerId)
            default: mount.pointerLeave(event)
            }
        case "dblclick":
            mount.doubleClick(Point(x: try op.num("x"), y: try op.num("y")))
        case "wheel":
            var event = WheelEvent(
                position: Point(x: try op.num("x"), y: try op.num("y")), deltaX: try op["deltaX"]?.double() ?? 0,
                deltaY: try op["deltaY"]?.double() ?? 0
            )
            event.deltaMode = try op["deltaMode"]?.int() ?? 0
            event.altKey = flag(op, "altKey")
            event.ctrlKey = flag(op, "ctrlKey")
            event.metaKey = flag(op, "metaKey")
            event.shiftKey = flag(op, "shiftKey")
            mount.wheel(event)
        case "key":
            let event = try KeyEvent(op)
            if flag(op, "up") {
                mount.keyUp(event)
                result = false
            } else {
                result = .bool(mount.keyDown(event))
            }
        case "copy":
            // Cmd+C / Cmd+X; the marker then goes to the system clipboard.
            mount.keyDown(KeyEvent(key: flag(op, "cut") ? "x" : "c", metaKey: true))
            if let text = mount.takeClipboardText() { clipboardText = text }
            result = .bool(clipboardText != nil)
        case "paste":
            let text = try op["text"].flatMap { $0.isNull ? nil : try $0.string() } ?? clipboardText ?? ""
            mount.paste(text)
        case "blur":
            mount.blur()
        case "resize":
            mount.resize(width: try op.num("width"), height: try op.num("height"), dpr: try op["dpr"]?.double() ?? dpr)
        case "advance":
            clock.advance(try op.num("ms"))
        case "call":
            try call(try op.str("method"), try op["args"]?.array() ?? [])
        case "set":
            if let value = op["pressConsumed"] { engine.pressConsumed = try value.bool() }
            if let value = op["lastPointer"] { engine.lastPointer = value.isNull ? nil : try Point(value) }
        case "content":
            switch try op.str("fn") {
            case "deleteSelection": result = .bool(deleteSelection(engine))
            case "deleteActive": deleteActive(engine)
            case "moveActiveImageLayer": moveActiveImageLayer(engine, try op.get("direction").int())
            case "placeContent":
                let source = try op.get("source")
                placeContent(
                    engine, try BoardContent(source), width: try source.num("width"), height: try source.num("height"),
                    try Point(op.get("center"))
                )
            case "createTextAt": createTextAt(engine, try Point(op.get("at")))
            case "createTextAtPointer": createTextAtPointer(engine)
            case "setText": setText(engine, try op.str("id"), try op.str("text"))
            case "growText": growText(engine, try op.str("id"), try op.num("height"))
            case "deleteText": deleteText(engine, try op.str("id"))
            case "activateAt": result = .bool(activateAt(engine, try Point(op.get("point")), nil))
            default: throw bad("session: unknown content fn")
            }
        case "edit":
            let action = try op.str("action")
            if action == "start" {
                editIds = try op.list("ids").map { try $0.string() }
                edit = LiveEdit(engine, editIds)
            } else if let edit {
                switch action {
                case "move": edit.update(moveItems(edit.start, editIds, try op.num("dx"), try op.num("dy")))
                case "scale": edit.update(scaleItems(edit.start, editIds, try Point(op.get("origin")), try op.num("factor")))
                case "finish": edit.finish()
                case "cancel": edit.cancel()
                default: throw bad("session: unknown edit action \(action)")
                }
            } else {
                throw bad("session: edit before start")
            }
        case "remote":
            try applyRemote(op)
        case "snapshot":
            snapshots.append(snapshot())
        default:
            throw bad("session: unknown op \(name)")
        }
        returned.append(result)
    }
    snapshots.append(snapshot())
    return ["returned": .array(returned), "snapshots": .array(snapshots)]
}
