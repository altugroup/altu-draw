// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import XCTest
@testable import CanvasEngine

/// Runs the cross-platform vectors in fixtures/codec (spec/board-format.md
/// §14). The twin of web/src/app/_lib/codec/vectors.test.ts; it only reads
/// the fixture files.
final class CodecVectorsTests: XCTestCase {
    private func bytes(_ json: JSON) throws -> [UInt8] { try hexBytes(json) }

    private func double(_ entry: JSON) throws -> Double {
        let bits = try hexBytes(entry.get("bits"))
        return Double(bitPattern: bits.reduce(UInt64(0)) { $0 << 8 | UInt64($1) })
    }

    private func codeOf(_ run: () throws -> Void) -> String {
        do {
            try run()
        } catch let error as CodecError {
            return error.code.rawValue
        } catch {
            return "threw \(error)"
        }
        return "none"
    }

    private func written(_ write: (inout Writer) throws -> Void) rethrows -> String {
        var writer = Writer()
        try write(&writer)
        return toHex(writer.finish())
    }

    // ── primitives.json ────────────────────────────────────────────────

    func testPrimitives() throws {
        let p = try Fixtures.json("codec", "primitives.json")
        var count = 0

        for entry in try p.list("varint") {
            let hex = try entry.str("hex")
            let value = UInt64(try entry.num("value"))
            XCTAssertEqual(try written { try $0.varint(value) }, hex)
            var reader = Reader(try bytes(entry.get("hex")))
            XCTAssertEqual(try reader.varint(), value)
            XCTAssertEqual(reader.remaining, 0)
            count += 1
        }
        for entry in try p.list("varintInvalid") {
            let data = try bytes(entry.get("hex"))
            let hex = try entry.str("hex")
            XCTAssertEqual(codeOf { var reader = Reader(data); _ = try reader.varint() }, try entry.str("error"), hex)
            count += 1
        }
        for entry in try p.list("zigzag") {
            let hex = try entry.str("hex")
            let value = Int64(try entry.num("value"))
            XCTAssertEqual(try written { try $0.zigzag(value) }, hex)
            var reader = Reader(try bytes(entry.get("hex")))
            XCTAssertEqual(try reader.zigzag(), value)
            count += 1
        }
        for entry in try p.list("quantize") {
            let precision = try entry.get("precision").int()
            let expected = Int64(try entry.num("quantum"))
            let quantum = quantize(try double(entry), precision)
            XCTAssertEqual(quantum, expected, "\(entry.shortText)")
            let back = dequantize(quantum, precision)
            XCTAssertEqual(back.bitPattern, try entry.num("back").bitPattern, "\(entry.shortText)")
            // Stable: a value already on the grid stays where it is.
            XCTAssertEqual(quantize(back, precision), expected)
            count += 1
        }
        for entry in try p.list("precisionForZoom") {
            XCTAssertEqual(precisionForZoom(try double(entry)), try entry.get("precision").int(), entry.shortText)
            count += 1
        }
        for entry in try p.list("opacity") {
            let byte = UInt8(try entry.get("byte").int())
            XCTAssertEqual(quantizeOpacity(try double(entry)), byte, entry.shortText)
            XCTAssertEqual(quantizeOpacity(Double(byte) / 200), byte)
            count += 1
        }
        for entry in try p.list("width") {
            let width = try double(entry)
            XCTAssertEqual(try written { try writeWidth(&$0, width) }, try entry.str("hex"))
            var reader = Reader(try bytes(entry.get("hex")))
            XCTAssertEqual(try readWidth(&reader).bitPattern, width.bitPattern)
            count += 1
        }
        for entry in try p.list("colour") {
            let colour = try entry.str("colour")
            XCTAssertEqual(try written { try writeColor(&$0, colour) }, try entry.str("hex"))
            XCTAssertEqual(try canonicalColor(colour), try entry.str("canonical"))
            var reader = Reader(try bytes(entry.get("hex")))
            XCTAssertEqual(try readColor(&reader), try entry.str("canonical"))
            count += 1
        }
        for entry in try p.list("colourInvalid") {
            let colour = try entry.string()
            XCTAssertEqual(codeOf { _ = try canonicalColor(colour) }, "model", colour)
            count += 1
        }
        for entry in try p.list("crc32") {
            XCTAssertEqual(crc32(try bytes(entry.get("hex"))), UInt32(try entry.num("crc")))
            count += 1
        }
        for entry in try p.list("idFromLegacy") {
            XCTAssertEqual(idFromLegacy(try entry.str("legacy")), try entry.str("id"))
            count += 1
        }
        for entry in try p.list("inferPrecision") {
            XCTAssertEqual(inferPrecision(try Stroke(entry.get("stroke"))), try entry.get("precision").int(), entry.shortText)
            count += 1
        }
        for entry in try p.list("strokePrecision") {
            XCTAssertEqual(strokePrecision(try Stroke(entry.get("stroke"))), try entry.get("precision").int(), entry.shortText)
            count += 1
        }
        XCTAssertGreaterThan(count, 200)
        print("codec vectors: primitives.json \(count) cases")
    }

