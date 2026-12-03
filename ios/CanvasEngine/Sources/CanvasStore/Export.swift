// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import Foundation

/// The account export (Settings → Export): everything the account holds, as
/// one zip file, put together **on the device** — nothing of it passes
/// through the web server. It reads the device's copy and Supabase directly,
/// the same way the app does, and works on every plan.
/// Mirrors web/src/app/_lib/export/exportAccount.ts: the same archive.
///
/// ```
/// README.txt                       what is in here and how to read it
/// library.json                     folders and canvases, and where each canvas's files are
/// boards/<folders>/<name>.acb      a canvas in the board format (spec/board-format.md): a snapshot message, uncompressed
/// boards/<folders>/<name>.json     the same canvas as JSON (strokes, texts, images)
/// recently-deleted/<name>.acb|json canvases in the Trash (still restorable)
/// stickers.json                    the stickers, as JSON
/// stickers/sticker-<n>.acb         each sticker in the board format (a content message)
/// files/<sha256>.<jpg|png>         every picture, named by the hash the canvases refer to
/// ```
///
/// The iPad also exports one board (`only:`): the same archive with that
/// canvas alone, the folders it is in, and the pictures it shows; no stickers.

public let EXPORT_FORMAT = "altu-draw-export"
public let EXPORT_VERSION = 1

public struct ExportProgress: Equatable, Sendable {
    public var done: Int
    public var total: Int

    public init(done: Int, total: Int) {
        self.done = done
        self.total = total
    }
}

public struct ExportManifest: Equatable, Sendable {
    public struct Node: Equatable, Sendable {
        /// Path of the canvas's `.acb` in the archive (its JSON is beside it); nil for folders.
        public var acb: String?
        public var created_at: String
        public var deleted: Bool
        public var deleted_at: String?
        public var id: String
        public var json: String?
        public var kind: NodeKind
        public var name: String
        public var parent_id: String?
        public var sort_order: Double
        public var updated_at: String
    }

    public var exported_at: String
    public var format: String
    public var nodes: [Node]
    public var version: Int
}

public enum ExportError: Error, Equatable {
    /// `only:` named something that is not a canvas of this account.
    case noSuchCanvas(String)
}

let EXPORT_README = """
Altu Draw export
================

This archive holds everything in your Altu Draw account.

library.json
  Your folders and boards (id, name, parent folder, order, dates) and,
  for each board, the paths of its two files in this archive.

boards/  and  recently-deleted/
  Every board twice:
  - <name>.acb  the board in Altu Draw's open format: one "snapshot"
                message, not compressed. The format is documented in
                spec/board-format.md of the Altu Draw source code.
  - <name>.json the same board as plain JSON: its strokes, text boxes and
                images, in drawing order. Coordinates are board units.
  recently-deleted/ holds the boards that were in the Trash.

stickers.json  and  stickers/
  Your stickers as JSON, and each one in the board format (a "content"
  message, not compressed).

files/
  Every picture and PDF page on your boards and stickers, as JPEG or PNG.
  A file is named by the SHA-256 of its bytes; boards refer to pictures by
  that hash ("file": { "hash": ... }).

Altu Draw is open source (AGPL-3.0-or-later).

"""

// ── JSON as JavaScript writes it ────────────────────────────────────────
//
// `JSON.stringify` of the web's objects: the same keys in the same order
// (the web writes every object with its keys in alphabetical order), numbers
// as JavaScript prints them, absent fields left out.

private struct JsonWriter {
    var out: [UInt8] = []

    mutating func raw(_ text: StaticString) {
        text.withUTF8Buffer { out.append(contentsOf: $0) }
    }

    mutating func number(_ value: Double) {
        // NaN and the infinities are `null` in JSON.stringify.
        out.append(contentsOf: (value.isFinite ? jsNumberString(value) : "null").utf8)
    }

    mutating func number(_ value: Int) { out.append(contentsOf: String(value).utf8) }

