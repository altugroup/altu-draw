// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import XCTest
@testable import CanvasEngine

/// Seeded property tests: the twin of web/src/app/_lib/codec/fuzz.test.ts
/// (random model: web/src/test/codec/randomModel.ts). A failure prints the
/// seed and the case number; CODEC_FUZZ_SEED and CODEC_FUZZ_SCALE (a
/// multiplier on the case counts) rerun or widen them.
final class CodecFuzzTests: XCTestCase {
    private let seed = UInt32(ProcessInfo.processInfo.environment["CODEC_FUZZ_SEED"] ?? "") ?? 20_261_202
    private let scale = Double(ProcessInfo.processInfo.environment["CODEC_FUZZ_SCALE"] ?? "") ?? 1

    private func runs(_ count: Int) -> Int { max(1, Int((Double(count) * scale + 0.5).rounded(.down))) }

    /// What a decoder may answer to bytes it is given; nothing else.
    private let wireErrors: Set<CodecErrorCode> = [
        .magic, .version, .kind, .flags, .tooLarge, .truncated, .trailing, .inflate, .checksum, .utf8, .value, .canonical,
    ]

    // ── Random model ───────────────────────────────────────────────────

    private let texts = ["", "a", "Hello", "två rader\nhär", "$x^2$", "日本語 🎨", "\u{feff}BOM first", "tab\there", "é", "\u{0}nul"]

    private func randomColor(_ rng: Rng) -> String {
        let roll = rng.next()
        if roll < 0.6 { return rng.pick(FORMAT_PALETTE) }
        if roll < 0.7 { return rng.pick(FORMAT_PALETTE).uppercased() }
        if roll < 0.85 { return "#\(rng.hex(3))" }
        if roll < 0.95 { return "#\(rng.hex(4))" }
        return "#\(rng.hex(2).prefix(3))"
    }

    /// A coordinate: mostly screen-sized, sometimes far away or tiny.
    private func randomCoordinate(_ rng: Rng) -> Double {
        let roll = rng.next()
        if roll < 0.7 { return rng.range(-2000, 2000) }
        if roll < 0.8 { return Double(rng.int(-500, 500)) / 8 }
        if roll < 0.9 { return rng.range(-1e9, 1e9) }
        if roll < 0.95 { return rng.range(-1e-3, 1e-3) }
        return rng.range(-1e15, 1e15)
    }

    private func randomPoints(_ rng: Rng, _ count: Int) -> [Point] {
        var points = [Point(x: randomCoordinate(rng), y: randomCoordinate(rng))]
        let step = rng.pick([0.001, 0.1, 1, 3, 200])
        for i in 1..<max(1, count) {
            let last = points[i - 1]
            points.append(Point(x: last.x + rng.range(-step, step), y: last.y + rng.range(-step, step)))
        }
        return count == 1 ? [points[0]] : points
    }

    private func randomGeometry(_ rng: Rng) -> StrokeGeometry {
        func size() -> Double { rng.pick([1e-6, 0.5, 20, 300, 1e6]) * rng.range(0.5, 1.5) }
        switch rng.int(0, 6) {
        case 0: return .freehand(points: randomPoints(rng, rng.pick([1, 1, 2, 5, 40, 200])))
        case 1:
            return .line(from: Point(x: randomCoordinate(rng), y: randomCoordinate(rng)), to: Point(x: randomCoordinate(rng), y: randomCoordinate(rng)))
        case 2: return .square(x: randomCoordinate(rng), y: randomCoordinate(rng), side: size())
        case 3: return .circle(cx: randomCoordinate(rng), cy: randomCoordinate(rng), r: size())
        case 4: return .triangle(x: randomCoordinate(rng), y: randomCoordinate(rng), w: size(), h: size())
        case 5: return .rightTriangle(x0: randomCoordinate(rng), y0: randomCoordinate(rng), x1: randomCoordinate(rng), y1: randomCoordinate(rng))
        default: return .polygon(points: randomPoints(rng, rng.int(3, 8)))
        }
    }

    private func randomStroke(_ rng: Rng, _ id: String) -> Stroke {
        var stroke = Stroke(
            brush: rng.pick([.pen, .highlighter]), color: randomColor(rng), geometry: randomGeometry(rng), id: id,
            opacity: rng.next() < 0.5 ? Double(rng.int(1, 20)) / 20 : rng.next(),
            width: rng.next() < 0.7 ? Double(rng.int(2, 1200)) / 2 : rng.range(1e-4, 900)
        )
        if rng.next() < 0.3 { stroke.fill = randomColor(rng) }
        // Usually set, as the engine will; sometimes left to the encoder.
        if rng.next() < 0.8 { stroke.precision = rng.int(-16, 24) }
        return stroke
    }