    // ── items.json ─────────────────────────────────────────────────────

    func testItems() throws {
        let items = try Fixtures.json("codec", "items.json").list("items")
        for entry in items {
            let name = try entry.str("name")
            let hex = try entry.str("hex")
            let model = try itemFromJson(entry.get("item"))
            XCTAssertEqual(try written { try writeItem(&$0, model) }, hex, name)
            var reader = Reader(try bytes(entry.get("hex")))
            let read = try readItem(&reader, model.id)
            XCTAssertNil(mismatch(itemToJson(read), try entry.get("decoded"), .exact), name)
            XCTAssertEqual(try written { try writeItem(&$0, read) }, hex, name)
            let decoded = try itemFromJson(entry.get("decoded"))
            XCTAssertEqual(try written { try writeItem(&$0, decoded) }, hex, name)
        }
        XCTAssertGreaterThan(items.count, 0)
        print("codec vectors: items.json \(items.count) cases")
    }

    // ── messages.json ──────────────────────────────────────────────────

    func testMessages() throws {
        let file = try Fixtures.json("codec", "messages.json")
        let messages = try file.list("messages")
        for entry in messages {
            let name = try entry.str("name")
            let canonical = try entry.str("canonical")
            let input = try entry.get("input")
            let model: DecodedMessage
            switch try entry.str("kind") {
            case "content": model = .content(try input.list("items").map(itemFromJson))
            case "patch": model = .patch(try setFromJson(input))
            default: model = .snapshot(try setFromJson(input))
            }
            XCTAssertEqual(toHex(try encodeMessage(model)), canonical, name)
            let read = try decodeMessage(try bytes(entry.get("canonical")))
            XCTAssertNil(mismatch(messageToJson(read), try entry.get("decoded"), .exact), name)
            XCTAssertEqual(toHex(try encodeMessage(read)), canonical, name)
        }
        let compressed = try file.list("compressed")
        for entry in compressed {
            let name = try entry.str("name")
            let canonical = try entry.str("canonical")
            let data = try bytes(entry.get("compressed"))
            XCTAssertEqual(toHex(try inflateMessage(data)), canonical, name)
            XCTAssertEqual(toHex(try encodeMessage(try unpack(data))), canonical, name)
            XCTAssertEqual(codeOf { _ = try decodeMessage(data) }, "compressed", name)
            // The platform's own DEFLATE, then inflating, gives the bytes back
            // (compressed bytes are never compared).
            let canonicalBytes = try bytes(entry.get("canonical"))
            XCTAssertEqual(try inflateMessage(try deflateMessage(canonicalBytes)), canonicalBytes, name)
        }
        XCTAssertGreaterThan(messages.count + compressed.count, 0)
        print("codec vectors: messages.json \(messages.count) messages, \(compressed.count) compressed")
    }

    // ── merge.json ─────────────────────────────────────────────────────

