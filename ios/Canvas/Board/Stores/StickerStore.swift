// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import Foundation

/// Where the sticker drawer's stickers are kept (spec §11; the web's
/// `StickerBackend` in web/src/app/_lib/stickers.ts).
protocol StickerBackend: AnyObject {
    /// By number, then age.
    func list() -> [Sticker]
    func subscribe(_ listener: @escaping () -> Void) -> () -> Void
    /// Save a sticker under the lowest free number, which is returned.
    @discardableResult
    func add(_ sticker: Sticker) -> Int
    func remove(_ id: String)
}

/// The account's stickers: rows of the `stickers` table, kept on the device
/// and changed through the outbox (CanvasStore's `StickerStore`, the web's
/// store/stickers.ts). Main thread only.
final class AccountStickers: StickerBackend {
    private let store: CanvasStore.StickerStore

    init(_ store: CanvasStore.StickerStore) {
        self.store = store
    }

    func list() -> [Sticker] { MainActor.assumeIsolated { store.list() } }
    func subscribe(_ listener: @escaping () -> Void) -> () -> Void { MainActor.assumeIsolated { store.subscribe(listener) } }
    @discardableResult
    func add(_ sticker: Sticker) -> Int { MainActor.assumeIsolated { store.add(sticker) } }
    func remove(_ id: String) { MainActor.assumeIsolated { store.remove(id) } }
}

/// The stickers of the Debug builds' scratch and sample boards, which belong
/// to no account. One row per sticker, as the server keeps them (supabase/README.md): the
/// content is `body`, the binary board format's content message, deflated
/// (`packContent`); `file_hashes` lists its image files, so file cleanup
/// keeps them. Deleting is a soft delete. Application Support/Stickers.
final class DeviceStickerStore: StickerBackend {
    static let shared = DeviceStickerStore()

    struct Row: Codable {
        var body: Data
        var created_at: Double
        var deleted: Bool
        var file_hashes: [String]
        var height: Double
        var id: String
        var number: Int
        var updated_at: Double
        var width: Double
    }

    private let file: URL
    private var rows: [String: Row] = [:]
    private var stickers: [Sticker] = []
    private var listeners: [Int: () -> Void] = [:]
    private var nextListener = 0

    init(folder: URL? = nil) {
        let base = folder ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Stickers", isDirectory: true)
        file = base.appendingPathComponent("stickers.json")
        if let data = try? Data(contentsOf: file), let list = try? JSONDecoder().decode([Row].self, from: data) {
            for row in list { rows[row.id] = row }
        }
        publish()
    }

    static func sticker(of row: Row) -> Sticker? {
        guard let items = try? unpackContent([UInt8](row.body)) else {
            NSLog("Altu Draw: a sticker could not be read: \(row.id)")
            return nil
        }
        let content = contentOfItems(items)
        return Sticker(
            createdAt: row.created_at, height: row.height, id: row.id, images: content.images, number: row.number,
            strokes: content.strokes, texts: content.texts, width: row.width
        )
    }

    static func row(of sticker: Sticker, deleted: Bool = false) throws -> Row {
        let now = Date().timeIntervalSince1970 * 1000
        return Row(
            body: Data(try packContent(itemsOfContent(sticker.content))), created_at: sticker.createdAt > 0 ? sticker.createdAt : now,
            deleted: deleted, file_hashes: Array(Set(sticker.images.map(\.file.hash))).sorted(), height: sticker.height, id: sticker.id,
            number: sticker.number, updated_at: now, width: sticker.width
        )
    }

    private func publish() {
        stickers = rows.values.filter { !$0.deleted }.compactMap(Self.sticker(of:)).sorted {
            $0.number != $1.number ? $0.number < $1.number : $0.createdAt != $1.createdAt ? $0.createdAt < $1.createdAt : $0.id < $1.id
        }
        for listener in listeners.values { listener() }
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(rows.values.sorted { $0.id < $1.id }).write(to: file, options: .atomic)
        } catch {
            NSLog("Altu Draw: saving the stickers failed: \(error)")
        }
    }

    func list() -> [Sticker] { stickers }

    func subscribe(_ listener: @escaping () -> Void) -> () -> Void {
        nextListener += 1
        let id = nextListener
        listeners[id] = listener
        return { [weak self] in self?.listeners[id] = nil }
    }

    @discardableResult
    func add(_ sticker: Sticker) -> Int {
        let free = lowestFreeNumber(stickers.map(\.number))
        var numbered = sticker
        numbered.number = free
        guard let row = try? Self.row(of: numbered) else { return 0 }
        rows[row.id] = row
        save()
        publish()
        return free
    }

    func remove(_ id: String) {
        guard var row = rows[id], !row.deleted else { return }
        row.deleted = true
        row.updated_at = Date().timeIntervalSince1970 * 1000
        rows[id] = row
        save()
        publish()
    }

    /// Remove every sticker (tests).
    func removeAll() {
        rows = [:]
        try? FileManager.default.removeItem(at: file)
        publish()
    }
}
