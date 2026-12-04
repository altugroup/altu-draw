// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
@testable import CanvasEngine

/// The functions behind the logic vectors (fixtures/logic), by id: each takes
/// a case's `input` and returns the value to compare with `expected`, both in
/// the vectors' JSON form. The twin of web/src/test/logic/fns/*.ts — the
/// input key names are the ones those files read.

typealias LogicFn = (JSON) throws -> JSON

// ── JSON forms ─────────────────────────────────────────────────────────

extension Rect {
    init(_ json: JSON) throws {
        self.init(minX: try json.num("minX"), minY: try json.num("minY"), maxX: try json.num("maxX"), maxY: try json.num("maxY"))
    }

    var json: JSON { ["maxX": .out(maxX), "maxY": .out(maxY), "minX": .out(minX), "minY": .out(minY)] }
}

extension Camera {
    init(_ json: JSON) throws { self.init(x: try json.num("x"), y: try json.num("y"), zoom: try json.num("zoom")) }
    var json: JSON { ["x": .out(x), "y": .out(y), "zoom": .out(zoom)] }
}

extension Viewport {
    init(_ json: JSON) throws { self.init(dpr: try json.num("dpr"), height: try json.num("height"), width: try json.num("width")) }
}

extension Transform2D {
    var json: JSON { .array(values.map { JSON.out($0) }) }
}

extension PathStep {
    var json: JSON {
        switch self {
        case .move(let x, let y): return ["M", .out(x), .out(y)]
        case .line(let x, let y): return ["L", .out(x), .out(y)]
        case .arc(let cx, let cy, let r, let from, let to): return ["A", .out(cx), .out(cy), .out(r), .out(from), .out(to)]
        case .close: return ["Z"]
        }
    }
}

extension DrawRect {
    var json: JSON { [.out(x), .out(y), .out(w), .out(h)] }
}

extension DrawOp {
    var json: JSON {
        switch self {
        case .clearRect(let rect, let transform):
            return ["op": "clearRect", "rect": rect.json, "transform": transform.json]
        case .fillRect(let rect, let color, let alpha, let transform):
            return ["op": "fillRect", "alpha": .out(alpha), "color": .string(color), "rect": rect.json, "transform": transform.json]
        case .fill(let path, let rule, let color, let alpha, let shadowBlur, let shadowColor, let transform):
            return [
                "op": "fill", "alpha": .out(alpha), "color": .string(color), "path": .array(path.map(\.json)),
                "rule": .string(rule.rawValue), "shadowBlur": .out(shadowBlur), "shadowColor": shadowColor.map(JSON.string) ?? .null,
                "transform": transform.json,
            ]
        case .stroke(let path, let color, let alpha, let lineWidth, let lineCap, let lineJoin, let shadowBlur, let shadowColor, let transform):
            return [
                "op": "stroke", "alpha": .out(alpha), "color": .string(color), "lineCap": .string(lineCap.rawValue),
                "lineJoin": .string(lineJoin.rawValue), "lineWidth": .out(lineWidth), "path": .array(path.map(\.json)),
                "shadowBlur": .out(shadowBlur), "shadowColor": shadowColor.map(JSON.string) ?? .null, "transform": transform.json,
            ]
        case .drawImage(let file, let rect, let alpha, let transform):
            return ["op": "drawImage", "alpha": .out(alpha), "file": .string(file), "rect": rect.json, "transform": transform.json]
        }
    }
}

private func strings(_ json: JSON) throws -> [String] { try json.array().map { try $0.string() } }
private func out(_ values: [String]) -> JSON { .array(values.map(JSON.string)) }
private func out(_ value: Rect?) -> JSON { value?.json ?? .null }
private func direction(_ json: JSON) throws -> Int { try json.get("direction").int() }

private func layer(_ json: JSON) throws -> ImageLayer {
    guard let layer = ImageLayer(rawValue: try json.str("layer")) else { throw JSON.AccessError(description: "unknown layer") }
    return layer
}

private func recording(_ viewport: Viewport?) -> RecordingContext {
    guard let viewport else { return RecordingContext() }
    let size = sizeCanvas(viewport)
    return RecordingContext(width: Double(size.width), height: Double(size.height))
}

private func ops(_ ctx: RecordingContext) -> JSON { .array(ctx.ops.map(\.json)) }

/// Images are "loaded" unless their file hash is listed in `notLoaded`.
private func ready(_ input: JSON) throws -> ImageReady {
    let missing = Set(try input["notLoaded"].map(strings) ?? [])
    return { !missing.contains($0) }
}

// ── Token boards (history) ─────────────────────────────────────────────

private struct ItemPool {
    var items: [String: BoardItem] = [:]

