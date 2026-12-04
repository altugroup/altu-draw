// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
@testable import CanvasEngine

/// The engine's model ↔ the JSON model the fixture files use (the TypeScript
/// object shapes). Optional fields are left out when absent, never null.

extension Point {
    init(_ json: JSON) throws { self.init(x: try json.num("x"), y: try json.num("y")) }
    var json: JSON { ["x": .out(x), "y": .out(y)] }
}

func points(_ json: JSON) throws -> [Point] { try json.array().map(Point.init) }

extension StrokeGeometry {
    init(_ json: JSON) throws {
        let kind = try json.str("kind")
        switch kind {
        case "freehand": self = .freehand(points: try points(json.get("points")))
        case "polygon": self = .polygon(points: try points(json.get("points")))
        case "line": self = .line(from: try Point(json.get("from")), to: try Point(json.get("to")))
        case "square": self = .square(x: try json.num("x"), y: try json.num("y"), side: try json.num("side"))
        case "circle": self = .circle(cx: try json.num("cx"), cy: try json.num("cy"), r: try json.num("r"))
        case "triangle": self = .triangle(x: try json.num("x"), y: try json.num("y"), w: try json.num("w"), h: try json.num("h"))
        case "rightTriangle":
            self = .rightTriangle(x0: try json.num("x0"), y0: try json.num("y0"), x1: try json.num("x1"), y1: try json.num("y1"))
        default: throw JSON.AccessError(description: "unknown geometry kind \(kind)")
        }
    }

    var json: JSON {
        switch self {
        case .freehand(let points): return ["kind": "freehand", "points": .array(points.map(\.json))]
        case .polygon(let points): return ["kind": "polygon", "points": .array(points.map(\.json))]
        case .line(let from, let to): return ["kind": "line", "from": from.json, "to": to.json]
        case .square(let x, let y, let side): return ["kind": "square", "x": .out(x), "y": .out(y), "side": .out(side)]
        case .circle(let cx, let cy, let r): return ["kind": "circle", "cx": .out(cx), "cy": .out(cy), "r": .out(r)]
        case .triangle(let x, let y, let w, let h): return ["kind": "triangle", "x": .out(x), "y": .out(y), "w": .out(w), "h": .out(h)]
        case .rightTriangle(let x0, let y0, let x1, let y1):
            return ["kind": "rightTriangle", "x0": .out(x0), "y0": .out(y0), "x1": .out(x1), "y1": .out(y1)]
        }
    }
}

extension Stroke {
    /// `id`, `brush`, `color` and `opacity` may be missing where a vector
    /// only gives the fields a function reads.
    init(_ json: JSON) throws {
        var precision: Int?
        if let raw = json["precision"] {
            // The JavaScript model allows any number here; a non-integer means 3.
            precision = clampPrecision(try raw.double())
            if let exact = try? raw.int() { precision = exact }
        }
        self.init(
            brush: try json["brush"].map { try Brush(rawValue: $0.string()) ?? { throw JSON.AccessError(description: "unknown brush") }() } ?? .pen,
            color: try json["color"]?.string() ?? "#ffffff",
            fill: try json["fill"]?.string(),
            geometry: try StrokeGeometry(json.get("geometry")),
            id: try json["id"]?.string() ?? "",
            opacity: try json["opacity"]?.double() ?? 1,
            width: try json.num("width"),
            precision: precision
        )
    }

    var json: JSON {
        var object: [String: JSON] = [
            "brush": .string(brush.rawValue), "color": .string(color), "geometry": geometry.json, "id": .string(id),
            "opacity": .out(opacity), "width": .out(width),
        ]
        if let fill { object["fill"] = .string(fill) }
        if let precision { object["precision"] = .out(precision) }
        return .object(object)
    }
}

extension TextBox {
    init(_ json: JSON) throws {
        self.init(
            color: try json.str("color"), fontSize: try json.num("fontSize"), height: try json.num("height"), id: try json.str("id"),
            text: try json.str("text"), width: try json.num("width"), x: try json.num("x"), y: try json.num("y")
        )
    }

    var json: JSON {
        [
            "color": .string(color), "fontSize": .out(fontSize), "height": .out(height), "id": .string(id), "text": .string(text),
            "width": .out(width), "x": .out(x), "y": .out(y),
        ]
    }
}

extension FileRef {
    init(_ json: JSON) throws {
        guard let format = ImageFormat(rawValue: try json.str("format")) else { throw JSON.AccessError(description: "unknown image format") }
        self.init(format: format, hash: try json.str("hash"), height: try json.get("height").int(), width: try json.get("width").int())
    }

    var json: JSON { ["format": .string(format.rawValue), "hash": .string(hash), "height": .out(height), "width": .out(width)] }
}