    mutating func string(_ value: String) {
        let hex = Array("0123456789abcdef".utf8)
        out.append(0x22)
        for byte in value.utf8 {
            switch byte {
            case 0x22: out.append(contentsOf: [0x5c, 0x22])
            case 0x5c: out.append(contentsOf: [0x5c, 0x5c])
            case 0x08: out.append(contentsOf: [0x5c, 0x62])
            case 0x0c: out.append(contentsOf: [0x5c, 0x66])
            case 0x0a: out.append(contentsOf: [0x5c, 0x6e])
            case 0x0d: out.append(contentsOf: [0x5c, 0x72])
            case 0x09: out.append(contentsOf: [0x5c, 0x74])
            case 0..<0x20: out.append(contentsOf: [0x5c, 0x75, 0x30, 0x30, hex[Int(byte >> 4)], hex[Int(byte & 15)]])
            default: out.append(byte)
            }
        }
        out.append(0x22)
    }

    mutating func list<T>(_ items: [T], _ each: (inout JsonWriter, T) -> Void) {
        raw("[")
        var first = true
        for item in items {
            if !first { raw(",") }
            first = false
            each(&self, item)
        }
        raw("]")
    }

    mutating func point(_ point: Point) {
        raw("{\"x\":")
        number(point.x)
        raw(",\"y\":")
        number(point.y)
        raw("}")
    }

    mutating func geometry(_ geometry: StrokeGeometry) {
        switch geometry {
        case .freehand(let points):
            raw("{\"kind\":\"freehand\",\"points\":")
            list(points) { $0.point($1) }
        case .polygon(let points):
            raw("{\"kind\":\"polygon\",\"points\":")
            list(points) { $0.point($1) }
        case .line(let from, let to):
            raw("{\"from\":")
            point(from)
            raw(",\"kind\":\"line\",\"to\":")
            point(to)
        case .square(let x, let y, let side):
            raw("{\"kind\":\"square\",\"side\":")
            number(side)
            raw(",\"x\":")
            number(x)
            raw(",\"y\":")
            number(y)
        case .circle(let cx, let cy, let r):
            raw("{\"cx\":")
            number(cx)
            raw(",\"cy\":")
            number(cy)
            raw(",\"kind\":\"circle\",\"r\":")
            number(r)
        case .triangle(let x, let y, let w, let h):
            raw("{\"h\":")
            number(h)
            raw(",\"kind\":\"triangle\",\"w\":")
            number(w)
            raw(",\"x\":")
            number(x)
            raw(",\"y\":")
            number(y)
        case .rightTriangle(let x0, let y0, let x1, let y1):
            raw("{\"kind\":\"rightTriangle\",\"x0\":")
            number(x0)
            raw(",\"x1\":")
            number(x1)
            raw(",\"y0\":")
            number(y0)
            raw(",\"y1\":")
            number(y1)
        }
        raw("}")
    }

    mutating func stroke(_ stroke: Stroke) {
        raw("{\"brush\":")
        string(stroke.brush.rawValue)
        raw(",\"color\":")
        string(stroke.color)
        if let fill = stroke.fill {
            raw(",\"fill\":")
            string(fill)
        }
        raw(",\"geometry\":")
        geometry(stroke.geometry)
        raw(",\"id\":")
        string(stroke.id)
        raw(",\"opacity\":")
        number(stroke.opacity)
        if let precision = stroke.precision {
            raw(",\"precision\":")
            number(precision)
        }
        raw(",\"width\":")
        number(stroke.width)
        raw("}")
    }

    mutating func text(_ box: TextBox) {
        raw("{\"color\":")
        string(box.color)
        raw(",\"fontSize\":")
        number(box.fontSize)
        raw(",\"height\":")
        number(box.height)
        raw(",\"id\":")
        string(box.id)
        raw(",\"text\":")
        string(box.text)
        raw(",\"width\":")
        number(box.width)
        raw(",\"x\":")
        number(box.x)
        raw(",\"y\":")
        number(box.y)
        raw("}")
    }

