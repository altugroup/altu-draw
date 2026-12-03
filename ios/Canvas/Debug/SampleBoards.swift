// SPDX-License-Identifier: AGPL-3.0-or-later

#if DEBUG
import CanvasEngine
import CanvasRender
import Foundation

/// The sample boards of fixtures/codec/boards, bundled into Debug builds
/// (project.yml copies the folder as `boards`, and fixtures/files as
/// `files`). They are the binary snapshots the server will hand out, so
/// opening one runs the real codec. Release builds have neither the folders
/// nor this code.
enum SampleBoards {
    struct Entry: Identifiable, Hashable {
        let name: String
        let url: URL
        var id: String { name }
    }

    struct Loaded {
        let name: String
        let board: Board
        let images: ImageStore
        /// File hashes the bundle has no picture for.
        let missing: [String]
    }

    private static var folder: URL? { Bundle.main.url(forResource: "boards", withExtension: nil) }
    private static var files: URL? { Bundle.main.url(forResource: "files", withExtension: nil) }

    static var all: [Entry] {
        guard let folder, let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [] }
        return names
            .filter { $0.hasSuffix(".acb") && !$0.hasSuffix(".deflate.acb") }
            .sorted()
            .map { Entry(name: String($0.dropLast(4)), url: folder.appendingPathComponent($0)) }
    }

    static func entry(named name: String) -> Entry? { all.first { $0.name == name } }

    static func load(_ entry: Entry) throws -> Loaded {
        let bytes = [UInt8](try Data(contentsOf: entry.url))
        let board = boardOfRecords(try decodeSnapshot(bytes)).board
        let images = ImageStore()
        let missing = files.map { images.load(board.images, from: $0) } ?? board.images.map(\.file.hash)
        return Loaded(name: entry.name, board: board, images: images, missing: missing)
    }
}
#endif