extension BoardImage {
    init(_ json: JSON) throws {
        guard let layer = ImageLayer(rawValue: try json.str("layer")) else { throw JSON.AccessError(description: "unknown layer") }
        self.init(
            file: try FileRef(json.get("file")), height: try json.num("height"), id: try json.str("id"), layer: layer,
            order: try json.num("order"), width: try json.num("width"), x: try json.num("x"),
            y: try json.num("y")
        )
    }

    var json: JSON {
        [
            "file": file.json, "height": .out(height), "id": .string(id), "layer": .string(layer.rawValue), "order": .out(order),
            "width": .out(width), "x": .out(x), "y": .out(y),
        ]
    }
}

extension BoardContent {
    init(_ json: JSON) throws {
        self.init(
            images: try json.list("images").map(BoardImage.init), strokes: try json.list("strokes").map(Stroke.init),
            texts: try json.list("texts").map(TextBox.init)
        )
    }

    var json: JSON {
        ["images": .array(images.map(\.json)), "strokes": .array(strokes.map(\.json)), "texts": .array(texts.map(\.json))]
    }
}

extension BoardBackground {
    init(_ json: JSON) throws {
        guard let pattern = BackgroundPattern(rawValue: try json.str("pattern")),
            let spacing = BackgroundSpacing(rawValue: try json.str("spacing"))
        else { throw JSON.AccessError(description: "unknown background pattern or spacing") }
        self.init(
            color: try json.str("color"), grid: try json.get("grid").bool(), lineOpacity: try json.num("lineOpacity"),
            major: try json.get("major").bool(), margin: try json.get("margin").bool(), pattern: pattern, spacing: spacing
        )
    }

    var json: JSON {
        [
            "color": .string(color), "grid": .bool(grid), "lineOpacity": .out(lineOpacity), "major": .bool(major), "margin": .bool(margin),
            "pattern": .string(pattern.rawValue), "spacing": .string(spacing.rawValue),
        ]
    }
}

extension BoardComment {
    init(_ json: JSON) throws {
        var anchor: Point?
        if let raw = json["anchor"], !raw.isNull { anchor = Point(x: try raw.num("x"), y: try raw.num("y")) }
        var root: String?
        if let raw = json["root"], !raw.isNull { root = try raw.string() }
        let at = try json.num("at")
        guard at.rounded() == at, abs(at) <= 9_007_199_254_740_991 else { throw ModelError(description: "bad comment time") }
        self.init(anchor: anchor, at: Int(at), author: try json.str("author"), edited: try json.flag("edited"), id: try json.str("id"),
                  resolved: try json.flag("resolved"), root: root, text: try json.str("text"))
    }

    var json: JSON {
        [
            "anchor": anchor.map { ["x": .out($0.x), "y": .out($0.y)] } ?? .null, "at": .out(at), "author": .string(author),
            "edited": .bool(edited), "id": .string(id), "resolved": .bool(resolved), "root": root.map(JSON.string) ?? .null,
            "text": .string(text),
        ]
    }
}

extension Board {
    init(_ json: JSON) throws {
        self.init(
            images: try json.list("images").map(BoardImage.init), strokes: try json.list("strokes").map(Stroke.init),
            texts: try json.list("texts").map(TextBox.init), version: try json["version"]?.int() ?? BOARD_VERSION,
            background: try json["background"].map(BoardBackground.init)
        )
    }

    var json: JSON {
        var object: [String: JSON] = [
            "images": .array(images.map(\.json)), "strokes": .array(strokes.map(\.json)), "texts": .array(texts.map(\.json)),
            "version": .out(version),
        ]
        if let background { object["background"] = background.json }
        return .object(object)
    }
}

// ── The codec's model (web/src/test/codec/jsonModel.ts) ────────────────

struct ModelError: Error, CustomStringConvertible {
    let description: String
}

func hexBytes(_ json: JSON) throws -> [UInt8] {
    guard let bytes = fromHex(try json.string()) else { throw ModelError(description: "not hex") }
    return bytes
}

func itemFromJson(_ json: JSON) throws -> CodecItem {
    let k = try json.str("k")
    if k == "unknown" { return .unknown(id: try json.str("id"), kind: try json.get("kind").int(), raw: try hexBytes(json.get("raw"))) }
    let extra = try json["extra"].map(hexBytes)
    let d = try json.get("d")
    let item: CodecItem
    switch k {
    case "stroke": item = .stroke(try Stroke(d), extra: extra)
    case "text": item = .text(try TextBox(d), extra: extra)
    case "image": item = .image(try BoardImage(d), extra: extra)
    case "background": item = .background(try BoardBackground(d), extra: extra)
    case "comment": item = .comment(try BoardComment(d), extra: extra)
    default: throw ModelError(description: "unknown item kind \(k)")
    }
    // The TypeScript encoder refuses a record whose id differs from its
    // item's; a Swift item has only the one id.
    if item.id != (try json.str("id")) { throw ModelError(description: "item id does not match its record") }
    return item
}

