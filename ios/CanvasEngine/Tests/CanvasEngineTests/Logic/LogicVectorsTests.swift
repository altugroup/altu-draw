// SPDX-License-Identifier: AGPL-3.0-or-later

import XCTest
@testable import CanvasEngine

/// Runs the logic vectors in fixtures/logic (fixtures/logic/README.md)
/// against the Swift engine. The vector files are read from disk on every
/// run, never copied, so a regenerated fixture is what the next run checks.
/// The twin of web/src/test/logic/logic-vectors.test.ts.
final class LogicVectorsTests: XCTestCase {
    private struct IndexedFn {
        var cases: Int
        var scope: String
        var tolerance: Tolerance?
    }

    private func tolerance(_ json: JSON?) throws -> Tolerance? {
        guard let json, !json.isNull else { return nil }
        return Tolerance(abs: try json.num("abs"), rel: try json.num("rel"))
    }

    private func index() throws -> (fns: [String: IndexedFn], tolerance: Tolerance) {
        let index = try Fixtures.json("logic", "index.json")
        var fns: [String: IndexedFn] = [:]
        for fn in try index.list("functions") {
            fns[try fn.str("id")] = IndexedFn(
                cases: try fn.get("cases").int(), scope: try fn.str("scope"), tolerance: try tolerance(fn["tolerance"])
            )
        }
        return (fns, try tolerance(index["tolerance"]) ?? .standard)
    }

    /// Every `shared` function is either run here or on the pending list —
    /// and the pending list names nothing that is run or gone.
    func testEverySharedFunctionIsImplementedOrPending() throws {
        let indexed = try index().fns
        XCTAssertFalse(indexed.isEmpty)
        var problems: [String] = []
        for (id, fn) in indexed.sorted(by: { $0.key < $1.key }) {
            let implemented = LOGIC_FNS[id] != nil
            let pending = PENDING_LOGIC_FNS[id] != nil
            if fn.scope == "shared" {
                if !implemented && !pending { problems.append("\(id): shared, but neither implemented nor on the pending list") }
                if implemented && pending { problems.append("\(id): implemented — remove it from the pending list") }
            } else if pending {
                problems.append("\(id): scope \(fn.scope) does not belong on the pending list")
            }
        }
        for id in PENDING_LOGIC_FNS.keys.sorted() where indexed[id] == nil { problems.append("\(id): pending, but not in the index") }
        for id in LOGIC_FNS.keys.sorted() where indexed[id] == nil { problems.append("\(id): implemented, but not in the index") }
        for (id, phase) in PENDING_LOGIC_FNS where !(5...7).contains(phase) { problems.append("\(id): pending without a phase 5–7") }
        XCTAssertTrue(problems.isEmpty, "\n" + problems.joined(separator: "\n"))

        let shared = indexed.filter { $0.value.scope == "shared" }
        let implemented = shared.filter { LOGIC_FNS[$0.key] != nil }
        var byPhase: [Int: (fns: Int, cases: Int)] = [:]
        for (id, phase) in PENDING_LOGIC_FNS {
            byPhase[phase, default: (0, 0)].fns += 1
            byPhase[phase, default: (0, 0)].cases += indexed[id]?.cases ?? 0
        }
        let phases = byPhase.sorted { $0.key < $1.key }.map { "phase \($0.key): \($0.value.fns) fns / \($0.value.cases) cases" }
        print(
            "logic vectors: \(implemented.count) of \(shared.count) shared functions implemented "
                + "(\(implemented.reduce(0) { $0 + $1.value.cases }) cases); \(PENDING_LOGIC_FNS.count) pending — "
                + phases.joined(separator: ", ") + "; \(indexed.count - shared.count) not shared (skipped)"
        )
    }

    func testVectors() throws {
        let (indexed, standard) = try index()
        var ran = 0
        var skipped = 0
        var seen: [String: Int] = [:]
        var failures: [String] = []
        let root = Fixtures.url("logic")
        let areas = try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()
        var files = 0
        for area in areas {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: root.appendingPathComponent(area).path, isDirectory: &isDirectory),
                  isDirectory.boolValue
            else { continue }
            for file in try Fixtures.list("logic", area, suffix: ".json") {
                files += 1
                let vectors = try Fixtures.json("logic", area, file)
                XCTAssertEqual(try vectors.str("schema"), "altu-canvas/logic-vectors@1", file)
                XCTAssertEqual(try vectors.str("area"), area, file)
                let cases = try vectors.list("cases")
                XCTAssertFalse(cases.isEmpty, file)
                for entry in cases {
                    let id = try entry.str("fn")
                    let name = try entry.str("name")
                    seen[id, default: 0] += 1
                    guard let known = indexed[id] else {
                        failures.append("\(area)/\(file) · \(name): fn \(id) is not in the index")
                        continue
                    }
                    guard let fn = LOGIC_FNS[id] else {
                        skipped += 1
                        continue
                    }
                    ran += 1
                    let limit = try tolerance(entry["tolerance"]) ?? known.tolerance ?? standard
                    do {
                        let actual = try fn(try entry.get("input"))
                        var expected = try entry.get("expected")
                        if let filter = LOGIC_EXPECTED_FILTERS[id] { expected = try filter(expected) }
                        if let diff = mismatch(actual, expected, limit) {
                            failures.append("\(id) · \(name): \(diff)")
                        }
                    } catch {
                        failures.append("\(id) · \(name): threw \(error)")
                    }
                }
            }
        }
        XCTAssertGreaterThan(files, 0)
        // The index's case counts are the files' case counts.
        for (id, fn) in indexed where seen[id] != fn.cases {
            failures.append("\(id): the index says \(fn.cases) cases, the files hold \(seen[id] ?? 0)")
        }
        print("logic vectors: \(ran) cases run, \(skipped) cases of pending or web-only functions skipped, \(files) files")
        XCTAssertTrue(failures.isEmpty, "\(failures.count) failures\n" + failures.prefix(60).joined(separator: "\n"))
    }
}
