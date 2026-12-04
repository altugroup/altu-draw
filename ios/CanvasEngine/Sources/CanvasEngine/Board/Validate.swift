// SPDX-License-Identifier: AGPL-3.0-or-later

/// Runtime checks for board data that arrives from storage or another device.
/// Anything that doesn't match the current format (including boards written by
/// older builds) is dropped item by item instead of crashing the renderer.
/// Mirrors web/src/app/_lib/board/validate.ts.

/// An untyped JSON value: what the TypeScript checks call `unknown`. A key
/// that is absent from an `object` is JavaScript's `undefined`; `null` is a
/// real null. A `number` may be NaN or infinite.
public indirect enum JSONValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public subscript(key: String) -> JSONValue? {
        if case .object(let object) = self { return object[key] }
        return nil
    }
}

/// A finite number.
private func num(_ value: JSONValue?) -> Double? {
    if case .number(let number)? = value, number.isFinite { return number }
    return nil
}

private func str(_ value: JSONValue?) -> String? {
    if case .string(let string)? = value { return string }
    return nil
}

/// `Number.isInteger`.
private func integer(_ value: JSONValue?) -> Double? {
    guard let number = num(value), number == number.rounded(.towardZero) else { return nil }
    return number
}

private func isObj(_ value: JSONValue?) -> Bool {
    if case .object? = value { return true }
    return false
}

private func point(_ value: JSONValue?) -> Point? {
    guard let value, isObj(value), let x = num(value["x"]), let y = num(value["y"]) else { return nil }
    return Point(x: x, y: y)
}

private func points(_ value: JSONValue?, _ min: Int) -> [Point]? {
    guard case .array(let items)? = value, items.count >= min else { return nil }
    var out: [Point] = []
    out.reserveCapacity(items.count)
    for item in items {
        guard let point = point(item) else { return nil }
        out.append(point)
    }
    return out
}

// ── The typed item behind each check ───────────────────────────────────

private func geometryOf(_ value: JSONValue?) -> StrokeGeometry? {
    guard let value, isObj(value) else { return nil }
    switch str(value["kind"]) {
    case "freehand":
        return points(value["points"], 1).map { .freehand(points: $0) }
    case "polygon":
        return points(value["points"], 3).map { .polygon(points: $0) }
    case "line":
        guard let from = point(value["from"]), let to = point(value["to"]) else { return nil }
        return .line(from: from, to: to)
    case "square":
        guard let x = num(value["x"]), let y = num(value["y"]), let side = num(value["side"]), side > 0 else { return nil }
        return .square(x: x, y: y, side: side)
    case "circle":
        guard let cx = num(value["cx"]), let cy = num(value["cy"]), let r = num(value["r"]), r > 0 else { return nil }
        return .circle(cx: cx, cy: cy, r: r)
    case "triangle":
        guard let x = num(value["x"]), let y = num(value["y"]), let w = num(value["w"]), let h = num(value["h"]), w > 0, h > 0
        else { return nil }
        return .triangle(x: x, y: y, w: w, h: h)
    case "rightTriangle":
        guard let x0 = num(value["x0"]), let y0 = num(value["y0"]), let x1 = num(value["x1"]), let y1 = num(value["y1"])
        else { return nil }
        return .rightTriangle(x0: x0, y0: y0, x1: x1, y1: y1)
    default:
        return nil
    }
}

private func strokeOf(_ value: JSONValue?) -> Stroke? {
    guard let value, isObj(value),
          let id = str(value["id"]),
          let brush = str(value["brush"]).flatMap(Brush.init(rawValue:)),
          let color = str(value["color"]),
          let width = num(value["width"]), width > 0,
          let opacity = num(value["opacity"])
    else { return nil }
    var fill: String?
    if let raw = value["fill"] {
        guard let string = str(raw) else { return nil }
        fill = string
    }
    var precision: Int?
    if let raw = value["precision"] {
        guard let exact = integer(raw), exact >= -16, exact <= 24 else { return nil }
        precision = Int(exact)
    }
    guard let geometry = geometryOf(value["geometry"]) else { return nil }
    return Stroke(brush: brush, color: color, fill: fill, geometry: geometry, id: id, opacity: opacity, width: width, precision: precision)
}

private func textBoxOf(_ value: JSONValue?) -> TextBox? {
    guard let value, isObj(value),
          let id = str(value["id"]),
          let text = str(value["text"]),
          let color = str(value["color"]),
          let x = num(value["x"]), let y = num(value["y"]),
          let width = num(value["width"]), let height = num(value["height"]),
          let fontSize = num(value["fontSize"])
    else { return nil }
    return TextBox(color: color, fontSize: fontSize, height: height, id: id, text: text, width: width, x: x, y: y)
}