    init(_ json: JSON) throws {
        for (token, value) in try json.object() {
            if value["geometry"] != nil {
                items[token] = .stroke(try Stroke(value))
            } else if value["text"] != nil {
                items[token] = .text(try TextBox(value))
            } else {
                items[token] = .image(try BoardImage(value))
            }
        }
    }

    func item(_ token: String) throws -> BoardItem {
        guard let item = items[token] else { throw JSON.AccessError(description: "unknown item token \(token)") }
        return item
    }

    func board(_ json: JSON) throws -> Board {
        var board = Board()
        for token in try strings(json.get("images")) { if case .image(let item) = try item(token) { board.images.append(item) } }
        for token in try strings(json.get("strokes")) { if case .stroke(let item) = try item(token) { board.strokes.append(item) } }
        for token in try strings(json.get("texts")) { if case .text(let item) = try item(token) { board.texts.append(item) } }
        return board
    }

    func token(_ item: BoardItem) -> String { items.first { $0.value == item }?.key ?? "?" }

    func tokens(_ board: Board) -> JSON {
        // Two tokens never hold equal values, so the value names the token.
        var byItem: [String: [(String, BoardItem)]] = [:]
        for (token, item) in items { byItem[item.id, default: []].append((token, item)) }
        func name(_ item: BoardItem) -> JSON { .string(byItem[item.id]?.first { $0.1 == item }?.0 ?? "?") }
        return [
            "images": .array(board.images.map { name(.image($0)) }),
            "strokes": .array(board.strokes.map { name(.stroke($0)) }),
            "texts": .array(board.texts.map { name(.text($0)) }),
        ]
    }
}

private func without(_ board: Board, _ remove: [BoardItem]) -> Board {
    var next = board
    next.images.removeAll { remove.contains(.image($0)) }
    next.strokes.removeAll { remove.contains(.stroke($0)) }
    next.texts.removeAll { remove.contains(.text($0)) }
    return next
}

private func runHistory(_ i: JSON) throws -> JSON {
    let pool = try ItemPool(i.get("items"))
    var history = History(try pool.board(i.get("initial")))
    func state(_ returned: JSON) -> JSON {
        [
            "canRedo": .out(history.canRedo), "canUndo": .out(history.canUndo), "current": pool.tokens(history.current),
            "index": .out(history.index), "length": .out(history.steps.count), "returned": returned, "version": .out(history.version),
        ]
    }
    var steps = [state(.null)]
    for op in try i.list("ops") {
        switch try op.str("op") {
        case "push":
            let returned = history.push(try pool.board(op.get("board")))
            steps.append(state(.out(returned)))
        case "amend":
            let returned = history.amend(try pool.board(op.get("board")))
            steps.append(state(.string(returned.rawValue)))
        case "undo", "redo":
            let live = try op["live"].map(pool.board) ?? history.current
            let foreign = Set(try op["foreign"].map(strings) ?? [])
            let board = try op.str("op") == "undo"
                ? history.undo(live, isForeign: { foreign.contains($0) })
                : history.redo(live, isForeign: { foreign.contains($0) })
            steps.append(state(board.map(pool.tokens) ?? .null))
        case "fold":
            // Won records, as BoardReplica.applyTo puts them on a board: a
            // tombstone drops its id, an item replaces the one with its id or
            // is appended to its list.
            let tombstones = Set(try op["tombstones"].map(strings) ?? [])
            let put = try (op["put"]?.array() ?? []).map { try pool.item($0.str("token")) }
            let apply = { (board: Board) -> Board in
                var next = board
                next.images.removeAll { tombstones.contains($0.id) }
                next.strokes.removeAll { tombstones.contains($0.id) }
                next.texts.removeAll { tombstones.contains($0.id) }
                for item in put {
                    switch item {
                    case .image(let item):
                        if let at = next.images.firstIndex(where: { $0.id == item.id }) { next.images[at] = item } else { next.images.append(item) }
                    case .stroke(let item):
                        if let at = next.strokes.firstIndex(where: { $0.id == item.id }) { next.strokes[at] = item } else { next.strokes.append(item) }
                    case .text(let item):
                        if let at = next.texts.firstIndex(where: { $0.id == item.id }) { next.texts[at] = item } else { next.texts.append(item) }
                    }
                }
                return next
            }
            let live = apply(try op["live"].map(pool.board) ?? history.current)
            history.fold(apply, live: live)
            steps.append(state(pool.tokens(live)))
        case "rewriteAll":
            let remove = try strings(op.get("remove")).map(pool.item)
            history.rewriteAll { without($0, remove) }
            steps.append(state(.null))
        case "rebase":
            let remove = try (op["remove"].map(strings) ?? []).map(pool.item)
            let add = try (op["add"]?.array() ?? []).map { entry in
                (item: try pool.item(entry.str("token")), onlyCurrent: try entry["onlyCurrent"]?.bool() ?? false)
            }
            history.rebase { board, isCurrent in
                var next = without(board, remove)
                for entry in add where !(entry.onlyCurrent && !isCurrent) {
                    switch entry.item {
                    case .image(let item): if !next.images.contains(item) { next.images.append(item) }
                    case .stroke(let item): if !next.strokes.contains(item) { next.strokes.append(item) }
                    case .text(let item): if !next.texts.contains(item) { next.texts.append(item) }
                    }
                }
                return next
            }
            steps.append(state(.null))
        case let other:
            throw JSON.AccessError(description: "history: unknown op \(other)")
        }
    }
    return ["steps": .array(steps)]
}

