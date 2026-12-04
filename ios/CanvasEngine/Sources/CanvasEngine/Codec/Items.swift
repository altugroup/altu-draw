// SPDX-License-Identifier: AGPL-3.0-or-later

/// Item payloads (spec/board-format.md §6): what is inside a record's
/// length-prefixed body for each kind. Mirrors web/src/app/_lib/codec/items.ts.

public let KIND_STROKE = 1
public let KIND_TEXT = 2
public let KIND_IMAGE = 3
public let KIND_BACKGROUND = 4
public let KIND_COMMENT = 5

private let GEOMETRY_KINDS: [GeometryKind] = [.freehand, .line, .square, .circle, .triangle, .rightTriangle, .polygon]
/// Flag bit 3: 0 pen, 1 highlighter. Before launch it meant neon (board-format §6.1).
private let BRUSH_HIGHLIGHTER: UInt8 = 0x08
private let HAS_FILL: UInt8 = 0x10
private let OPACITY_STEPS = 200.0
private let WIDTH_SCALE = 64.0
private let MAX_COMPACT_WIDTH: UInt64 = 4_294_967_296

// ── Small encodings ─────────────────────────────────────────────────────

/// Opacity in 1/200 steps: floor(opacity × 200 + 0.5), kept within 0 … 200.
public func quantizeOpacity(_ opacity: Double) -> UInt8 {
    let scaled = opacity * OPACITY_STEPS
    if scaled != scaled || scaled <= 0 { return 0 }
    if scaled >= OPACITY_STEPS { return UInt8(OPACITY_STEPS) }
    return UInt8((scaled + 0.5).rounded(.down))
}

private func compactWidth(_ width: Double) -> UInt64 {
    let scaled = width * WIDTH_SCALE
    guard scaled.isFinite, scaled == scaled.rounded(.towardZero), scaled >= 1, scaled <= Double(MAX_COMPACT_WIDTH) else { return 0 }
    return UInt64(scaled)
}

public func writeWidth(_ writer: inout Writer, _ width: Double) throws {
    if !(width > 0) || width == .infinity { throw fail(.model, "stroke width must be positive and finite: \(width)") }
    let compact = compactWidth(width)
    try writer.varint(compact)
    if compact == 0 { try writer.f64(width) }
}

public func readWidth(_ reader: inout Reader) throws -> Double {
    let compact = try reader.varint()
    if compact > MAX_COMPACT_WIDTH { throw fail(.value, "compact width over 2^32") }
    if compact > 0 { return Double(compact) / WIDTH_SCALE }
    let width = try reader.f64()
    if !(width > 0) { throw fail(.value, "stroke width is not positive") }
    if compactWidth(width) != 0 { throw fail(.canonical, "a width with a compact form written as a float") }
    return width
}

/// A coordinate that must stay within ±2^50 after adding a delta.
@inline(__always)
private func inRange(_ quantum: Int64) throws -> Int64 {
    if quantum > MAX_QUANTUM || quantum < -MAX_QUANTUM { throw fail(.value, "coordinate outside ±2^50") }
    return quantum
}

private func readSize(_ reader: inout Reader) throws -> Int64 {
    let size = try reader.varint()
    if size == 0 || size > UInt64(MAX_QUANTUM) { throw fail(.value, "a size must be 1 … 2^50") }
    return Int64(size)
}

// ── Strokes ─────────────────────────────────────────────────────────────

private func writePoints(_ writer: inout Writer, _ points: [Point], _ precision: Int) throws {
    try writer.varint(points.count)
    var px: Int64 = 0
    var py: Int64 = 0
    for point in points {
        let x = quantize(point.x, precision)
        let y = quantize(point.y, precision)
        try writer.zigzag(x - px)
        try writer.zigzag(y - py)
        px = x
        py = y
    }
}