/// `/^[0-9a-f]{64}$/`.
private func isHash(_ hash: String) -> Bool {
    let units = hash.utf8
    return units.count == 64 && units.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }
}

/// The checked parts of a file reference; the pixel sizes are still doubles
/// (any positive integer JavaScript can hold passes the check).
private func fileRefParts(_ value: JSONValue?) -> (format: ImageFormat, hash: String, height: Double, width: Double)? {
    guard let value, isObj(value),
          let hash = str(value["hash"]), isHash(hash),
          let format = str(value["format"]).flatMap(ImageFormat.init(rawValue:)),
          let width = integer(value["width"]), let height = integer(value["height"]),
          width > 0, height > 0
    else { return nil }
    return (format, hash, height, width)
}

private func fileRefOf(_ value: JSONValue?) -> FileRef? {
    guard let parts = fileRefParts(value), let height = Int(exactly: parts.height), let width = Int(exactly: parts.width)
    else { return nil }
    return FileRef(format: parts.format, hash: parts.hash, height: height, width: width)
}

/// Everything `isBoardImage` checks, with the file left to the caller.
private func imageFields(_ value: JSONValue?) -> (id: String, layer: ImageLayer, order: Double, x: Double, y: Double, width: Double, height: Double)? {
    guard let value, isObj(value),
          let id = str(value["id"]),
          fileRefParts(value["file"]) != nil,
          let layer = str(value["layer"]).flatMap(ImageLayer.init(rawValue:)),
          let order = num(value["order"]),
          let x = num(value["x"]), let y = num(value["y"]),
          let width = num(value["width"]), let height = num(value["height"])
    else { return nil }
    return (id, layer, order, x, y, width, height)
}

private func boardImageOf(_ value: JSONValue?) -> BoardImage? {
    guard let fields = imageFields(value), let file = fileRefOf(value?["file"]) else { return nil }
    return BoardImage(
        file: file, height: fields.height, id: fields.id, layer: fields.layer, order: fields.order, width: fields.width,
        x: fields.x, y: fields.y
    )
}

// ── The checks ─────────────────────────────────────────────────────────

public func isGeometry(_ value: JSONValue) -> Bool { geometryOf(value) != nil }

public func isStroke(_ value: JSONValue) -> Bool { strokeOf(value) != nil }

public func isTextBox(_ value: JSONValue) -> Bool { textBoxOf(value) != nil }

public func isFileRef(_ value: JSONValue) -> Bool { fileRefParts(value) != nil }

public func isBoardImage(_ value: JSONValue) -> Bool { imageFields(value) != nil }

public func isItemOfKind(_ kind: ItemKind, _ value: JSONValue) -> Bool {
    switch kind {
    case .stroke: return isStroke(value)
    case .text: return isTextBox(value)
    case .image: return isBoardImage(value)
    }
}

/// A well-formed board from whatever was stored; invalid items are dropped.
///
/// The result is the typed model, so a field the model does not have is not
/// carried over (the web keeps the stored object as it is), and an image
/// whose file's pixel size does not fit an `Int` is dropped.
/// A background from stored JSON, or nil when it is not one (web: `parseBackground`).
public func parseBackground(_ value: JSONValue?) -> BoardBackground? {
    guard let value, isObj(value),
          let color = str(value["color"]), backgroundRgb(color) != nil,
          let pattern = str(value["pattern"]).flatMap(BackgroundPattern.init(rawValue:)),
          let spacing = str(value["spacing"]).flatMap(BackgroundSpacing.init(rawValue:)),
          case .bool(let grid)? = value["grid"], case .bool(let major)? = value["major"], case .bool(let margin)? = value["margin"],
          let opacity = num(value["lineOpacity"]), opacity >= 0, opacity <= 1
    else { return nil }
    return BoardBackground(color: color, grid: grid, lineOpacity: opacity, major: major, margin: margin, pattern: pattern, spacing: spacing)
}

public func normalizeBoard(_ raw: JSONValue) -> Board {
    func list<Item>(_ value: JSONValue?, _ item: (JSONValue?) -> Item?) -> [Item] {
        guard case .array(let items)? = value else { return [] }
        return items.compactMap(item)
    }
    return Board(
        images: list(raw["images"], boardImageOf),
        strokes: list(raw["strokes"], strokeOf),
        texts: list(raw["texts"], textBoxOf),
        version: BOARD_VERSION,
        background: parseBackground(raw["background"])
    )
}