// ── Item-scoped undo with a replica (web: sequences.ts runItemScoped) ──

private func runItemScoped(_ i: JSON) throws -> JSON {
    let pool = try ItemPool(i.get("items"))
    let device = try i.str("device")
    let replica = BoardReplica.restore(device, try i["saved"].map(setFromJson), try i["clock"]?.int() ?? 0)
    var live = replica.board()
    var history = History(live)
    func isForeign(_ id: String) -> Bool {
        guard let record = replica.records[id] else { return false }
        return record.p != device
    }
    func stamps(_ records: [BoardRecord]) -> JSON {
        .array(records.map { record -> JSON in
            switch record {
            case .live(let live): return ["c": .out(live.c), "id": .string(live.id), "p": .string(live.p)]
            case .tombstone(let tombstone): return ["c": .out(tombstone.c), "id": .string(tombstone.id), "p": .string(tombstone.p), "x": 1]
            }
        })
    }
    func state(_ returned: JSON, _ sent: [BoardRecord]) -> JSON {
        [
            "board": pool.tokens(live), "canRedo": .out(history.canRedo), "canUndo": .out(history.canUndo),
            "k": .out(history.index), "n": .out(history.steps.count - 1), "returned": returned, "sent": stamps(sent),
        ]
    }
    var steps = [state(.null, [])]
    for op in try i.list("ops") {
        let name = try op.str("op")
        switch name {
        case "write", "amend":
            let tokens = try pool.board(op.get("board"))
            var board = live
            board.images = tokens.images
            board.strokes = tokens.strokes
            board.texts = tokens.texts
            let returned: JSON = name == "write" ? .out(history.push(board)) : .string(history.amend(board).rawValue)
            live = board
            steps.append(state(returned, replica.commit(live)))
        case "remote", "foreign":
            let won = replica.merge(try op.list("records").map(boardRecord))
            if !won.isEmpty {
                let next = replica.applyTo(live, won, true)
                if name == "remote" { history.fold({ replica.applyTo($0, won, true) }, live: next) }
                live = next
            }
            steps.append(state(.array(won.map { .string($0.id) }), []))
        case "undo", "redo":
            let board = name == "undo" ? history.undo(live, isForeign: isForeign) : history.redo(live, isForeign: isForeign)
            if let board { live = board }
            steps.append(state(.out(board != nil), board != nil ? replica.commit(live) : []))
        default:
            throw JSON.AccessError(description: "itemScoped: unknown op \(name)")
        }
    }
    return ["steps": .array(steps)]
}

// ── Untyped values (validate) ──────────────────────────────────────────

/// A vector's JSON as the engine's untyped value: `{"$num": …}` is the
/// number (harness.ts `fromJson`).
private func value(_ json: JSON) -> JSONValue {
    switch json {
    case .null: return .null
    case .bool(let value): return .bool(value)
    case .number(let value): return .number(value)
    case .string(let value): return .string(value)
    case .array(let items): return .array(items.map(value))
    case .object(let object):
        if object.count == 1, object["$num"] != nil, let number = try? json.double() { return .number(number) }
        return .object(object.mapValues(value))
    }
}

// ── Replicas (web/src/test/logic/fns/sequences.ts) ─────────────────────

/// `{"$ref": name}` anywhere in an op is replaced by an earlier op's result.
private func resolveRefs(_ json: JSON, _ slots: [String: JSON]) throws -> JSON {
    switch json {
    case .array(let items): return .array(try items.map { try resolveRefs($0, slots) })
    case .object(let object):
        if object.count == 1, case .string(let name)? = object["$ref"] {
            guard let slot = slots[name] else { throw JSON.AccessError(description: "unknown $ref \(name)") }
            return slot
        }
        return .object(try object.mapValues { try resolveRefs($0, slots) })
    default: return json
    }
}