private func readPoints(_ reader: inout Reader, _ precision: Int, _ min: Int) throws -> [Point] {
    let count = try reader.varint()
    if count < UInt64(min) { throw fail(.value, "a path needs at least \(min) point(s)") }
    // count ≤ 2^53 − 1, so count × 2 cannot overflow.
    if count * 2 > UInt64(reader.remaining) { throw fail(.truncated, "point count runs past the item") }
    var points: [Point] = []
    points.reserveCapacity(Int(count))
    var x: Int64 = 0
    var y: Int64 = 0
    for _ in 0..<Int(count) {
        // |x| ≤ 2^50 and |delta| ≤ 2^52: the sum fits an Int64.
        x = try inRange(x + reader.zigzag())
        y = try inRange(y + reader.zigzag())
        points.append(Point(x: dequantize(x, precision), y: dequantize(y, precision)))
    }
    return points
}

/// The precision a stroke is written with (spec §4.3).
public func strokePrecision(_ stroke: CodecStroke) -> Int {
    let asked = stroke.precision.map { clampPrecision($0) } ?? inferPrecision(stroke)
    var maxAbs = 0.0
    for value in geometryNumbers(stroke.geometry) {
        let magnitude = abs(value)
        if magnitude > maxAbs { maxAbs = magnitude }
    }
    return fitPrecision(asked, maxAbs)
}

private func writeStroke(_ writer: inout Writer, _ stroke: CodecStroke) throws {
    let geometry = stroke.geometry
    let kind = UInt8(GEOMETRY_KINDS.firstIndex(of: geometry.kind)!)
    let precision = strokePrecision(stroke)
    func q(_ value: Double) -> Int64 { quantize(value, precision) }
    func size(_ value: Double) -> Int64 { max(1, q(value)) }

    writer.u8(kind | (stroke.brush == .highlighter ? BRUSH_HIGHLIGHTER : 0) | (stroke.fill != nil ? HAS_FILL : 0))
    try writeColor(&writer, stroke.color)
    if let fill = stroke.fill { try writeColor(&writer, fill) }
    writer.u8(quantizeOpacity(stroke.opacity))
    try writeWidth(&writer, stroke.width)
    try writer.zigzag(Int64(precision))

    switch geometry {
    case .freehand(let points), .polygon(let points):
        let min = geometry.kind == .freehand ? 1 : 3
        if points.count < min { throw fail(.model, "\(geometry.kind.rawValue) needs at least \(min) point(s)") }
        try writePoints(&writer, points, precision)
    case .line(let from, let to):
        let x = q(from.x)
        let y = q(from.y)
        try writer.zigzag(x)
        try writer.zigzag(y)
        try writer.zigzag(q(to.x) - x)
        try writer.zigzag(q(to.y) - y)
    case .square(let x, let y, let side):
        try writer.zigzag(q(x))
        try writer.zigzag(q(y))
        try writer.varint(size(side))
    case .circle(let cx, let cy, let r):
        try writer.zigzag(q(cx))
        try writer.zigzag(q(cy))
        try writer.varint(size(r))
    case .triangle(let x, let y, let w, let h):
        try writer.zigzag(q(x))
        try writer.zigzag(q(y))
        try writer.varint(size(w))
        try writer.varint(size(h))
    case .rightTriangle(let x0, let y0, let x1, let y1):
        let qx0 = q(x0)
        let qy0 = q(y0)
        try writer.zigzag(qx0)
        try writer.zigzag(qy0)
        try writer.zigzag(q(x1) - qx0)
        try writer.zigzag(q(y1) - qy0)
    }
}