    mutating func image(_ image: BoardImage) {
        raw("{\"file\":{\"format\":")
        string(image.file.format.rawValue)
        raw(",\"hash\":")
        string(image.file.hash)
        raw(",\"height\":")
        number(image.file.height)
        raw(",\"width\":")
        number(image.file.width)
        raw("},\"height\":")
        number(image.height)
        raw(",\"id\":")
        string(image.id)
        raw(",\"layer\":")
        string(image.layer.rawValue)
        raw(",\"order\":")
        number(image.order)
        raw(",\"width\":")
        number(image.width)
        raw(",\"x\":")
        number(image.x)
        raw(",\"y\":")
        number(image.y)
        raw("}")
    }

    /// `"images":[…],"strokes":[…],"texts":[…]`
    mutating func content(images: [BoardImage], strokes: [Stroke], texts: [TextBox]) {
        raw("\"images\":")
        list(images) { $0.image($1) }
        raw(",\"strokes\":")
        list(strokes) { $0.stroke($1) }
        raw(",\"texts\":")
        list(texts) { $0.text($1) }
    }
}

/// A canvas's `.json` in the archive (web: `BoardJson`):
/// `{"board":{"images","strokes","texts","version"},"format":"altu-draw-board","id","name","version":1}`.
public func boardJson(_ board: Board, id: String, name: String) -> [UInt8] {
    var json = JsonWriter()
    json.raw("{\"board\":{")
    json.content(images: board.images, strokes: board.strokes, texts: board.texts)
    json.raw(",\"version\":")
    json.number(board.version)
    json.raw("},\"format\":\"altu-draw-board\",\"id\":")
    json.string(id)
    json.raw(",\"name\":")
    json.string(name)
    json.raw(",\"version\":1}")
    return json.out
}

/// `stickers.json`: `{"format":"altu-draw-stickers","stickers":[…],"version":1}`.
public func stickersJson(_ stickers: [Sticker]) -> [UInt8] {
    var json = JsonWriter()
    json.raw("{\"format\":\"altu-draw-stickers\",\"stickers\":")
    json.list(stickers) { json, sticker in
        json.raw("{\"createdAt\":")
        json.number(sticker.createdAt)
        json.raw(",\"height\":")
        json.number(sticker.height)
        json.raw(",\"id\":")
        json.string(sticker.id)
        json.raw(",\"images\":")
        json.list(sticker.images) { $0.image($1) }
        json.raw(",\"number\":")
        json.number(sticker.number)
        json.raw(",\"strokes\":")
        json.list(sticker.strokes) { $0.stroke($1) }
        json.raw(",\"texts\":")
        json.list(sticker.texts) { $0.text($1) }
        json.raw(",\"width\":")
        json.number(sticker.width)
        json.raw("}")
    }
    json.raw(",\"version\":1}")
    return json.out
}

/// `library.json`: `JSON.stringify(manifest, null, 2)`.
public func manifestJson(_ manifest: ExportManifest) -> [UInt8] {
    var json = JsonWriter()
    func optional(_ json: inout JsonWriter, _ value: String?) {
        if let value { json.string(value) } else { json.raw("null") }
    }
    json.raw("{\n  \"exported_at\": ")
    json.string(manifest.exported_at)
    json.raw(",\n  \"format\": ")
    json.string(manifest.format)
    json.raw(",\n  \"nodes\": [")
    var first = true
    for node in manifest.nodes {
        json.raw(first ? "\n    {\n      \"acb\": " : ",\n    {\n      \"acb\": ")
        first = false
        optional(&json, node.acb)
        json.raw(",\n      \"created_at\": ")
        json.string(node.created_at)
        json.raw(",\n      \"deleted\": ")
        json.raw(node.deleted ? "true" : "false")
        json.raw(",\n      \"deleted_at\": ")
        optional(&json, node.deleted_at)
        json.raw(",\n      \"id\": ")
        json.string(node.id)
        json.raw(",\n      \"json\": ")
        optional(&json, node.json)
        json.raw(",\n      \"kind\": ")
        json.string(node.kind.rawValue)
        json.raw(",\n      \"name\": ")
        json.string(node.name)
        json.raw(",\n      \"parent_id\": ")
        optional(&json, node.parent_id)
        json.raw(",\n      \"sort_order\": ")
        json.number(node.sort_order)
        json.raw(",\n      \"updated_at\": ")
        json.string(node.updated_at)
        json.raw("\n    }")
    }
    json.raw(manifest.nodes.isEmpty ? "]" : "\n  ]")
    json.raw(",\n  \"version\": ")
    json.number(manifest.version)
    json.raw("\n}")
    return json.out
}