/// A record in the vectors' JSON: a tombstone is `{c, id, p, x: 1}`.
private func boardRecord(_ json: JSON) throws -> BoardRecord {
    if json["x"] == .number(1) { return .tombstone(Tombstone(c: try json.get("c").int(), id: try json.str("id"), p: try json.str("p"))) }
    return .live(try recordFromJson(json))
}

private func boardRecordJson(_ record: BoardRecord) -> JSON {
    switch record {
    case .live(let live): return recordToJson(live)
    case .tombstone(let tombstone): return ["c": .out(tombstone.c), "id": .string(tombstone.id), "p": .string(tombstone.p), "x": 1]
    }
}

private func runBoardReplica(_ i: JSON) throws -> JSON {
    var replicas: [String: BoardReplica] = [:]
    for (name, initial) in try i.get("replicas").object() {
        replicas[name] = BoardReplica.restore(
            try initial.str("device"), try initial["saved"].map(setFromJson), try initial["clock"]?.int() ?? 0
        )
    }
    var slots: [String: JSON] = [:]
    var steps: [JSON] = []
    for raw in try i.list("ops") {
        let op = try resolveRefs(raw, slots)
        let on = try op.str("on")
        guard let replica = replicas[on] else { throw JSON.AccessError(description: "boardReplica: unknown replica \(on)") }
        let returned: JSON
        switch try op.str("op") {
        case "commit": returned = .array(replica.commit(try Board(op.get("board"))).map(boardRecordJson))
        case "merge": returned = .array(replica.merge(try op.list("records").map(boardRecord)).map(boardRecordJson))
        case "applyTo":
            returned = replica.applyTo(try Board(op.get("board")), try op.list("won").map(boardRecord), try op.flag("current")).json
        case "records": returned = .object(setToJson(replica.toRecordSet()))
        case "board": returned = replica.board().json
        case let other: throw JSON.AccessError(description: "boardReplica: unknown op \(other)")
        }
        if let slot = try raw["as"]?.string() { slots[slot] = returned }
        steps.append(["clock": .out(replica.clock), "returned": returned])
    }
    var final: [String: JSON] = [:]
    for (name, replica) in replicas {
        var state = setToJson(replica.toRecordSet())
        state["clock"] = .out(replica.clock)
        final[name] = .object(state)
    }
    return ["final": .object(final), "steps": .array(steps)]
}

// ── The registry ───────────────────────────────────────────────────────