private func readStroke(_ reader: inout Reader, _ id: String) throws -> CodecStroke {
    let flags = try reader.u8()
    if flags & 0xe0 != 0 { throw fail(.value, "reserved stroke flag set") }
    let kindIndex = Int(flags & 0x07)
    if kindIndex >= GEOMETRY_KINDS.count { throw fail(.value, "unknown geometry kind") }
    let kind = GEOMETRY_KINDS[kindIndex]
    let color = try readColor(&reader)
    let fill = flags & HAS_FILL != 0 ? try readColor(&reader) : nil
    let opacityByte = try reader.u8()
    if Double(opacityByte) > OPACITY_STEPS { throw fail(.value, "opacity over 200") }
    let width = try readWidth(&reader)
    let precision64 = try reader.zigzag()
    if precision64 < Int64(MIN_PRECISION) || precision64 > Int64(MAX_PRECISION) { throw fail(.value, "precision outside -16 … 24") }
    let precision = Int(precision64)
    func d(_ quantum: Int64) -> Double { dequantize(quantum, precision) }

    let geometry: StrokeGeometry
    switch kind {
    case .freehand:
        geometry = .freehand(points: try readPoints(&reader, precision, 1))
    case .polygon:
        geometry = .polygon(points: try readPoints(&reader, precision, 3))
    case .line:
        let x = try inRange(reader.zigzag())
        let y = try inRange(reader.zigzag())
        let tx = try inRange(x + reader.zigzag())
        let ty = try inRange(y + reader.zigzag())
        geometry = .line(from: Point(x: d(x), y: d(y)), to: Point(x: d(tx), y: d(ty)))
    case .square:
        let x = try inRange(reader.zigzag())
        let y = try inRange(reader.zigzag())
        geometry = .square(x: d(x), y: d(y), side: d(try readSize(&reader)))
    case .circle:
        let cx = try inRange(reader.zigzag())
        let cy = try inRange(reader.zigzag())
        geometry = .circle(cx: d(cx), cy: d(cy), r: d(try readSize(&reader)))
    case .triangle:
        let x = try inRange(reader.zigzag())
        let y = try inRange(reader.zigzag())
        let w = try readSize(&reader)
        let h = try readSize(&reader)
        geometry = .triangle(x: d(x), y: d(y), w: d(w), h: d(h))
    case .rightTriangle:
        let x0 = try inRange(reader.zigzag())
        let y0 = try inRange(reader.zigzag())
        let x1 = try inRange(x0 + reader.zigzag())
        let y1 = try inRange(y0 + reader.zigzag())
        geometry = .rightTriangle(x0: d(x0), y0: d(y0), x1: d(x1), y1: d(y1))
    }

    return Stroke(
        brush: flags & BRUSH_HIGHLIGHTER != 0 ? .highlighter : .pen,
        color: color,
        fill: fill,
        geometry: geometry,
        id: id,
        opacity: Double(opacityByte) / OPACITY_STEPS,
        width: width,
        precision: precision
    )
}

// ── Text boxes ──────────────────────────────────────────────────────────

/// Well-formed UTF-8 (spec §2.4): no overlong forms, no encoded surrogates,
/// nothing above U+10FFFF, no truncated sequences.
public func isWellFormedUTF8(_ bytes: [UInt8]) -> Bool {
    var i = 0
    let n = bytes.count
    while i < n {
        let b0 = bytes[i]
        if b0 < 0x80 {
            i += 1
            continue
        }
        let length: Int
        var lower: UInt8 = 0x80
        var upper: UInt8 = 0xbf
        switch b0 {
        case 0xc2...0xdf: length = 2
        case 0xe0: length = 3; lower = 0xa0
        case 0xe1...0xec, 0xee...0xef: length = 3
        case 0xed: length = 3; upper = 0x9f
        case 0xf0: length = 4; lower = 0x90
        case 0xf1...0xf3: length = 4
        case 0xf4: length = 4; upper = 0x8f
        default: return false
        }
        if i + length > n { return false }
        if bytes[i + 1] < lower || bytes[i + 1] > upper { return false }
        if length > 2 {
            for k in 2..<length where bytes[i + k] & 0xc0 != 0x80 { return false }
        }
        i += length
    }
    return true
}

private func writeText(_ writer: inout Writer, _ box: CodecText) throws {
    try writeColor(&writer, box.color)
    try writer.f64(box.x)
    try writer.f64(box.y)
    try writer.f64(box.width)
    try writer.f64(box.height)
    try writer.f64(box.fontSize)
    // A Swift string cannot hold an unpaired surrogate; its UTF-8 view is
    // always well-formed and is never normalised.
    let bytes = Array(box.text.utf8)
    try writer.varint(bytes.count)
    writer.bytes(bytes)
}