func itemToJson(_ item: CodecItem) -> JSON {
    switch item {
    case .unknown(let id, let kind, let raw):
        return ["id": .string(id), "k": "unknown", "kind": .out(kind), "raw": .string(toHex(raw))]
    case .stroke(let d, let extra): return itemJson(d.json, d.id, "stroke", extra)
    case .text(let d, let extra): return itemJson(d.json, d.id, "text", extra)
    case .image(let d, let extra): return itemJson(d.json, d.id, "image", extra)
    case .background(let d, let extra): return itemJson(d.json, BACKGROUND_ID, "background", extra)
    case .comment(let d, let extra): return itemJson(d.json, d.id, "comment", extra)
    }
}

private func itemJson(_ d: JSON, _ id: String, _ k: String, _ extra: [UInt8]?) -> JSON {
    var object: [String: JSON] = ["d": d, "id": .string(id), "k": .string(k)]
    if let extra { object["extra"] = .string(toHex(extra)) }
    return .object(object)
}

func recordToJson(_ record: LiveRecord) -> JSON {
    guard case .object(var object) = itemToJson(record.item) else { return .null }
    object["c"] = .out(record.c)
    object["oc"] = .out(record.oc)
    object["op"] = .string(record.op)
    object["p"] = .string(record.p)
    return .object(object)
}

func recordFromJson(_ json: JSON) throws -> LiveRecord {
    LiveRecord(try itemFromJson(json), c: try json.get("c").int(), oc: try json.get("oc").int(), op: try json.str("op"), p: try json.str("p"))
}

func setToJson(_ set: RecordSet) -> [String: JSON] {
    [
        "records": .array(set.records.map(recordToJson)),
        "tombstones": .array(set.tombstones.map { ["c": .out($0.c), "id": .string($0.id), "p": .string($0.p), "x": 1] }),
    ]
}

func setFromJson(_ json: JSON) throws -> RecordSet {
    RecordSet(
        records: try json.list("records").map(recordFromJson),
        tombstones: try json.list("tombstones").map { Tombstone(c: try $0.get("c").int(), id: try $0.str("id"), p: try $0.str("p")) }
    )
}

func messageToJson(_ message: DecodedMessage) -> JSON {
    switch message {
    case .content(let items): return ["items": .array(items.map(itemToJson)), "kind": "content"]
    case .snapshot(let set), .patch(let set):
        var object = setToJson(set)
        object["kind"] = .string(message.kind.rawValue)
        return .object(object)
    }
}

// ── Sample boards (web/src/test/fixtures/toRecords.ts) ─────────────────

/// The device every fixture without a `sync` block was written by.
let FIXTURE_DEVICE = "00000000000000a1"

/// A sample board as the records a snapshot holds (fixtures/README.md): its
/// `sync` stamps when it has them, otherwise FIXTURE_DEVICE wrote every item
/// once, strokes then texts then images, clocks 1, 2, 3 … The engine-only
/// `src` of an image is dropped.
func fixtureRecords(_ boardJson: JSON) throws -> RecordSet {
    let board = try Board(boardJson)
    var records = stampContent(board.content, FIXTURE_DEVICE)
    if let background = board.background {
        // Then its background, with the next clock (web/src/test/fixtures/toRecords.ts).
        let clock = records.count + 1
        records.append(LiveRecord(.background(background), c: clock, oc: clock, op: FIXTURE_DEVICE, p: FIXTURE_DEVICE))
    }
    guard let sync = boardJson["sync"] else { return RecordSet(records: records, tombstones: []) }
    var stamps: [String: JSON] = [:]
    for stamp in try sync.list("records") { stamps[try stamp.str("id")] = stamp }
    return RecordSet(
        records: try records.map { record in
            guard let stamp = stamps[record.id] else { throw ModelError(description: "fixture item \(record.id) has no stamp") }
            return LiveRecord(record.item, c: try stamp.get("c").int(), oc: try stamp.get("oc").int(), op: try stamp.str("op"), p: try stamp.str("p"))
        },
        tombstones: try sync.list("tombstones").map { Tombstone(c: try $0.get("c").int(), id: try $0.str("id"), p: try $0.str("p")) }
    )
}

/// A sample sticker's content as the items `stickers.body` holds.
func fixtureItems(_ stickerJson: JSON) throws -> [CodecItem] {
    let content = try BoardContent(stickerJson)
    return itemsOfContent(content)
}