let LOGIC_FNS: [String: LogicFn] = {
    var fns: [String: LogicFn] = [:]

    // geometry
    fns["geometry.distance"] = { i in .out(distance(try Point(i.get("a")), try Point(i.get("b")))) }
    fns["geometry.distanceToSegment"] = { i in
        .out(distanceToSegment(try Point(i.get("p")), try Point(i.get("a")), try Point(i.get("b"))))
    }
    fns["geometry.segmentDistance"] = { i in
        .out(segmentDistance(try Point(i.get("a")), try Point(i.get("b")), try Point(i.get("c")), try Point(i.get("d"))))
    }
    fns["geometry.segmentToRingDistance"] = { i in
        .out(segmentToRingDistance(try Point(i.get("a")), try Point(i.get("b")), try Point(i.get("center")), try i.num("r")))
    }
    fns["geometry.shapeFromDrag"] = { i in
        guard let kind = ShapeKind(rawValue: try i.str("kind")) else { throw JSON.AccessError(description: "unknown shape kind") }
        return shapeFromDrag(kind, try Point(i.get("start")), try Point(i.get("end")))?.json ?? .null
    }
    fns["geometry.outlinePolyline"] = { i in .array(outlinePolyline(try StrokeGeometry(i.get("geometry"))).map(\.json)) }
    fns["geometry.isClosedShape"] = { i in .out(isClosedShape(try StrokeGeometry(i.get("geometry")))) }
    fns["geometry.geometryBounds"] = { i in geometryBounds(try StrokeGeometry(i.get("geometry"))).json }
    fns["geometry.pointsBounds"] = { i in pointsBounds(try points(i.get("points"))).json }
    fns["geometry.padRect"] = { i in padRect(try Rect(i.get("rect")), try i.num("pad")).json }
    fns["geometry.unionRect"] = { i in
        let a = try i.get("a")
        return unionRect(a.isNull ? nil : try Rect(a), try Rect(i.get("b"))).json
    }
    fns["geometry.rectsOverlap"] = { i in .out(rectsOverlap(try Rect(i.get("a")), try Rect(i.get("b")))) }
    fns["geometry.strokeInkBounds"] = { i in strokeInkBounds(try Stroke(i.get("stroke"))).json }
    fns["geometry.translateGeometry"] = { i in
        translateGeometry(try StrokeGeometry(i.get("geometry")), try i.num("dx"), try i.num("dy")).json
    }
    fns["geometry.scaleGeometry"] = { i in
        scaleGeometry(try StrokeGeometry(i.get("geometry")), try Point(i.get("origin")), try i.num("factor")).json
    }
    fns["geometry.firstPoint"] = { i in firstPoint(try StrokeGeometry(i.get("geometry")))?.json ?? .null }

    // camera
    fns["camera.constants"] = { _ in
        [
            "INITIAL_CAMERA": INITIAL_CAMERA.json, "MAX_ZOOM": .out(MAX_ZOOM), "MIN_ZOOM": .out(MIN_ZOOM),
            "ZOOM_SLIDER": ["max": .out(ZOOM_SLIDER.max), "min": .out(ZOOM_SLIDER.min), "step": .out(ZOOM_SLIDER.step)],
        ]
    }
    fns["camera.clampZoom"] = { i in .out(clampZoom(try i.num("zoom"))) }
    fns["camera.toBoard"] = { i in toBoard(try Camera(i.get("camera")), try Point(i.get("screen"))).json }
    fns["camera.toScreen"] = { i in toScreen(try Camera(i.get("camera")), try Point(i.get("board"))).json }
    fns["camera.zoomAround"] = { i in zoomAround(try Camera(i.get("camera")), try Point(i.get("anchor")), try i.num("zoom")).json }
    fns["camera.pinToScreen"] = { i in pinToScreen(try Point(i.get("board")), try Point(i.get("screen")), try i.num("zoom")).json }
    fns["camera.panBy"] = { i in panBy(try Camera(i.get("camera")), try i.num("dx"), try i.num("dy")).json }
    fns["camera.afterResize"] = { i in afterResize(try Camera(i.get("camera")), try i.num("dw"), try i.num("dh")).json }
    fns["camera.fitRect"] = { i in
        fitRect(try Rect(i.get("rect")), try i.num("width"), try i.num("height"), try i.num("margin"), try i.num("maxZoom")).json
    }
    fns["camera.wheelZoomFactor"] = { i in .out(wheelZoomFactor(try i.num("deltaY"))) }
    fns["camera.wheelDeltaPx"] = { i in
        let event = try i.get("event")
        let page = try i.get("pageSize")
        let delta = wheelDeltaPx(
            deltaMode: try event.get("deltaMode").int(), deltaX: try event.num("deltaX"), deltaY: try event.num("deltaY"),
            pageWidth: try page.num("width"), pageHeight: try page.num("height")
        )
        return ["dx": .out(delta.dx), "dy": .out(delta.dy)]
    }
    fns["camera.zoomToSlider"] = { i in .out(zoomToSlider(try i.num("zoom"))) }
    fns["camera.sliderToZoom"] = { i in .out(sliderToZoom(try i.num("value"))) }
    fns["camera.formatZoom"] = { i in .out(formatZoom(try i.num("zoom"))) }

    // hitTest
    fns["hitTest.segmentToStrokeDistance"] = { i in
        .out(segmentToStrokeDistance(try Stroke(i.get("stroke")), try Point(i.get("a")), try Point(i.get("b"))))
    }
    fns["hitTest.sweepTouchesStroke"] = { i in
        .out(sweepTouchesStroke(try Stroke(i.get("stroke")), try Point(i.get("a")), try Point(i.get("b")), try i.num("radius")))
    }
    fns["hitTest.segmentToBoxDistance"] = { i in
        let box = try i.get("box")
        return .out(segmentToBoxDistance(
            x: try box.num("x"), y: try box.num("y"), width: try box.num("width"), height: try box.num("height"),
            try Point(i.get("a")), try Point(i.get("b"))
        ))
    }
    fns["hitTest.isClickArtifact"] = { i in .out(isClickArtifact(try Stroke(i.get("stroke")), try i.num("zoomWhenDrawn"))) }
    fns["hitTest.textBoxAt"] = { i in textBoxAt(try Board(i.get("board")), try Point(i.get("p")))?.json ?? .null }
    fns["hitTest.imageAt"] = { i in imageAt(try Board(i.get("board")), try Point(i.get("p")))?.json ?? .null }
    fns["hitTest.pointInRect"] = { i in
        let box = try i.get("box")
        return .out(pointInRect(
            try Point(i.get("p")), x: try box.num("x"), y: try box.num("y"), width: try box.num("width"), height: try box.num("height")
        ))
    }

    // eraser
    fns["eraser.strokesTouchedBy"] = { i in
        out(strokesTouchedBy(try i.list("strokes").map(Stroke.init), try Point(i.get("a")), try Point(i.get("b")), try i.num("radius")))
    }
    fns["eraser.textsTouchedBy"] = { i in
        out(textsTouchedBy(try i.list("texts").map { try TextBox($0) }, try Point(i.get("a")), try Point(i.get("b")), try i.num("radius")))
    }

    // selection
    fns["selection.constants"] = { _ in
        ["MIN_SELECTION_SIDE_PX": .out(MIN_SELECTION_SIDE_PX), "SELECT_REACH_PX": .out(SELECT_REACH_PX)]
    }
    fns["selection.pressHitsStroke"] = { i in .out(pressHitsStroke(try Stroke(i.get("stroke")), try Point(i.get("p")), try i.num("zoom"))) }
    fns["selection.selectHitAt"] = { i in
        selectHitAt(try Board(i.get("board")), try Point(i.get("p")), try i.num("zoom")).map(JSON.string) ?? .null
    }
    fns["selection.segmentMeetsRect"] = { i in .out(segmentMeetsRect(try Point(i.get("a")), try Point(i.get("b")), try Rect(i.get("r")))) }
    fns["selection.strokeMeetsRect"] = { i in .out(strokeMeetsRect(try Stroke(i.get("stroke")), try Rect(i.get("rect")))) }
    fns["selection.marqueeSelection"] = { i in out(marqueeSelection(try Board(i.get("board")), try Rect(i.get("rect")))) }
    fns["selection.rectFromPoints"] = { i in rectFromPoints(try Point(i.get("a")), try Point(i.get("b"))).json }
    fns["selection.selectedContent"] = { i in selectedContent(try Board(i.get("board")), try strings(i.get("ids"))).json }
    fns["selection.selectionBounds"] = { i in out(selectionBounds(try Board(i.get("board")), try strings(i.get("ids")))) }
    fns["selection.existingIds"] = { i in out(existingIds(try Board(i.get("board")), try strings(i.get("ids")))) }
    fns["selection.moveItems"] = { i in
        moveItems(try Board(i.get("board")), try strings(i.get("ids")), try i.num("dx"), try i.num("dy")).json
    }
    fns["selection.scaleItems"] = { i in
        scaleItems(try Board(i.get("board")), try strings(i.get("ids")), try Point(i.get("origin")), try i.num("factor")).json
    }
    fns["selection.precisionAfterScale"] = { i in .out(precisionAfterScale(try i.get("precision").int(), try i.num("factor"))) }
    fns["selection.deleteItems"] = { i in deleteItems(try Board(i.get("board")), try strings(i.get("ids"))).json }
    fns["selection.addContent"] = { i in addContent(try Board(i.get("board")), try BoardContent(i.get("content"))).json }
    fns["selection.contentIds"] = { i in out(contentIds(try BoardContent(i.get("content")))) }
    fns["selection.cornerScale"] = { i in
        .out(cornerScale(
            try Point(i.get("origin")), try Point(i.get("corner")), try Point(i.get("pointer")), try Rect(i.get("frame")),
            try i.num("minSide")
        ))
    }
    fns["content.strokeSelectionPad"] = { i in .out(strokeSelectionPad(try Stroke(i.get("stroke")))) }
    fns["content.contentBounds"] = { i in out(contentBounds(try BoardContent(i.get("content")))) }
    fns["content.translateContent"] = { i in
        translateContent(
            try BoardContent(i.get("content")), try i.num("dx"), try i.num("dy"), freshIds: try i.flag("freshIds"),
            createId: countingIdSource()
        ).json
    }
    fns["liveEdit.takeItems"] = { i in
        takeItems(try Board(i.get("board")), try Board(i.get("from")), Set(try strings(i.get("ids")))).json
    }

    // fill
    fns["fill.isFillable"] = { i in .out(isFillable(try Stroke(i.get("stroke")))) }
    fns["fill.pointInPolygonEvenOdd"] = { i in .out(pointInPolygonEvenOdd(try Point(i.get("p")), try points(i.get("polygon")))) }
    fns["fill.fillContains"] = { i in .out(fillContains(try Stroke(i.get("stroke")), try Point(i.get("p")))) }
    fns["fill.regionArea"] = { i in .out(regionArea(try StrokeGeometry(i.get("geometry")))) }
    fns["fill.fillTargetAt"] = { i in fillTargetAt(try Board(i.get("board")), try Point(i.get("p")))?.json ?? .null }
    fns["fill.applyFill"] = { i in
        let board = try Board(i.get("board"))
        let filled = applyFill(board, try Point(i.get("p")), try i.str("color"))
        return ["board": (filled ?? board).json, "changed": .out(filled != nil)]
    }

    // layers
    fns["layers.imagesInLayer"] = { i in .array(imagesInLayer(try i.list("images").map(BoardImage.init), try layer(i)).map(\.json)) }
    fns["layers.imagesBackToFront"] = { i in .array(imagesBackToFront(try i.list("images").map(BoardImage.init)).map(\.json)) }
    fns["layers.backOrder"] = { i in .out(backOrder(try i.list("images").map(BoardImage.init), try layer(i))) }
    fns["layers.frontOrder"] = { i in .out(frontOrder(try i.list("images").map(BoardImage.init), try layer(i))) }
    fns["layers.canMoveLayer"] = { i in .out(canMoveLayer(try i.list("images").map(BoardImage.init), try i.str("id"), try direction(i))) }
    fns["layers.moveLayer"] = { i in moveLayer(try i.list("images").map(BoardImage.init), try i.str("id"), try direction(i))?.json ?? .null }

    // tools
    fns["tools.constants"] = { _ in
        func range(_ range: TokenRange) -> JSON {
            ["default": .out(range.defaultValue), "max": .out(range.max), "min": .out(range.min), "step": .out(range.step)]
        }
        func byShape(_ map: [ShapeChoice: String]) -> JSON {
            .object(Dictionary(uniqueKeysWithValues: map.map { ($0.key.rawValue, JSON.string($0.value)) }))
        }
        return [
            "DEFAULT_COLOUR": .string(DEFAULT_COLOUR),
            "HIGHLIGHTER_STYLE": [
                "color": .string(HIGHLIGHTER_STYLE.color), "opacity": .out(HIGHLIGHTER_STYLE.opacity), "size": .out(HIGHLIGHTER_STYLE.size),
            ],
            "MIN_SAMPLE_SPACING_PX": .out(MIN_SAMPLE_SPACING_PX), "OPACITY": range(OPACITY),
            "PALETTE": out(PALETTE), "QUICK_COLOURS": out(QUICK_COLOURS), "SHAPE_KEYS": byShape(SHAPE_KEYS),
            "SHAPE_LABELS": byShape(SHAPE_LABELS), "SHAPE_ORDER": out(SHAPE_ORDER.map(\.rawValue)), "SIZE": range(SIZE),
        ]
    }
    fns["tools.clampSize"] = { i in .out(clampSize(try i.num("size"))) }
    fns["tools.clampOpacity"] = { i in .out(clampOpacity(try i.num("opacity"))) }
    fns["tools.sizeStep"] = { i in .out(sizeStep(try i.num("size"), try i.flag("shift"))) }
    fns["tools.sizeAfterWheel"] = { i in .out(sizeAfterWheel(try i.num("size"), try i.num("deltaY"), try i.flag("shift"))) }
    fns["tools.eraserRadiusPx"] = { i in .out(eraserRadiusPx(try i.num("size"), try i.num("zoom"))) }

    // model
    fns["types.constants"] = { _ in
        [
            "BOARD_COLLECTIONS": .array(BOARD_COLLECTIONS.map { ["kind": .string($0.kind.rawValue), "list": .string($0.list.rawValue)] }),
            "BOARD_VERSION": .out(BOARD_VERSION), "emptyBoard": emptyBoard().json,
        ]
    }

    // history
    fns["history.constants"] = { _ in ["MAX_UNDO_STEPS": .out(MAX_UNDO_STEPS)] }
    fns["history.sameBoard"] = { i in
        let pool = try ItemPool(i.get("items"))
        let a = try pool.board(i.get("a"))
        return .out(sameBoard(a, try i.flag("sameObject") ? a : try pool.board(i.get("b"))))
    }
    fns["history.History"] = runHistory
    fns["history.itemScoped"] = runItemScoped

    // merge
    func stamp(_ json: JSON) throws -> Stamp { Stamp(c: try json.get("c").int(), p: try json.str("p")) }
    fns["lww.isNewer"] = { i in .out(isNewer(try stamp(i.get("a")), try stamp(i.get("b")))) }
    fns["boardReplica.BoardReplica"] = runBoardReplica
    func libraryItem(_ json: JSON) throws -> LibraryItem {
        guard let kind = LibraryKind(rawValue: try json.str("kind")) else { throw JSON.AccessError(description: "unknown library kind") }
        let parent = try json.get("parentId")
        return LibraryItem(
            createdAt: try json.num("createdAt"), id: try json.str("id"), kind: kind, name: try json.str("name"),
            parentId: parent.isNull ? nil : try parent.string(), sortOrder: try json.num("sortOrder")
        )
    }
    fns["library.resolveParent"] = { i in
        var byId: [String: LibraryItem] = [:]
        for item in try i.list("items").map(libraryItem) { byId[item.id] = item }
        return resolveParent(try libraryItem(i.get("item")), byId).map(JSON.string) ?? .null
    }

    // validate
    fns["validate.isGeometry"] = { i in .out(isGeometry(value(try i.get("value")))) }
    fns["validate.isStroke"] = { i in .out(isStroke(value(try i.get("value")))) }
    fns["validate.isTextBox"] = { i in .out(isTextBox(value(try i.get("value")))) }
    fns["validate.isFileRef"] = { i in .out(isFileRef(value(try i.get("value")))) }
    fns["validate.isBoardImage"] = { i in .out(isBoardImage(value(try i.get("value")))) }
    fns["validate.isItemOfKind"] = { i in
        guard let kind = ItemKind(rawValue: try i.str("kind")) else { throw JSON.AccessError(description: "unknown item kind") }
        return .out(isItemOfKind(kind, value(try i.get("value"))))
    }
    fns["validate.normalizeBoard"] = { i in normalizeBoard(value(try i.get("raw"))).json }

    // render
    fns["render.constants"] = { _ in ["THUMBNAIL_MARGIN": .out(THUMBNAIL_MARGIN), "THUMBNAIL_MAX_ZOOM": .out(THUMBNAIL_MAX_ZOOM)] }
    fns["scene.visibleRect"] = { i in visibleRect(try Camera(i.get("camera")), try Viewport(i.get("viewport"))).json }
    fns["scene.sizeCanvas"] = { i in
        let size = sizeCanvas(try Viewport(i.get("viewport")))
        return ["height": .out(size.height), "width": .out(size.width)]
    }
    fns["scene.paintBoardLayer"] = { i in
        let viewport = try Viewport(i.get("viewport"))
        let ctx = recording(viewport)
        paintBoardLayer(ctx, BoardLayerInput(
            board: try Board(i.get("board")), camera: try Camera(i.get("camera")), grid: try i.flag("grid"), images: try ready(i),
            viewport: viewport
        ))
        return ops(ctx)
    }
    fns["scene.paintStrokeOverlay"] = { i in
        let viewport = try Viewport(i.get("viewport"))
        let ctx = recording(viewport)
        paintStrokeOverlay(ctx, try i.list("strokes").map(Stroke.init), try Camera(i.get("camera")), viewport, try i["light"]?.bool() ?? false)
        return ops(ctx)
    }
    fns["scene.paintFrontImages"] = { i in
        let viewport = try Viewport(i.get("viewport"))
        let ctx = recording(viewport)
        paintFrontImages(ctx, try Board(i.get("board")), try ready(i), try Camera(i.get("camera")), viewport)
        return ops(ctx)
    }
    fns["strokes.drawStroke"] = { i in
        let ctx = recording(nil)
        let scale = try i.get("scale")
        drawStroke(ctx, try Stroke(i.get("stroke")), InkScale(dpr: try scale.num("dpr"), zoom: try scale.num("zoom")))
        return ops(ctx)
    }
    fns["strokes.inkPaintOrder"] = { i in .array(inkPaintOrder(try i.list("strokes").map(Stroke.init)).map { .string($0.id) }) }
    fns["strokes.drawFill"] = { i in
        let ctx = recording(nil)
        drawFill(ctx, try Stroke(i.get("stroke")))
        return ops(ctx)
    }
    fns["grid.drawGrid"] = { i in
        let ctx = recording(nil)
        drawGrid(
            ctx, try Camera(i.get("camera")), try i.num("width"), try i.num("height"),
            try i["background"].map(BoardBackground.init) ?? DEFAULT_BACKGROUND
        )
        return ops(ctx)
    }

    // Input, capture, the engine session, text, stickers (LogicFnsInput.swift).
    fns.merge(INPUT_LOGIC_FNS) { _, new in new }
    // Pan momentum (LogicFnsMomentum.swift).
    fns.merge(MOMENTUM_LOGIC_FNS) { _, new in new }
    // Selecting several items in the library (LogicFnsLibrarySelection.swift).
    fns.merge(LIBRARY_SELECTION_LOGIC_FNS) { _, new in new }
    // The account's quick and custom colours (LogicFnsColours.swift).
    fns.merge(COLOUR_LOGIC_FNS) { _, new in new }
    // The sign-in code field (LogicFnsSignIn.swift).
    fns.merge(SIGN_IN_LOGIC_FNS) { _, new in new }
    fns.merge(SHARE_LOGIC_FNS) { _, new in new }
    // Presence, cursors and the server's sharing rules (LogicFnsPresence.swift).
    fns.merge(PRESENCE_LOGIC_FNS) { _, new in new }
    // Live strokes, ghosts and the device's token bucket (LogicFnsLive.swift).
    fns.merge(LIVE_LOGIC_FNS) { _, new in new }
    fns.merge(TEACHING_LOGIC_FNS) { _, new in new }
    return fns
}()