private func readText(_ reader: inout Reader, _ id: String) throws -> CodecText {
    let color = try readColor(&reader)
    let x = try reader.f64()
    let y = try reader.f64()
    let width = try reader.f64()
    let height = try reader.f64()
    let fontSize = try reader.f64()
    let length = try reader.varint()
    if length > UInt64(reader.remaining) { throw fail(.truncated, "text runs past the item") }
    let bytes = try reader.bytes(Int(length))
    if !isWellFormedUTF8(bytes) { throw fail(.utf8, "text is not well-formed UTF-8") }
    // Validated above, so nothing is repaired; a leading U+FEFF is kept.
    let text = String(decoding: bytes, as: UTF8.self)
    return TextBox(color: color, fontSize: fontSize, height: height, id: id, text: text, width: width, x: x, y: y)
}

// ── Images ──────────────────────────────────────────────────────────────

private let FORMATS: [ImageFormat] = [.jpeg, .png]
private let LAYERS: [ImageLayer] = [.behind, .front]
private let MAX_PIXELS: UInt64 = 4_294_967_295

private func writeImage(_ writer: inout Writer, _ image: CodecImage) throws {
    let file = image.file
    let layer = UInt8(LAYERS.firstIndex(of: image.layer)!)
    let format = UInt8(FORMATS.firstIndex(of: file.format)!)
    guard file.hash.utf8.count == 64, let hash = fromHex(file.hash) else {
        throw fail(.model, "image hash must be 64 lower-case hex characters")
    }
    for pixels in [file.width, file.height] where pixels < 1 || UInt64(pixels) > MAX_PIXELS {
        throw fail(.model, "bad pixel size: \(pixels)")
    }
    writer.u8(layer)
    writer.u8(format)
    writer.bytes(hash)
    try writer.varint(file.width)
    try writer.varint(file.height)
    try writer.f64(image.x)
    try writer.f64(image.y)
    try writer.f64(image.width)
    try writer.f64(image.height)
    try writer.f64(image.order)
}

private func readPixels(_ reader: inout Reader) throws -> Int {
    let pixels = try reader.varint()
    if pixels < 1 || pixels > MAX_PIXELS { throw fail(.value, "pixel size must be 1 … 2^32 - 1") }
    return Int(pixels)
}

private func readImage(_ reader: inout Reader, _ id: String) throws -> CodecImage {
    let layerByte = Int(try reader.u8())
    if layerByte >= LAYERS.count { throw fail(.value, "unknown layer") }
    let formatByte = Int(try reader.u8())
    if formatByte >= FORMATS.count { throw fail(.value, "unknown image format") }
    let hash = toHex(try reader.bytes(32))
    let pixelWidth = try readPixels(&reader)
    let pixelHeight = try readPixels(&reader)
    let x = try reader.f64()
    let y = try reader.f64()
    let width = try reader.f64()
    let height = try reader.f64()
    let order = try reader.f64()
    return BoardImage(
        file: FileRef(format: FORMATS[formatByte], hash: hash, height: pixelHeight, width: pixelWidth),
        height: height, id: id, layer: LAYERS[layerByte], order: order, width: width, x: x, y: y
    )
}

// ── Background ──────────────────────────────────────────────────────────

private let BG_GRID: UInt8 = 0x01
private let BG_MAJOR: UInt8 = 0x02
private let BG_MARGIN: UInt8 = 0x04

private func writeBackground(_ writer: inout Writer, _ background: CodecBackground) throws {
    guard let pattern = BackgroundPattern.allCases.firstIndex(of: background.pattern),
        let spacing = BackgroundSpacing.allCases.firstIndex(of: background.spacing)
    else { throw fail(.model, "unknown background pattern or spacing") }
    guard let rgba = parseColor(background.color), rgba.a == 255 else {
        throw fail(.model, "a background colour must be an opaque hex colour: \(background.color)")
    }
    writer.u8((background.grid ? BG_GRID : 0) | (background.major ? BG_MAJOR : 0) | (background.margin ? BG_MARGIN : 0))
    writer.u8(UInt8(pattern))
    try writeColor(&writer, background.color)
    writer.u8(UInt8(spacing))
    writer.u8(quantizeOpacity(background.lineOpacity))
}

