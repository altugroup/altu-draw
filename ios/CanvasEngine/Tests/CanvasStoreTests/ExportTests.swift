// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import XCTest
@testable import CanvasStore

/// The account export: the twin of "account export" in
/// web/src/app/_lib/store/store.test.ts, plus what web/e2e/plan.mjs checks of
/// the archive, and the iPad's export of one board.

/// The entries of a zip, read from its central directory (as the web's test reads them).
private func unzip(_ data: Data, file: StaticString = #filePath, line: UInt = #line) throws -> [String: [UInt8]] {
    let bytes = [UInt8](data)
    func u16(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 }
    func u32(_ at: Int) -> Int { u16(at) | u16(at + 2) << 16 }
    let end = bytes.count - 22
    XCTAssertEqual(u32(end), 0x0605_4b50, file: file, line: line)
    let count = u16(end + 10)
    var at = u32(end + 16)
    var out: [String: [UInt8]] = [:]
    for _ in 0..<count {
        XCTAssertEqual(u32(at), 0x0201_4b50, file: file, line: line)
        XCTAssertEqual(u16(at + 8), 0x0800, "names are UTF-8", file: file, line: line)
        let method = u16(at + 10)
        let crc = u32(at + 16)
        let packed = u32(at + 20)
        let size = u32(at + 24)
        let nameLength = u16(at + 28)
        let extra = u16(at + 30)
        let local = u32(at + 42)
        let name = String(decoding: bytes[(at + 46)..<(at + 46 + nameLength)], as: UTF8.self)
        XCTAssertEqual(u32(local), 0x0403_4b50, file: file, line: line)
        let dataAt = local + 30 + u16(local + 26) + u16(local + 28)
        let raw = Array(bytes[dataAt..<(dataAt + packed)])
        let body = method == 8 ? try XCTUnwrap(inflateRaw(raw, limit: size), file: file, line: line) : raw
        XCTAssertEqual(body.count, size, file: file, line: line)
        XCTAssertEqual(Int(crc32(body)), crc, file: file, line: line)
        XCTAssertNil(out[name], "\(name) is there twice", file: file, line: line)
        out[name] = body
        at += 46 + nameLength + extra + u16(at + 32)
    }
    return out
}

/// `/usr/bin/unzip -t`: the system's own check of the archive.
private func unzipTest(_ url: URL) throws -> (status: Int32, output: String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
    process.arguments = ["-t", url.path]
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    let output = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: output, as: UTF8.self))
}

private func json(_ bytes: [UInt8]?) throws -> [String: Any] {
    try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(try XCTUnwrap(bytes))) as? [String: Any])
}

private final class MemorySink: ZipSink {
    var data = Data()
    func write(_ chunk: [UInt8]) { data.append(contentsOf: chunk) }
}

/// A 1×1 PNG's first bytes are enough: the store never decodes a picture.
private let PNG = Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 1, 2, 3, 4, 5])
private let STICKER_ID = "5t1cke20-0000-4000-8000-000000000001"

@MainActor
final class ExportTests: XCTestCase {
    override func setUp() {
        Outbox.RETRY_MS = [3_600_000]
    }

    /// An account with a folder, a canvas in it with the same name as one at
    /// the top, a canvas in the Trash, a sticker and a picture.
    private func account(_ remote: FakeRemote) async throws -> (a: Device, id: String, folder: String, inFolder: String, trashed: String, file: FileRef) {
        let a = await Device(remote)
        let id = await a.newBoard("Shared")
        let folder = a.account.library.create(.folder, "Maths: week 1/2", nil)
        let inFolder = a.account.library.create(.canvas, "Shared", folder) // the same name as the first
        let trashed = a.account.library.create(.canvas, "Old", nil)
        await a.settle()
        try await a.open(id)
        let file = try a.account.files.put(PNG, format: .png, width: 4, height: 3)
        await a.edit(id) { board in
            board.strokes.append(stroke(hexId(1)))
            board.images.append(BoardImage(file: file, height: 3, id: hexId(0x11), layer: .behind, order: 1, width: 4, x: 0, y: 0))
        }
        a.close()
        try await a.open(trashed)
        await a.edit(trashed) { $0.strokes.append(stroke(hexId(2))) }
        a.close()
        a.account.library.remove(trashed)
        a.account.stickers.add(Sticker(createdAt: 5, height: 10, id: STICKER_ID, images: [], number: 0, strokes: [stroke(hexId(3))], texts: [], width: 10))
        await a.account.stickers.lastCommit?.value
        await a.settle()
        return (a, id, folder, inFolder, trashed, file)
    }