    private func randomText(_ rng: Rng, _ id: String) -> TextBox {
        TextBox(
            color: randomColor(rng), fontSize: rng.pick([18, 22.5, 0.017578125, 1800]), height: rng.range(0, 500), id: id,
            text: rng.pick(texts) + (rng.next() < 0.2 ? String(repeating: "x", count: rng.int(0, 300)) : ""),
            width: rng.range(0, 800), x: randomCoordinate(rng), y: rng.next() < 0.05 ? -0.0 : randomCoordinate(rng)
        )
    }

    private func randomImage(_ rng: Rng, _ id: String) -> BoardImage {
        BoardImage(
            file: FileRef(format: rng.pick([.jpeg, .png]), hash: rng.hex(32), height: rng.int(1, 4000), width: rng.int(1, 4000)),
            height: rng.range(1, 2000), id: id, layer: rng.pick([.behind, .front]),
            order: rng.pick([0, 1, -1, 0.5, 1.25, rng.range(-10, 10)]), width: rng.range(1, 2000), x: randomCoordinate(rng),
            y: randomCoordinate(rng)
        )
    }

    private func randomBytes(_ rng: Rng, _ max: Int) -> [UInt8] { rng.bytes(rng.int(0, max)) }

    private func randomKind(_ rng: Rng) -> String {
        let roll = rng.next()
        return roll < 0.6 ? "stroke" : roll < 0.8 ? "text" : roll < 0.95 ? "image" : "unknown"
    }

    /// An item of the given kind, sometimes with bytes from a "newer version".
    private func randomItem(_ rng: Rng, _ id: String, _ kind: String? = nil) -> CodecItem {
        let k = kind ?? randomKind(rng)
        func extra() -> [UInt8]? {
            guard rng.next() < 0.08 else { return nil }
            let bytes = randomBytes(rng, 12)
            return bytes.isEmpty ? nil : bytes
        }
        switch k {
        case "stroke":
            let d = randomStroke(rng, id)
            return .stroke(d, extra: extra())
        case "text":
            let d = randomText(rng, id)
            return .text(d, extra: extra())
        case "image":
            let d = randomImage(rng, id)
            return .image(d, extra: extra())
        default:
            return .unknown(id: id, kind: rng.pick([6, 7, 77, 300, 4_294_967_295]), raw: randomBytes(rng, 40))
        }
    }

    /// A device working on a board: it knows a clock and a set of live items,
    /// and each call makes one save's worth of records (creates, edits, deletes).
    private final class RandomDevice {
        var clock = 0
        let id: String
        init(_ rng: Rng) { id = rng.hex(8) }
    }

    /// One save against what the device currently sees. `seen` is in a fixed
    /// order (by id) so a seed always gives the same run.
    private func save(_ device: RandomDevice, _ rng: Rng, _ seen: RecordMap, maxChanges: Int = 6) -> [BoardRecord] {
        var live: [LiveRecord] = []
        for key in seen.keys.sorted() {
            let record = seen[key]!
            device.clock = max(device.clock, record.c)
            if case .live(let item) = record {
                device.clock = max(device.clock, item.oc)
                live.append(item)
            }
        }
        var out: [BoardRecord] = []
        var touched = Set<String>()
        for _ in 0..<rng.int(1, maxChanges) {
            let roll = rng.next()
            let target = live.isEmpty ? nil : rng.pick(live)
            if roll < 0.5 || target == nil || touched.contains(target!.id) {
                let id = rng.hex(8)
                device.clock += 1
                out.append(.live(LiveRecord(randomItem(rng, id), c: device.clock, oc: device.clock, op: device.id, p: device.id)))
            } else if roll < 0.8, let target {
                touched.insert(target.id)
                // An edit keeps the item's kind (and, for an unknown kind, its number).
                let item: CodecItem
                if case .unknown(let id, let kind, _) = target.item {
                    item = .unknown(id: id, kind: kind, raw: randomBytes(rng, 40))
                } else {
                    item = randomItem(rng, target.id, target.item.k)
                }
                device.clock += 1
                out.append(.live(LiveRecord(item, c: device.clock, oc: target.oc, op: target.op, p: device.id)))
            } else if let target {
                touched.insert(target.id)
                device.clock += 1
                out.append(.tombstone(Tombstone(c: device.clock, id: target.id, p: device.id)))
            }
        }
        return out
    }