// ── The archive ─────────────────────────────────────────────────────────

private func liveParent(_ row: NodeRow, _ byId: [String: NodeRow]) -> NodeRow? {
    guard let parentId = row.parent_id, let parent = byId[parentId], parent.kind == .folder, !parent.deleted else { return nil }
    return parent
}

/// The folder path of a live canvas inside `boards/`, e.g. "Maths/Week 1/".
private func folderPath(_ row: NodeRow, _ byId: [String: NodeRow]) -> String {
    var names: [String] = []
    var seen: Set<String> = [row.id]
    var at = liveParent(row, byId)
    while let folder = at, !seen.contains(folder.id) {
        seen.insert(folder.id)
        names.insert(safeName(folder.name, "Folder"), at: 0)
        at = liveParent(folder, byId)
    }
    return names.map { "\($0)/" }.joined()
}

/// Write the whole account to `sink` as a zip. Canvases are read one at a
/// time, and each picture once, so memory use stays at about one file.
///
/// With `only`, the archive holds that canvas alone: the same layout, with
/// the folders it is in (in library.json), the pictures it shows, and no
/// stickers.
@MainActor
@discardableResult
public func exportAccount(
    _ account: Account, to sink: ZipSink, only canvasId: String? = nil, now: Date = Date(),
    progress onProgress: @escaping (ExportProgress) -> Void = { _ in }
) async throws -> ExportManifest {
    // The newest library and stickers, when the server can be reached.
    async let libraryFresh: Void? = try? account.library.refresh()
    async let stickersFresh: Void? = try? account.stickers.refresh()
    _ = await (libraryFresh, stickersFresh)

    let rows = account.library.allRows()
    let byId = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    func inTrash(_ row: NodeRow) -> Bool {
        var seen: Set<String> = []
        var at: NodeRow? = row
        while let node = at, !seen.contains(node.id) {
            if node.deleted { return true }
            seen.insert(node.id)
            at = node.parent_id.flatMap { byId[$0] }
        }
        return false
    }
    var canvases = rows.filter { $0.kind == .canvas }.sorted { $0.id < $1.id }
    var listed = rows.sorted { $0.id < $1.id }
    var stickerRows = account.stickers.liveRows().sorted { $0.number != $1.number ? $0.number < $1.number : $0.id < $1.id }
    var stickers = account.stickers.list()
    if let canvasId {
        guard let row = byId[canvasId], row.kind == .canvas else { throw ExportError.noSuchCanvas(canvasId) }
        canvases = [row]
        // The canvas and the folders above it.
        var chain: Set<String> = []
        var at: NodeRow? = row
        while let node = at, !chain.contains(node.id) {
            chain.insert(node.id)
            at = node.parent_id.flatMap { byId[$0] }
        }
        listed = listed.filter { chain.contains($0.id) }
        stickerRows = []
        stickers = []
    }

    let zip = ZipWriter(sink, at: now)
    var names = PathNames()
    var files: [String: String] = [:]
    var paths: [String: (acb: String, json: String)] = [:]
    var done = 0
    // Pictures are only known once the canvases are read; the total grows.
    var total = canvases.count + stickerRows.count + 2
    func step() {
        done += 1
        onProgress(ExportProgress(done: done, total: max(total, done)))
    }

    try await zip.add("README.txt", EXPORT_README)
    step()

    for row in canvases {
        try Task.checkCancellation()
        let (board, bytes) = try await account.boards.exportState(row.id)
        let dir = inTrash(row) ? "recently-deleted/" : "boards/\(folderPath(row, byId))"
        let stem = names.take(dir, safeName(row.name, "Board"), [".acb", ".json"])
        let json = await Task.detached { boardJson(board, id: row.id, name: row.name) }.value
        try await zip.add("\(stem).acb", bytes, compress: true)
        try await zip.add("\(stem).json", json, compress: true)
        paths[row.id] = ("\(stem).acb", "\(stem).json")
        for image in board.images where files[image.file.hash] == nil {
            files[image.file.hash] = image.file.format.fileExtension
            total += 1
        }
        step()
    }

    for row in stickerRows {
        try await zip.add("stickers/sticker-\(row.number)-\(row.id.prefix(8)).acb", try inflateMessage([UInt8](row.body)), compress: true)
        step()
    }
    for sticker in stickers {
        for image in sticker.images where files[image.file.hash] == nil {
            files[image.file.hash] = image.file.format.fileExtension
            total += 1
        }
    }
    if canvasId == nil { try await zip.add("stickers.json", stickersJson(stickers), compress: true) }

    var missing: [String] = []
    for (hash, ext) in files.sorted(by: { $0.key < $1.key }) {
        try Task.checkCancellation()
        if let bytes = try await account.files.bytes(hash, ext) {
            try await zip.add("files/\(hash).\(ext)", [UInt8](bytes), compress: false)
        } else {
            missing.append("\(hash).\(ext)")
        }
        step()
    }
    if !missing.isEmpty {
        try await zip.add("files/MISSING.txt", "These pictures could not be read from the server:\n\(missing.joined(separator: "\n"))\n")
    }

    let manifest = ExportManifest(
        exported_at: isoString((now.timeIntervalSince1970 * 1000).rounded(.down)),
        format: EXPORT_FORMAT,
        nodes: listed.map { row in
            ExportManifest.Node(
                acb: paths[row.id]?.acb, created_at: row.created_at, deleted: inTrash(row), deleted_at: row.deleted_at, id: row.id,
                json: paths[row.id]?.json, kind: row.kind, name: row.name, parent_id: row.parent_id, sort_order: row.sort_order,
                updated_at: row.updated_at
            )
        },
        version: EXPORT_VERSION
    )
    try await zip.add("library.json", manifestJson(manifest), compress: true)
    step()
    try await zip.finish()
    return manifest
}