    func testTheExportHoldsEveryCanvasAsAcbAndJsonTheLibraryTheStickersAndEveryPicture() async throws {
        let remote = FakeRemote()
        let (_, id, folder, inFolder, trashed, file) = try await account(remote)

        // Another device exports: it has seen none of the boards or pictures.
        let b = await Device(remote)
        var progress: [ExportProgress] = []
        let url = try await exportAccount(b.account, now: Date(timeIntervalSince1970: 1_796_205_600)) { progress.append($0) } // 2026-12-02T10:00:00Z
        defer { removeExport(url) }
        XCTAssertEqual(url.lastPathComponent, "altu-draw-export-2026-12-02.zip")
        XCTAssertTrue(url.path.hasPrefix(FileManager.default.temporaryDirectory.path))
        XCTAssertTrue(url.deletingLastPathComponent().lastPathComponent.hasPrefix("altu-draw-export-"), "in a folder of its own")

        // The system's unzip accepts it.
        let checked = try unzipTest(url)
        XCTAssertEqual(checked.status, 0, checked.output)
        XCTAssertTrue(checked.output.contains("No errors detected"), checked.output)

        let files = try unzip(try Data(contentsOf: url))
        let stickerPath = "stickers/sticker-1-\(STICKER_ID.prefix(8)).acb"
        XCTAssertEqual(
            files.keys.sorted(),
            [
                "README.txt",
                "boards/Maths week 1 2/Shared.acb",
                "boards/Maths week 1 2/Shared.json",
                "boards/Shared.acb",
                "boards/Shared.json",
                "files/\(file.hash).png",
                "library.json",
                "recently-deleted/Old.acb",
                "recently-deleted/Old.json",
                stickerPath,
                "stickers.json",
            ].sorted()
        )
        XCTAssertTrue(progress.allSatisfy { $0.done <= $0.total })
        XCTAssertEqual(progress.map(\.done), Array(1...progress.count))
        XCTAssertEqual(progress.last, ExportProgress(done: 7, total: 7), "README, 3 canvases, 1 sticker, 1 picture, the library")
        XCTAssertEqual(String(decoding: try XCTUnwrap(files["README.txt"]), as: UTF8.self), EXPORT_README)

        // The .acb is a snapshot message in the documented format and round-trips through the codec.
        let acb = try XCTUnwrap(files["boards/Shared.acb"])
        let decoded = try decodeSnapshot(acb)
        XCTAssertEqual(try encodeSnapshot(decoded), acb)
        let board = boardOfRecords(decoded)
        XCTAssertEqual(board.strokes.map(\.id), [hexId(1)])
        XCTAssertEqual(board.images.map(\.file.hash), [file.hash])
        // The JSON form is the same board.
        let exported = try json(files["boards/Shared.json"])
        XCTAssertEqual(exported["format"] as? String, "altu-draw-board")
        XCTAssertEqual(exported["id"] as? String, id)
        XCTAssertEqual(exported["name"] as? String, "Shared")
        XCTAssertEqual(exported["version"] as? Int, 1)
        XCTAssertEqual(try XCTUnwrap(files["boards/Shared.json"]), boardJson(board.board, id: id, name: "Shared"))
        let jsonBoard = try XCTUnwrap(exported["board"] as? [String: Any])
        let jsonStrokes = try XCTUnwrap(jsonBoard["strokes"] as? [[String: Any]])
        XCTAssertEqual(jsonStrokes.map { $0["id"] as? String }, [hexId(1)])
        let jsonImages = try XCTUnwrap(jsonBoard["images"] as? [[String: Any]])
        XCTAssertEqual((jsonImages.first?["file"] as? [String: Any])?["hash"] as? String, file.hash)
        // The picture's bytes are the ones its name promises.
        XCTAssertEqual(sha256Hex(Data(try XCTUnwrap(files["files/\(file.hash).png"]))), file.hash)
        // A canvas in the Trash is there too, apart; every .acb round-trips.
        XCTAssertEqual(boardOfRecords(try decodeSnapshot(try XCTUnwrap(files["recently-deleted/Old.acb"]))).strokes.map(\.id), [hexId(2)])
        for (name, bytes) in files where name.hasSuffix(".acb") {
            XCTAssertEqual(try encodeMessage(try decodeMessage(bytes)), bytes, name)
        }
        // Stickers: a content message, and JSON.
        XCTAssertEqual(try decodeMessage(try XCTUnwrap(files[stickerPath])).kind, .content)
        let stickers = try XCTUnwrap(try json(files["stickers.json"])["stickers"] as? [[String: Any]])
        XCTAssertEqual((stickers.first?["strokes"] as? [[String: Any]])?.first?["id"] as? String, hexId(3))
        // The library tree, with where each canvas's files are.
        let library = try json(files["library.json"])
        XCTAssertEqual(library["format"] as? String, "altu-draw-export")
        XCTAssertEqual(library["version"] as? Int, 1)
        XCTAssertEqual(library["exported_at"] as? String, "2026-12-02T10:00:00.000Z")
        let nodes = try XCTUnwrap(library["nodes"] as? [[String: Any]])
        func node(_ nodeId: String) -> [String: Any] { nodes.first { $0["id"] as? String == nodeId } ?? [:] }
        XCTAssertEqual(nodes.count, 4)
        XCTAssertEqual(nodes.map { $0["id"] as? String ?? "" }, nodes.map { $0["id"] as? String ?? "" }.sorted())
        XCTAssertTrue(node(folder)["acb"] is NSNull)
        XCTAssertTrue(node(folder)["json"] is NSNull)
        XCTAssertEqual(node(folder)["kind"] as? String, "folder")
        XCTAssertEqual(node(folder)["name"] as? String, "Maths: week 1/2")
        XCTAssertTrue(node(folder)["parent_id"] is NSNull)
        XCTAssertEqual(node(inFolder)["acb"] as? String, "boards/Maths week 1 2/Shared.acb")
        XCTAssertEqual(node(inFolder)["deleted"] as? Bool, false)
        XCTAssertEqual(node(inFolder)["parent_id"] as? String, folder)
        XCTAssertEqual(node(id)["acb"] as? String, "boards/Shared.acb")
        XCTAssertEqual(node(id)["json"] as? String, "boards/Shared.json")
        XCTAssertEqual(node(trashed)["acb"] as? String, "recently-deleted/Old.acb")
        XCTAssertEqual(node(trashed)["deleted"] as? Bool, true)
        // Every canvas is listed with its two files, and they are in the archive (web/e2e/plan.mjs).
        let canvases = nodes.filter { $0["kind"] as? String == "canvas" }
        XCTAssertEqual(canvases.count, 3)
        for canvas in canvases {
            XCTAssertNotNil(files[try XCTUnwrap(canvas["acb"] as? String)])
            XCTAssertNotNil(files[try XCTUnwrap(canvas["json"] as? String)])
            XCTAssertEqual(Set(canvas.keys), ["acb", "created_at", "deleted", "deleted_at", "id", "json", "kind", "name", "parent_id", "sort_order", "updated_at"])
        }

        // Removing the export removes its folder.
        removeExport(url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path))
    }

    func testAnExportOfOneBoardHasTheSameLayoutWithThatBoardAlone() async throws {
        let remote = FakeRemote()
        let (a, id, folder, inFolder, trashed, file) = try await account(remote)
        a.account.library.update(id, name: "Week 1: notes?")
        await a.settle()

        var progress: [ExportProgress] = []
        let url = try await exportAccount(a.account, only: id) { progress.append($0) }
        defer { removeExport(url) }
        XCTAssertEqual(url.lastPathComponent, "Week 1 notes.zip")
        let checked = try unzipTest(url)
        XCTAssertEqual(checked.status, 0, checked.output)
        let files = try unzip(try Data(contentsOf: url))
        XCTAssertEqual(
            files.keys.sorted(),
            ["README.txt", "boards/Week 1 notes.acb", "boards/Week 1 notes.json", "files/\(file.hash).png", "library.json"].sorted()
        )
        XCTAssertEqual(progress.last, ExportProgress(done: 4, total: 4))
        XCTAssertEqual(String(decoding: try XCTUnwrap(files["README.txt"]), as: UTF8.self), EXPORT_README)
        let acb = try XCTUnwrap(files["boards/Week 1 notes.acb"])
        XCTAssertEqual(try encodeSnapshot(try decodeSnapshot(acb)), acb)
        XCTAssertEqual(boardOfRecords(try decodeSnapshot(acb)).strokes.map(\.id), [hexId(1)])
        let exported = try json(files["boards/Week 1 notes.json"])
        XCTAssertEqual(exported["id"] as? String, id)
        XCTAssertEqual(exported["name"] as? String, "Week 1: notes?")
        let library = try json(files["library.json"])
        XCTAssertEqual(library["format"] as? String, "altu-draw-export")
        let nodes = try XCTUnwrap(library["nodes"] as? [[String: Any]])
        XCTAssertEqual(nodes.map { $0["id"] as? String }, [id])
        XCTAssertEqual(nodes.first?["acb"] as? String, "boards/Week 1 notes.acb")

        // A board in a folder: the folder is in the path and in the library; no picture, no stickers.
        let inner = try await exportAccount(a.account, only: inFolder) { _ in }
        defer { removeExport(inner) }
        XCTAssertEqual(inner.lastPathComponent, "Shared.zip")
        let innerFiles = try unzip(try Data(contentsOf: inner))
        XCTAssertEqual(
            innerFiles.keys.sorted(), ["README.txt", "boards/Maths week 1 2/Shared.acb", "boards/Maths week 1 2/Shared.json", "library.json"].sorted()
        )
        let innerNodes = try XCTUnwrap(try json(innerFiles["library.json"])["nodes"] as? [[String: Any]])
        XCTAssertEqual(Set(innerNodes.compactMap { $0["id"] as? String }), [folder, inFolder])

        // A board in the Trash, and something that is not a board.
        let old = try await exportAccount(a.account, only: trashed) { _ in }
        defer { removeExport(old) }
        XCTAssertEqual(try unzip(try Data(contentsOf: old)).keys.sorted(), ["README.txt", "library.json", "recently-deleted/Old.acb", "recently-deleted/Old.json"])
        do {
            _ = try await exportAccount(a.account, only: folder) { _ in }
            XCTFail("a folder is not a board")
        } catch {
            XCTAssertEqual(error as? ExportError, .noSuchCanvas(folder))
        }
    }

    /// web/e2e/plan.mjs "this device's export holds the change the server refused".
    func testAnExportHoldsTheChangeTheServerRefused() async throws {
        let remote = FakeRemote()
        remote.maxCanvases = 3
        let a = await Device(remote)
        let id = await a.newBoard("W")
        try await a.open(id)
        // The plan ended and this device has not heard: it still edits.
        remote.readOnly = [id]
        await a.edit(id) { $0.strokes.append(stroke(hexId(1))) }
        await a.settle(id)
        a.close()
        XCTAssertEqual(remote.patchCount(id), 0)
        XCTAssertEqual(a.account.outbox.failedEntries().map(\.code), [READ_ONLY_CODE])
        XCTAssertEqual(READ_ONLY_CODE, "PT403")
        XCTAssertTrue(a.account.unsyncedReadOnly(id))

        // The device's export has the stroke, for the account and for the board alone …
        for only in [nil, id] {
            let url = try await exportAccount(a.account, only: only) { _ in }
            defer { removeExport(url) }
            let files = try unzip(try Data(contentsOf: url))
            XCTAssertEqual(boardOfRecords(try decodeSnapshot(try XCTUnwrap(files["boards/W.acb"]))).strokes.map(\.id), [hexId(1)])
            let board = try XCTUnwrap(try json(files["boards/W.json"])["board"] as? [String: Any])
            XCTAssertEqual((board["strokes"] as? [[String: Any]])?.map { $0["id"] as? String }, [hexId(1)])
        }
        XCTAssertEqual(remote.patchCount(id), 0, "exporting sent nothing")
        XCTAssertTrue(a.account.unsyncedReadOnly(id))

        // … and another device's does not: it never saw it.
        let b = await Device(remote)
        let sink = MemorySink()
        try await exportAccount(b.account, to: sink)
        let other = try unzip(sink.data)
        XCTAssertEqual(boardOfRecords(try decodeSnapshot(try XCTUnwrap(other["boards/W.acb"]))).strokes.count, 0)
    }

    func testTheExportWorksOfflineFromTheDevicesCopy() async throws {
        let remote = FakeRemote()
        // Nothing in the Trash: trashing a board drops the device's copy, and a
        // board this device holds nothing of needs the server (as on the web).
        let a = await Device(remote)
        let id = await a.newBoard("Shared")
        let folder = a.account.library.create(.folder, "Maths", nil)
        _ = a.account.library.create(.canvas, "Never opened", folder)
        await a.settle()
        try await a.open(id)
        let file = try a.account.files.put(PNG, format: .png, width: 4, height: 3)
        await a.edit(id) { board in
            board.strokes.append(stroke(hexId(1)))
            board.images.append(BoardImage(file: file, height: 3, id: hexId(0x11), layer: .behind, order: 1, width: 4, x: 0, y: 0))
        }
        a.close()
        remote.setOffline(true)
        let sink = MemorySink()
        let manifest = try await exportAccount(a.account, to: sink, now: Date(timeIntervalSince1970: 1_796_205_600))
        let files = try unzip(sink.data)
        XCTAssertEqual(boardOfRecords(try decodeSnapshot(try XCTUnwrap(files["boards/Shared.acb"]))).strokes.count, 1)
        XCTAssertNotNil(files["files/\(file.hash).png"])
        XCTAssertEqual(try XCTUnwrap(files["library.json"]), manifestJson(manifest))
        XCTAssertNotNil(files["boards/Maths/Never opened.acb"])
        XCTAssertEqual(manifest.nodes.count, 3)

        // A device that has never held the boards cannot export them offline, and leaves no file behind.
        let b = await Device(remote)
        remote.setOffline(false)
        try await b.account.library.refresh()
        remote.setOffline(true)
        let before = try FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path).filter { $0.hasPrefix("altu-draw-export-") }
        do {
            _ = try await exportAccount(b.account) { _ in }
            XCTFail("there is nothing to export from")
        } catch {
            XCTAssertEqual((error as? RemoteError)?.failure, .offline)
        }
        let after = try FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path).filter { $0.hasPrefix("altu-draw-export-") }
        XCTAssertEqual(Set(after).subtracting(before), [])
    }

    /// What `JSON.stringify` gives on the web for the same values (made with
    /// Node): the same keys in the same order, numbers as JavaScript prints them.
    func testTheJsonFormsAreWhatTheWebWrites() {
        func s(_ geometry: StrokeGeometry, _ n: Int, brush: Brush = .pen, fill: String? = nil, opacity: Double = 1, width: Double = 4, precision: Int? = 3) -> Stroke {
            Stroke(brush: brush, color: "#ffffff", fill: fill, geometry: geometry, id: hexId(n), opacity: opacity, width: width, precision: precision)
        }
        let board = Board(
            images: [
                BoardImage(
                    file: FileRef(format: .jpeg, hash: String(repeating: "ab", count: 32), height: 3, width: 4), height: 1.5, id: hexId(0x11),
                    layer: .behind, order: -0.0, width: 1e21, x: 1e-7, y: -12345.678
                ),
            ],
            strokes: [
                s(.freehand(points: [Point(x: 0, y: 0.1), Point(x: -2.5, y: 1.0 / 3.0)]), 1),
                s(.line(from: Point(x: 1, y: 2), to: Point(x: 3, y: 4)), 2, fill: "#ff0000", opacity: 0.35),
                s(.square(x: 0.125, y: -1, side: 2), 3, brush: .highlighter),
                s(.circle(cx: 1, cy: 2, r: 3), 4, width: 0.015625, precision: nil),
                s(.triangle(x: 1, y: 2, w: 3, h: 4), 5),
                s(.rightTriangle(x0: 1, y0: 2, x1: 3, y1: 4), 6),
                s(.polygon(points: [Point(x: 0, y: 0), Point(x: 1, y: 0), Point(x: 0, y: 1), Point(x: 0, y: 0)]), 7),
            ],
            texts: [
                TextBox(color: "#000000", fontSize: 16, height: 20, id: hexId(0x21), text: "a \"q\" \\ /\n\t\u{1} é 😀", width: 100, x: 123456789012345680000, y: 0.000001),
            ]
        )
        XCTAssertEqual(
            String(decoding: boardJson(board, id: "b-1", name: "Näme \"x\""), as: UTF8.self),
            ##"{"board":{"images":[{"file":{"format":"jpeg","hash":"abababababababababababababababababababababababababababababababab","height":3,"width":4},"height":1.5,"id":"0000000000000011","layer":"behind","order":0,"width":1e+21,"x":1e-7,"y":-12345.678}],"strokes":[{"brush":"pen","color":"#ffffff","geometry":{"kind":"freehand","points":[{"x":0,"y":0.1},{"x":-2.5,"y":0.3333333333333333}]},"id":"0000000000000001","opacity":1,"precision":3,"width":4},{"brush":"pen","color":"#ffffff","fill":"#ff0000","geometry":{"from":{"x":1,"y":2},"kind":"line","to":{"x":3,"y":4}},"id":"0000000000000002","opacity":0.35,"precision":3,"width":4},{"brush":"highlighter","color":"#ffffff","geometry":{"kind":"square","side":2,"x":0.125,"y":-1},"id":"0000000000000003","opacity":1,"precision":3,"width":4},{"brush":"pen","color":"#ffffff","geometry":{"cx":1,"cy":2,"kind":"circle","r":3},"id":"0000000000000004","opacity":1,"width":0.015625},{"brush":"pen","color":"#ffffff","geometry":{"h":4,"kind":"triangle","w":3,"x":1,"y":2},"id":"0000000000000005","opacity":1,"precision":3,"width":4},{"brush":"pen","color":"#ffffff","geometry":{"kind":"rightTriangle","x0":1,"x1":3,"y0":2,"y1":4},"id":"0000000000000006","opacity":1,"precision":3,"width":4},{"brush":"pen","color":"#ffffff","geometry":{"kind":"polygon","points":[{"x":0,"y":0},{"x":1,"y":0},{"x":0,"y":1},{"x":0,"y":0}]},"id":"0000000000000007","opacity":1,"precision":3,"width":4}],"texts":[{"color":"#000000","fontSize":16,"height":20,"id":"0000000000000021","text":"a \"q\" \\ /\n\t\u0001 é 😀","width":100,"x":123456789012345680000,"y":0.000001}],"version":1},"format":"altu-draw-board","id":"b-1","name":"Näme \"x\"","version":1}"##
        )
        XCTAssertEqual(
            String(
                decoding: stickersJson([Sticker(createdAt: 5, height: 10, id: "s-1", images: [], number: 1, strokes: [board.strokes[1]], texts: [], width: 10.5)]),
                as: UTF8.self
            ),
            ##"{"format":"altu-draw-stickers","stickers":[{"createdAt":5,"height":10,"id":"s-1","images":[],"number":1,"strokes":[{"brush":"pen","color":"#ffffff","fill":"#ff0000","geometry":{"from":{"x":1,"y":2},"kind":"line","to":{"x":3,"y":4}},"id":"0000000000000002","opacity":0.35,"precision":3,"width":4}],"texts":[],"width":10.5}],"version":1}"##
        )
        XCTAssertEqual(String(decoding: stickersJson([]), as: UTF8.self), ##"{"format":"altu-draw-stickers","stickers":[],"version":1}"##)
        let manifest = ExportManifest(
            exported_at: "2026-12-02T10:00:00.000Z", format: EXPORT_FORMAT,
            nodes: [
                .init(acb: nil, created_at: "c", deleted: false, deleted_at: nil, id: "f", json: nil, kind: .folder, name: "F", parent_id: nil, sort_order: 1.5, updated_at: "u"),
                .init(
                    acb: "boards/F/A.acb", created_at: "c", deleted: true, deleted_at: "d", id: "g", json: "boards/F/A.json", kind: .canvas, name: "A",
                    parent_id: "f", sort_order: 2, updated_at: "u"
                ),
            ],
            version: EXPORT_VERSION
        )
        XCTAssertEqual(
            String(decoding: manifestJson(manifest), as: UTF8.self),
            """
            {
              "exported_at": "2026-12-02T10:00:00.000Z",
              "format": "altu-draw-export",
              "nodes": [
                {
                  "acb": null,
                  "created_at": "c",
                  "deleted": false,
                  "deleted_at": null,
                  "id": "f",
                  "json": null,
                  "kind": "folder",
                  "name": "F",
                  "parent_id": null,
                  "sort_order": 1.5,
                  "updated_at": "u"
                },
                {
                  "acb": "boards/F/A.acb",
                  "created_at": "c",
                  "deleted": true,
                  "deleted_at": "d",
                  "id": "g",
                  "json": "boards/F/A.json",
                  "kind": "canvas",
                  "name": "A",
                  "parent_id": "f",
                  "sort_order": 2,
                  "updated_at": "u"
                }
              ],
              "version": 1
            }
            """
        )
        var empty = manifest
        empty.nodes = []
        empty.exported_at = "x"
        XCTAssertEqual(
            String(decoding: manifestJson(empty), as: UTF8.self),
            "{\n  \"exported_at\": \"x\",\n  \"format\": \"altu-draw-export\",\n  \"nodes\": [],\n  \"version\": 1\n}"
        )
    }

    /// The web's README, word for word (web/src/app/_lib/export/exportAccount.ts).
    func testTheReadmeIsTheWebs() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() } // …/ios/CanvasEngine/Tests/CanvasStoreTests/ExportTests.swift → the repository
        let source = try String(contentsOf: root.appendingPathComponent("web/src/app/_lib/export/exportAccount.ts"), encoding: .utf8)
        let start = try XCTUnwrap(source.range(of: "const README = `"))
        let end = try XCTUnwrap(source.range(of: "`;", range: start.upperBound..<source.endIndex))
        XCTAssertEqual(EXPORT_README, String(source[start.upperBound..<end.lowerBound]))
    }

    func testZipNamesAreSafeAndUnique() {
        XCTAssertEqual(safeName("a/b\\c:d*e?\"f<g>h|", "x"), "a b c d e f g h")
        XCTAssertEqual(safeName("  ..  ", "Canvas"), "Canvas")
        XCTAssertEqual(safeName("", "Board"), "Board")
        XCTAssertEqual(safeName(" Notes.\u{a0}\t.. ", "x"), "Notes")
        XCTAssertEqual(safeName("e\u{301}", "x"), "\u{e9}", "NFC")
        XCTAssertEqual(safeName(String(repeating: "a", count: 100), "x").count, 80)
        var names = PathNames()
        XCTAssertEqual(names.take("boards/", "A", [".acb", ".json"]), "boards/A")
        XCTAssertEqual(names.take("boards/", "a", [".acb", ".json"]), "boards/a (2)")
        XCTAssertEqual(names.take("recently-deleted/", "A", [".acb", ".json"]), "recently-deleted/A")
    }

    func testTheZipWriterStoresWhatDoesNotShrinkAndStampsTheTime() async throws {
        let sink = MemorySink()
        let zip = ZipWriter(sink, at: Date(timeIntervalSince1970: 1_796_205_600))
        try await zip.add("text.txt", String(repeating: "hello ", count: 100))
        try await zip.add("tiny.txt", "a")
        try await zip.add("picture.png", [UInt8](repeating: 7, count: 500), compress: false)
        try await zip.add("empty", [], compress: true)
        try await zip.add("ö/é.txt", "names are UTF-8")
        try await zip.finish()
        let files = try unzip(sink.data)
        XCTAssertEqual(files.keys.sorted(), ["empty", "picture.png", "text.txt", "tiny.txt", "ö/é.txt"])
        XCTAssertEqual(files["text.txt"]?.count, 600)
        XCTAssertLessThan(sink.data.count, 600 + 500 + 400, "the text was deflated")
        // Methods, from the local headers in order: deflated, stored, stored, stored.
        let bytes = [UInt8](sink.data)
        XCTAssertEqual(bytes[8], 8)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("altu-zip-test-\(UUID().uuidString).zip")
        try sink.data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let checked = try unzipTest(url)
        XCTAssertEqual(checked.status, 0, checked.output)
    }
}