    private func toSet(_ records: [BoardRecord]) -> RecordSet {
        var set = RecordSet()
        for record in records {
            switch record {
            case .live(let live): set.records.append(live)
            case .tombstone(let tombstone): set.tombstones.append(tombstone)
            }
        }
        return set
    }

    /// A whole random board: a few devices saving in turn.
    private func randomBoard(_ rng: Rng, saves: Int? = nil) -> RecordMap {
        let count = saves ?? rng.int(0, 12)
        let devices = (0..<rng.int(1, 3)).map { _ in RandomDevice(rng) }
        var map: RecordMap = [:]
        for _ in 0..<count {
            for record in save(rng.pick(devices), rng, map) { map[record.id] = record }
        }
        return map
    }

    // ── Expectations ───────────────────────────────────────────────────

    /// `after` is `before` moved onto its grid: each number off by at most
    /// half a step (web/src/test/codec/expectQuantized.ts).
    private func quantizedProblem(_ before: Stroke, _ after: Stroke) throws -> String? {
        let precision = strokePrecision(before)
        let step = 1 / pow2(precision)
        if after.precision != precision { return "precision \(String(describing: after.precision)) ≠ \(precision)" }
        if after.geometry.kind != before.geometry.kind { return "geometry kind" }
        let original = geometryNumbers(before.geometry)
        let decoded = geometryNumbers(after.geometry)
        if original.count != decoded.count { return "number count" }
        let limit = 1_125_899_906_842_624 * step
        let exactHalf: Bool
        switch before.geometry.kind {
        case .freehand, .polygon, .line, .rightTriangle: exactHalf = true
        default: exactHalf = false
        }
        for i in 0..<original.count {
            // Saturated values aside, a size smaller than half a step becomes one step.
            if abs(original[i]) >= limit {
                if abs(decoded[i]) != limit { return "saturation at \(i)" }
            } else if abs(decoded[i] - original[i]) > (exactHalf ? step / 2 : step) {
                return "number \(i): \(decoded[i]) vs \(original[i]) (step \(step))"
            }
            let onGrid = decoded[i] * pow2(precision)
            if onGrid != onGrid.rounded(.towardZero) { return "number \(i) is off the grid" }
        }
        if after.brush != before.brush { return "brush" }
        if after.color != (try canonicalColor(before.color)) { return "colour" }
        if after.fill != (try before.fill.map(canonicalColor)) { return "fill" }
        if after.width != before.width { return "width" }
        if after.opacity != Double(quantizeOpacity(before.opacity)) / 200 { return "opacity" }
        if after.id != before.id { return "id" }
        return nil
    }

    private func itemProblem(_ before: CodecItem, _ after: CodecItem) throws -> String? {
        if after.k != before.k || after.id != before.id { return "kind or id" }
        switch (before, after) {
        case (.unknown(_, let kindA, let rawA), .unknown(_, let kindB, let rawB)):
            return kindA == kindB && rawA == rawB ? nil : "unknown item changed"
        case (.stroke(let a, let extraA), .stroke(let b, let extraB)):
            if (extraA ?? []) != (extraB ?? []) { return "extra" }
            return try quantizedProblem(a, b)
        case (.text(var a, let extraA), .text(let b, let extraB)):
            if (extraA ?? []) != (extraB ?? []) { return "extra" }
            a.color = try canonicalColor(a.color)
            if a.y == 0 { a.y = 0 }
            return a == b && b.y.sign == .plus || b.y != 0 && a == b ? nil : "text changed"
        case (.image(let a, let extraA), .image(let b, let extraB)):
            if (extraA ?? []) != (extraB ?? []) { return "extra" }
            return a == b ? nil : "image changed"
        case (.background(var a, let extraA), .background(let b, let extraB)):
            if (extraA ?? []) != (extraB ?? []) { return "extra" }
            a.color = try canonicalColor(a.color)
            return a == b ? nil : "background changed"
        default:
            return "kind"
        }
    }

    private func setProblem(_ before: RecordSet, _ after: RecordSet) throws -> String? {
        var map: RecordMap = [:]
        for record in recordsOf(before) { map[record.id] = record }
        let sorted = toRecordSet(map)
        if after.records.count != sorted.records.count { return "record count" }
        for (record, read) in zip(sorted.records, after.records) {
            if read.c != record.c || read.oc != record.oc || read.op != record.op || read.p != record.p { return "stamps of \(record.id)" }
            if let problem = try itemProblem(record.item, read.item) { return "\(record.id): \(problem)" }
        }
        return after.tombstones == sorted.tombstones ? nil : "tombstones"
    }