private func readBackground(_ reader: inout Reader) throws -> CodecBackground {
    let flags = try reader.u8()
    if flags & ~(BG_GRID | BG_MAJOR | BG_MARGIN) != 0 { throw fail(.value, "reserved background flag bits set") }
    let patternByte = Int(try reader.u8())
    if patternByte >= BackgroundPattern.allCases.count { throw fail(.value, "unknown background pattern") }
    let color = try readColor(&reader)
    if color.utf8.count == 9 { throw fail(.value, "a background colour must be opaque") }
    let spacingByte = Int(try reader.u8())
    if spacingByte >= BackgroundSpacing.allCases.count { throw fail(.value, "unknown background spacing") }
    let opacity = try reader.u8()
    if Double(opacity) > OPACITY_STEPS { throw fail(.value, "opacity over 200") }
    return CodecBackground(
        color: color, grid: flags & BG_GRID != 0, lineOpacity: Double(opacity) / OPACITY_STEPS, major: flags & BG_MAJOR != 0,
        margin: flags & BG_MARGIN != 0, pattern: BackgroundPattern.allCases[patternByte], spacing: BackgroundSpacing.allCases[spacingByte]
    )
}

// ── Comments (§6.5) ─────────────────────────────────────────────────────

private let CM_ROOT: UInt8 = 0x01
private let CM_RESOLVED: UInt8 = 0x02
private let CM_EDITED: UInt8 = 0x04
private let MAX_SAFE_INTEGER = 9_007_199_254_740_991

/// A lower-case uuid (8-4-4-4-12): an author token.
public func isAuthorToken(_ value: String) -> Bool {
    let utf8 = Array(value.utf8)
    guard utf8.count == 36 else { return false }
    for (i, c) in utf8.enumerated() {
        if i == 8 || i == 13 || i == 18 || i == 23 {
            if c != 45 { return false }
        } else if !((48...57).contains(c) || (97...102).contains(c)) {
            return false
        }
    }
    return true
}

private func writeComment(_ writer: inout Writer, _ comment: CodecComment) throws {
    let isRoot = comment.root == nil
    if isRoot {
        guard let anchor = comment.anchor, anchor.x.isFinite, anchor.y.isFinite else { throw fail(.model, "a root comment needs a finite anchor") }
    } else {
        if comment.anchor != nil { throw fail(.model, "a reply has no anchor") }
        if comment.resolved { throw fail(.model, "a reply cannot be resolved") }
        if !isId(comment.root!) { throw fail(.model, "a reply's root must be an id") }
        if comment.root == comment.id { throw fail(.model, "a reply cannot be its own root") }
    }
    if comment.at < 0 || comment.at > MAX_SAFE_INTEGER { throw fail(.model, "bad comment time: \(comment.at)") }
    var author = [UInt8](repeating: 0, count: 16)
    if !comment.author.isEmpty {
        guard isAuthorToken(comment.author), let bytes = fromHex(comment.author.replacingOccurrences(of: "-", with: "")) else {
            throw fail(.model, "bad comment author: \(comment.author)")
        }
        author = bytes
    }
    writer.u8((isRoot ? CM_ROOT : 0) | (comment.resolved ? CM_RESOLVED : 0) | (comment.edited ? CM_EDITED : 0))
    writer.bytes(author)
    try writer.varint(comment.at)
    if isRoot {
        try writer.f64(comment.anchor!.x)
        try writer.f64(comment.anchor!.y)
    } else {
        writer.bytes(try idBytes(comment.root!))
    }
    let bytes = Array(comment.text.utf8)
    try writer.varint(bytes.count)
    writer.bytes(bytes)
}