/// `altu-draw-export-YYYY-MM-DD.zip` (the date in UTC, as the web names it).
public func exportFileName(_ now: Date = Date()) -> String {
    "altu-draw-export-\(isoString((now.timeIntervalSince1970 * 1000).rounded(.down)).prefix(10)).zip"
}

/// Run the export into a zip file in a fresh folder of the temporary
/// directory and return the file's URL, for the share sheet. The caller
/// removes it afterwards (`removeExport`).
///
/// The file is `altu-draw-export-YYYY-MM-DD.zip`; with `only`, the one
/// board's export, `<safe board name>.zip`.
@MainActor
public func exportAccount(
    _ account: Account, only canvasId: String? = nil, now: Date = Date(), progress: @escaping (ExportProgress) -> Void
) async throws -> URL {
    var name = exportFileName(now)
    if let canvasId {
        guard let row = account.library.allRows().first(where: { $0.id == canvasId && $0.kind == .canvas }) else {
            throw ExportError.noSuchCanvas(canvasId)
        }
        name = "\(safeName(row.name, "Board")).zip"
    }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("altu-draw-export-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appendingPathComponent(name, isDirectory: false)
    do {
        let sink = try FileZipSink(url)
        do {
            try await exportAccount(account, to: sink, only: canvasId, now: now, progress: progress)
        } catch {
            try? sink.close()
            throw error
        }
        try sink.close()
        return url
    } catch {
        try? FileManager.default.removeItem(at: folder)
        throw error
    }
}

/// Remove an export made by `exportAccount` (the file and its folder).
public func removeExport(_ url: URL) {
    let folder = url.deletingLastPathComponent()
    // Only a folder this file made.
    guard folder.lastPathComponent.hasPrefix("altu-draw-export-") else { return }
    try? FileManager.default.removeItem(at: folder)
}