    // ── Property tests ─────────────────────────────────────────────────

    func testRandomBoardsRoundTrip() throws {
        let rng = Rng(seed)
        let count = runs(300)
        for run in 0..<count {
            let set = toRecordSet(randomBoard(rng))
            let label = "seed \(seed) case \(run)"
            let snapshot = try encodeSnapshot(set)
            let read = try decodeSnapshot(snapshot)
            XCTAssertNil(try setProblem(set, read), label)
            XCTAssertTrue(try encodeSnapshot(read) == snapshot, label)
            // The same records as a patch differ in one header byte.
            let patch = try encodePatch(set)
            XCTAssertTrue(try encodePatch(try decodePatch(patch)) == patch, label)
            // As content: the order given is kept.
            let items = Array(set.records.map(\.item).reversed())
            let content = try encodeContent(items)
            let readItems = try decodeContent(content)
            XCTAssertEqual(readItems.count, items.count, label)
            for (item, readItem) in zip(items, readItems) { XCTAssertNil(try itemProblem(item, readItem), label) }
            XCTAssertTrue(try encodeContent(readItems) == content, label)
            // Through DEFLATE and back.
            if run % 10 == 0 {
                let packed = try deflateMessage(snapshot)
                XCTAssertTrue(try inflateMessage(packed) == snapshot, label)
            }
        }
        print("codec fuzz: \(count) random boards round-trip (seed \(seed))")
    }

    func testRandomPatchSequencesMergeLikeMemory() throws {
        let rng = Rng(seed &+ 1)
        let count = runs(150)
        for run in 0..<count {
            let label = "seed \(seed) case \(run)"
            let devices = (0..<rng.int(1, 3)).map { _ in RandomDevice(rng) }
            var seen = [Int](repeating: 0, count: devices.count)
            var views = [RecordMap](repeating: [:], count: devices.count)
            var truth: RecordMap = [:]
            // The server: a snapshot and the patches after it, as bytes.
            var snapshot: [UInt8]?
            var patches: [[UInt8]] = []
            var published: [[BoardRecord]] = []

            for _ in 0..<rng.int(1, 25) {
                let d = rng.int(0, devices.count - 1)
                // Sometimes a device has been offline and sees only its own work.
                if rng.next() < 0.7 {
                    while seen[d] < published.count {
                        mergeRecords(&views[d], published[seen[d]])
                        seen[d] += 1
                    }
                }
                let records = save(devices[d], rng, views[d])
                mergeRecords(&views[d], records)
                mergeRecords(&truth, records)
                published.append(records)
                patches.append(try encodePatch(toSet(records)))
                if rng.next() < 0.15 {
                    // Compaction: fold the patches into a new snapshot.
                    snapshot = try encodeSnapshot(mergeAll(try snapshot.map(decodeSnapshot), try patches.map(decodePatch)))
                    patches = []
                }
            }

            let expected = try encodeSnapshot(toRecordSet(truth))
            func open(_ order: [[UInt8]]) throws -> [UInt8] {
                try encodeSnapshot(mergeAll(try snapshot.map(decodeSnapshot), try order.map(decodePatch)))
            }
            XCTAssertTrue(try open(patches) == expected, label)
            // Any order, and a patch stored twice, give the same board.
            XCTAssertTrue(try open(rng.shuffled(patches) + patches.prefix(2)) == expected, label)
            // A snapshot carries everything a later merge needs: old patches
            // applied again on top of it change nothing.
            let compacted = try decodeSnapshot(expected)
            let replayed = mergeAll(compacted, try published.map { try decodePatch(try encodePatch(toSet($0))) })
            XCTAssertTrue(try encodeSnapshot(replayed) == expected, label)
        }
        print("codec fuzz: \(count) random patch sequences (seed \(seed &+ 1))")
    }

    // ── Corrupt input ──────────────────────────────────────────────────