private func readComment(_ reader: inout Reader, _ id: String) throws -> CodecComment {
    let flags = try reader.u8()
    if flags & ~(CM_ROOT | CM_RESOLVED | CM_EDITED) != 0 { throw fail(.value, "reserved comment flag bits set") }
    let isRoot = flags & CM_ROOT != 0
    if !isRoot && flags & CM_RESOLVED != 0 { throw fail(.value, "a reply cannot be resolved") }
    let raw = toHex(try reader.bytes(16))
    let author: String
    if raw.allSatisfy({ $0 == "0" }) {
        author = ""
    } else {
        let c = Array(raw)
        author = [String(c[0..<8]), String(c[8..<12]), String(c[12..<16]), String(c[16..<20]), String(c[20...])].joined(separator: "-")
    }
    let at = try reader.varint()
    if at > UInt64(MAX_SAFE_INTEGER) { throw fail(.value, "comment time out of range") }
    var anchor: Point?
    var rootId: String?
    if isRoot {
        let x = try reader.f64()
        let y = try reader.f64()
        anchor = Point(x: x, y: y)
    } else {
        let root = toHex(try reader.bytes(8))
        if root == id { throw fail(.value, "a reply cannot be its own root") }
        rootId = root
    }
    let length = try reader.varint()
    if length > UInt64(reader.remaining) { throw fail(.truncated, "text runs past the item") }
    let bytes = try reader.bytes(Int(length))
    if !isWellFormedUTF8(bytes) { throw fail(.utf8, "text is not well-formed UTF-8") }
    return BoardComment(anchor: anchor, at: Int(at), author: author, edited: flags & CM_EDITED != 0, id: id,
                        resolved: flags & CM_RESOLVED != 0, root: rootId, text: String(decoding: bytes, as: UTF8.self))
}

// ── Kind + length + payload ─────────────────────────────────────────────

/// Write `kind, length, payload` for an item.
public func writeItem(_ writer: inout Writer, _ item: CodecItem) throws {
    var payload = Writer()
    let kind: Int
    switch item {
    case .unknown(_, let unknownKind, let raw):
        if unknownKind <= KIND_COMMENT || unknownKind > 0xffff_ffff { throw fail(.model, "bad unknown kind: \(unknownKind)") }
        try writer.varint(unknownKind)
        try writer.varint(raw.count)
        writer.bytes(raw)
        return
    case .stroke(let d, _):
        try writeStroke(&payload, d)
        kind = KIND_STROKE
    case .text(let d, _):
        try writeText(&payload, d)
        kind = KIND_TEXT
    case .image(let d, _):
        try writeImage(&payload, d)
        kind = KIND_IMAGE
    case .background(let d, _):
        try writeBackground(&payload, d)
        kind = KIND_BACKGROUND
    case .comment(let d, _):
        try writeComment(&payload, d)
        kind = KIND_COMMENT
    }
    if let extra = item.extra { payload.bytes(extra) }
    try writer.varint(kind)
    try writer.varint(payload.length)
    writer.bytes(payload.buffer)
}

/// Read `kind, length, payload` into an item with the given id.
public func readItem(_ reader: inout Reader, _ id: String) throws -> CodecItem {
    let kind = try reader.varint()
    if kind == 0 || kind > 0xffff_ffff { throw fail(.value, "item kind must be 1 … 2^32 - 1") }
    let length = try reader.varint()
    if length > UInt64(reader.remaining) { throw fail(.truncated, "item runs past the body") }
    var payload = try reader.sub(Int(length))
    if kind > UInt64(KIND_COMMENT) { return .unknown(id: id, kind: Int(kind), raw: try payload.bytes(Int(length))) }
    if kind == UInt64(KIND_BACKGROUND) && id != BACKGROUND_ID { throw fail(.value, "a background must have the id \(BACKGROUND_ID)") }
    func rest(_ payload: inout Reader) throws -> [UInt8]? {
        payload.remaining > 0 ? try payload.bytes(payload.remaining) : nil
    }
    if kind == UInt64(KIND_STROKE) {
        let d = try readStroke(&payload, id)
        return .stroke(d, extra: try rest(&payload))
    }
    if kind == UInt64(KIND_TEXT) {
        let d = try readText(&payload, id)
        return .text(d, extra: try rest(&payload))
    }
    if kind == UInt64(KIND_BACKGROUND) {
        let d = try readBackground(&payload)
        return .background(d, extra: try rest(&payload))
    }
    if kind == UInt64(KIND_COMMENT) {
        let d = try readComment(&payload, id)
        return .comment(d, extra: try rest(&payload))
    }
    let d = try readImage(&payload, id)
    return .image(d, extra: try rest(&payload))
}