    func testMerge() throws {
        let merges = try Fixtures.json("codec", "merge.json").list("merges")
        for scenario in merges {
            let name = try scenario.str("name")
            let expected = try scenario.str("merged")
            let snapshotJson = try scenario.get("snapshot")
            let snapshot = snapshotJson.isNull ? nil : try decodeSnapshot(try bytes(snapshotJson))
            let patches = try scenario.list("patches").map { try decodePatch(try bytes($0)) }
            let merged = mergeAll(snapshot, patches)
            XCTAssertEqual(toHex(try encodeSnapshot(merged)), expected, name)
            XCTAssertEqual(toHex(try encodeSnapshot(mergeAll(snapshot, patches.reversed()))), expected, name)
            // Compacting part of the way and carrying on gives the same board.
            for cut in 0...patches.count {
                let compacted = try decodeSnapshot(try encodeSnapshot(mergeAll(snapshot, patches[..<cut])))
                XCTAssertEqual(toHex(try encodeSnapshot(mergeAll(compacted, patches[cut...]))), expected, name)
            }
            let board = boardOfRecords(merged)
            XCTAssertEqual(board.strokes.map(\.id), try scenario.list("strokes").map { try $0.string() }, name)
            XCTAssertEqual(board.texts.map(\.id), try scenario.list("texts").map { try $0.string() }, name)
            XCTAssertEqual(board.images.map(\.id), try scenario.list("images").map { try $0.string() }, name)
        }
        XCTAssertGreaterThan(merges.count, 0)
        print("codec vectors: merge.json \(merges.count) scenarios")
    }

    // ── malformed.json ─────────────────────────────────────────────────

    func testMalformed() throws {
        let malformed = try Fixtures.json("codec", "malformed.json").list("malformed")
        var failures = 0
        for entry in malformed {
            let data = try bytes(entry.get("hex"))
            let code = codeOf { _ = try unpack(data) }
            let expected = try entry.str("error")
            if code != expected { failures += 1 }
            let name = try entry.str("name")
            XCTAssertEqual(code, expected, name)
        }
        XCTAssertGreaterThan(malformed.count, 0)
        print("codec vectors: malformed.json \(malformed.count) cases, \(failures) wrong")
    }

    // ── Encoded sample boards ──────────────────────────────────────────

    func testEncodedSampleBoards() throws {
        let index = try Fixtures.json("codec", "boards", "index.json").array()
        XCTAssertEqual(
            try index.map { "\(try $0.str("name")).json" }.sorted(),
            try Fixtures.list("boards", suffix: ".json"),
            "the index lists every board"
        )
        for entry in index {
            let name = try entry.str("name")
            let canonical = try Fixtures.bytes("codec", "boards", "\(name).acb")
            XCTAssertEqual(canonical.count, try entry.get("canonicalBytes").int(), name)
            // model → bytes
            let board = try Fixtures.json("boards", "\(name).json")
            XCTAssertTrue(try encodeSnapshot(try fixtureRecords(board)) == canonical, "\(name): model → bytes")
            // bytes → model → bytes
            let read = try decodeMessage(canonical)
            XCTAssertTrue(try encodeMessage(read) == canonical, "\(name): bytes → model → bytes")
            if try entry.flag("decoded") {
                XCTAssertNil(mismatch(messageToJson(read), try Fixtures.json("codec", "boards", "\(name).decoded.json"), .exact), name)
            }
            // compressed → the same canonical bytes
            let compressed = try Fixtures.bytes("codec", "boards", "\(name).deflate.acb")
            XCTAssertTrue(try inflateMessage(compressed) == canonical, "\(name): inflate")
            // our own DEFLATE → the same canonical bytes
            XCTAssertTrue(try inflateMessage(try deflateMessage(canonical)) == canonical, "\(name): deflate then inflate")
        }
        let stickers = try Fixtures.list("stickers", suffix: ".json")
        for file in stickers {
            let name = String(file.dropLast(5))
            let canonical = try Fixtures.bytes("codec", "stickers", "\(name).acb")
            XCTAssertTrue(try encodeContent(try fixtureItems(try Fixtures.json("stickers", file))) == canonical, "sticker \(name): model → bytes")
            let read = try decodeMessage(canonical)
            XCTAssertTrue(try encodeMessage(read) == canonical, "sticker \(name)")
            XCTAssertNil(mismatch(messageToJson(read), try Fixtures.json("codec", "stickers", "\(name).decoded.json"), .exact), name)
            XCTAssertTrue(try inflateMessage(try Fixtures.bytes("codec", "stickers", "\(name).deflate.acb")) == canonical, "sticker \(name): inflate")
        }
        print("codec vectors: \(index.count) sample boards, \(stickers.count) stickers")
    }
}