    private func mutate(_ rng: Rng, _ input: [UInt8]) -> [UInt8] {
        var bytes = input
        func at() -> Int { rng.int(0, max(0, bytes.count - 1)) }
        switch rng.int(0, 8) {
        case 0:
            if !bytes.isEmpty { bytes[at()] ^= UInt8(1 << rng.int(0, 7)) }
            return bytes
        case 1:
            if !bytes.isEmpty { bytes[at()] = rng.pick([0, 1, 0x7f, 0x80, 0xff, UInt8(rng.int(0, 255))]) }
            return bytes
        case 2:
            return Array(bytes[..<at()])
        case 3:
            return bytes + rng.bytes(rng.int(1, 9))
        case 4:
            let start = at()
            return Array(bytes[..<min(start, bytes.count)]) + Array(bytes[min(bytes.count, start + rng.int(1, 12))...])
        case 5:
            let start = min(at(), bytes.count)
            return Array(bytes[..<start]) + rng.bytes(rng.int(1, 6)) + Array(bytes[start...])
        case 6:
            let start = min(at(), bytes.count)
            let end = min(bytes.count, start + rng.int(1, 30))
            return Array(bytes[..<end]) + Array(bytes[start..<end]) + Array(bytes[end...])
        case 7:
            // Several small changes at once.
            var i = rng.int(2, 5)
            while i > 0 && !bytes.isEmpty {
                bytes[at()] = UInt8(rng.int(0, 255))
                i -= 1
            }
            return bytes
        default:
            // A varint-shaped change: stretch a byte into a longer encoding.
            let start = at()
            let byte = start < bytes.count ? bytes[start] : 0
            return Array(bytes[..<min(start, bytes.count)]) + [byte | 0x80, rng.pick([0, 1, 0x7f])] + Array(bytes[min(bytes.count, start + 1)...])
        }
    }

    /// The body of a canonical message, changed, under a correct header and CRC.
    private func mutateBody(_ rng: Rng, _ message: [UInt8]) throws -> [UInt8] {
        let header = try readHeader(message)
        let body = mutate(rng, Array(message[header.bodyOffset...]))
        return try frame(header.kind, body.count, crc32(body), body, false)
    }

    private func sampleMessages(_ rng: Rng) throws -> [[UInt8]] {
        var out: [[UInt8]] = []
        for i in 0..<24 {
            let set = toRecordSet(randomBoard(rng, saves: rng.int(1, 6)))
            out.append(i % 3 == 0 ? try encodePatch(set) : try encodeSnapshot(set))
            if i % 4 == 0 { out.append(try encodeContent((0..<rng.int(0, 6)).map { _ in randomItem(rng, rng.hex(8)) })) }
        }
        return out
    }

    /// "ok", a wire error code, or a description of something that must not happen.
    private func outcome(_ input: [UInt8], compressedAllowed: Bool) -> String {
        do {
            let canonical = compressedAllowed ? try inflateMessage(input) : input
            let read = try decodeMessage(canonical)
            // Whatever is accepted is canonical: writing it again gives the input.
            return try encodeMessage(read) == canonical ? "ok" : "accepted a non-canonical message"
        } catch let error as CodecError {
            return wireErrors.contains(error.code) ? error.code.rawValue : "threw CodecError \(error.code.rawValue)"
        } catch {
            return "threw \(error)"
        }
    }

    private func isAllowed(_ outcome: String) -> Bool {
        outcome == "ok" || CodecErrorCode(rawValue: outcome).map(wireErrors.contains) == true
    }

    func testChangedBodyDecodesCanonicallyOrFailsWithSpecifiedError() throws {
        let rng = Rng(seed &+ 2)
        let messages = try sampleMessages(rng)
        var seen: [String: Int] = [:]
        let count = runs(20000)
        for run in 0..<count {
            let input = try mutateBody(rng, rng.pick(messages))
            let result = outcome(input, compressedAllowed: false)
            if !isAllowed(result) {
                XCTFail("seed \(seed) case \(run): \(result)\ninput: \(toHex(input))")
                return
            }
            seen[result, default: 0] += 1
        }
        // The fuzzer reaches the parser, not just one early check.
        for code in ["ok", "truncated", "trailing", "value", "canonical", "utf8"] { XCTAssertGreaterThan(seen[code] ?? 0, 0, code) }
        print("codec fuzz: \(count) changed bodies: \(seen.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))")
    }

