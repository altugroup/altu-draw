// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import Foundation

/// The scratch board of Debug builds ("My board" on the sample list, and
/// what the board twins in ios/CanvasUITests draw on): one snapshot message
/// of the board format (spec/board-format.md) in Application Support/Boards.
/// It belongs to no account and is never sent anywhere. The account's boards
/// are kept by CanvasStore's `BoardStore` (docs/PLAN.md §5); Release builds
/// have no scratch board.
final class FileBoardStore {
    private let folder: URL
    /// Stamps of the scratch board's records. A constant: nothing that
    /// identifies the device is made or kept for it.
    private let device = "0000000000000001"

    init(folder: URL? = nil) {
        self.folder = folder ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Boards", isDirectory: true)
    }

    private func url(_ id: String) -> URL { folder.appendingPathComponent("\(id).acb") }

    /// The stored board, or nil when there is none yet.
    func load(_ id: String) throws -> Board? {
        let file = url(id)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        return boardOfRecords(try decodeSnapshot([UInt8](try Data(contentsOf: file)))).board
    }

    func save(_ id: String, _ board: Board) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var records = stampContent(board.content, device)
        // The background (spec §13) is one more record, after the items.
        if let background = board.background {
            let clock = records.count + 1
            records.append(LiveRecord(.background(background), c: clock, oc: clock, op: device, p: device))
        }
        let bytes = try encodeSnapshot(RecordSet(records: records))
        try Data(bytes).write(to: url(id), options: .atomic)
    }

    /// Remove every stored board (tests).
    func removeAll() {
        try? FileManager.default.removeItem(at: folder)
    }
}
