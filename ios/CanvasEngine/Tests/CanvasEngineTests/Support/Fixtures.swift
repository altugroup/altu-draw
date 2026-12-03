// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// The shared fixtures at the repository root. They are read from disk every
/// time a test runs, never copied or embedded, so a regenerated fixture is
/// what the next `swift test` sees.
enum Fixtures {
    /// …/ios/CanvasEngine/Tests/CanvasEngineTests/Support/Fixtures.swift → repo root
    static let repoRoot: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<6 { url.deleteLastPathComponent() }
        return url
    }()

    static let root = repoRoot.appendingPathComponent("fixtures")

    static func url(_ parts: String...) -> URL {
        parts.reduce(root) { $0.appendingPathComponent($1) }
    }

    static func json(_ parts: String...) throws -> JSON {
        try JSON.parse(Data(contentsOf: parts.reduce(root) { $0.appendingPathComponent($1) }))
    }

    static func bytes(_ parts: String...) throws -> [UInt8] {
        [UInt8](try Data(contentsOf: parts.reduce(root) { $0.appendingPathComponent($1) }))
    }

    /// File names in a fixture folder with the given suffix, sorted.
    static func list(_ folder: String..., suffix: String) throws -> [String] {
        let dir = folder.reduce(root) { $0.appendingPathComponent($1) }
        return try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(suffix) }.sorted()
    }
}