    func testChangedBytesAnywhereNeverThrowAnythingElse() throws {
        let rng = Rng(seed &+ 3)
        let stored = try sampleMessages(rng)
        let messages = stored + (try stored.map(deflateMessage))
        var seen: [String: Int] = [:]
        let count = runs(6000)
        for run in 0..<count {
            let input = mutate(rng, rng.pick(messages))
            let result = outcome(input, compressedAllowed: true)
            if !isAllowed(result) {
                XCTFail("seed \(seed) case \(run): \(result)\ninput: \(toHex(input))")
                return
            }
            seen[result, default: 0] += 1
        }
        for code in ["magic", "version", "kind", "flags", "checksum", "inflate", "truncated", "trailing"] {
            XCTAssertGreaterThan(seen[code] ?? 0, 0, code)
        }
        print("codec fuzz: \(count) changed messages: \(seen.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))")
    }

    func testRandomBytesAfterValidHeader() throws {
        let rng = Rng(seed &+ 4)
        let count = runs(5000)
        for run in 0..<count {
            let body = (0..<rng.int(0, 60)).map { _ in rng.pick([0, 1, 2, 3, UInt8(rng.int(0, 255))]) }
            let input = try frame(rng.pick([MessageKind.snapshot, .patch, .content]), body.count, crc32(body), body, false)
            let result = outcome(input, compressedAllowed: false)
            if !isAllowed(result) {
                XCTFail("seed \(seed) case \(run): \(result)\ninput: \(toHex(input))")
                return
            }
        }
        print("codec fuzz: \(count) random bodies")
    }

    // ── Sample boards (web/src/app/_lib/codec/boards.test.ts) ──────────

    func testSampleBoardsRoundTrip() throws {
        for file in try Fixtures.list("boards", suffix: ".json") {
            let name = String(file.dropLast(5))
            let json = try Fixtures.json("boards", file)
            let board = try Board(json)
            let records = try fixtureRecords(json)
            let canonical = try encodeSnapshot(records)
            let read = try decodeSnapshot(canonical)
            // bytes → model → bytes
            XCTAssertTrue(try encodeSnapshot(read) == canonical, name)
            // through DEFLATE
            let packed = try packSnapshot(records)
            XCTAssertTrue(try encodeSnapshot(try unpackSnapshot(packed)) == canonical, name)
            // model → bytes → model
            let after = boardOfRecords(read)
            XCTAssertEqual(after.strokes.map(\.id), board.strokes.map(\.id), name)
            for (before, decoded) in zip(board.strokes, after.strokes) { XCTAssertNil(try quantizedProblem(before, decoded), "\(name) \(before.id)") }
            XCTAssertEqual(after.texts, try board.texts.map { var text = $0; text.color = try canonicalColor(text.color); return text }, name)
            XCTAssertEqual(after.images, board.images, name)
            XCTAssertEqual(read.tombstones.count, try json["sync"]?.list("tombstones").count ?? 0, name)
        }
    }

    /// Encode/decode timing on the largest sample (docs/PLAN.md §4): printed,
    /// with a generous bound so a quadratic slip is caught.
    func testHandwritingPageTiming() throws {
        let canonical = try Fixtures.bytes("codec", "boards", "handwriting-page.acb")
        let deflated = try Fixtures.bytes("codec", "boards", "handwriting-page.deflate.acb")
        func time(_ label: String, _ run: () throws -> Void) rethrows -> Double {
            var best = Double.infinity
            for _ in 0..<5 {
                let start = DispatchTime.now().uptimeNanoseconds
                try run()
                best = min(best, Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
            }
            return best
        }
        var set = RecordSet()
        let decode = try time("decode") { set = try decodeSnapshot(canonical) }
        let encode = try time("encode") { _ = try encodeSnapshot(set) }
        let inflate = try time("inflate") { _ = try inflateMessage(deflated) }
        var packedSize = 0
        let deflate = try time("deflate") { packedSize = try deflateMessage(canonical).count }
        let unpackAll = try time("unpack") { _ = try unpackSnapshot(deflated) }
        let packAll = try time("pack") { _ = try packSnapshot(set) }
        #if DEBUG
        let build = "debug"
        #else
        let build = "release"
        #endif
        print(String(
            format: "codec timing (handwriting-page, %d strokes, %d bytes canonical, %d bytes deflated by Compression, %@ build, best of 5): "
                + "decode %.2f ms, encode %.2f ms, inflate %.2f ms, deflate %.2f ms, unpack (inflate+decode) %.2f ms, pack (encode+deflate) %.2f ms",
            set.records.count, canonical.count, packedSize, build, decode, encode, inflate, deflate, unpackAll, packAll
        ))
        XCTAssertLessThan(unpackAll, 2000)
        XCTAssertLessThan(packAll, 2000)
    }
}
