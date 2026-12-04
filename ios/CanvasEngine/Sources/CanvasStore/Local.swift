// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import GRDB

/// The device's copy of one account: library, boards, stickers, cached image
/// files and the outbox of changes not yet sent (docs/PLAN.md §5 "Offline").
/// Mirrors web/src/app/_lib/store/local.ts.
///
/// One SQLite database per account (`SqliteDb`, through GRDB) with six
/// key → value tables, the web's six IndexedDB stores. Unit tests use
/// `MemoryDb`.
public enum StoreName: String, CaseIterable, Sendable {
    case meta, nodes, boards, outbox, stickers, files
    /// Rows of other owners' shared trees (collaboration §2.14), apart from
    /// the account's own `nodes`. Added with sharing: `SqliteDb` creates a
    /// missing table when it opens a database made before it.
    case shared
}

/// One entry of an atomic write; `value: nil` deletes the key.
public struct Write: Sendable {
    public var key: String
    public var store: StoreName
    public var value: Data?

    public init(key: String, store: StoreName, value: Data?) {
        self.key = key
        self.store = store
        self.value = value
    }
}

/// Calls may come from any thread; each is atomic.
public protocol LocalDb: AnyObject, Sendable {
    /// Every entry of a store, in key order.
    func all(_ store: StoreName) throws -> [(key: String, value: Data)]
    /// Delete the whole database (sign-out).
    func destroy() throws
    func get(_ store: StoreName, _ key: String) throws -> Data?
    func keys(_ store: StoreName) throws -> [String]
    /// Several writes at once, all or nothing.
    func write(_ writes: [Write]) throws
}

// ── Values ──────────────────────────────────────────────────────────────

/// Rows are stored as binary property lists: `Data` fields (a board's state,
/// a picture's bytes) stay raw bytes.
public func encodeValue<T: Encodable>(_ value: T) -> Data {
    let encoder = PropertyListEncoder()
    encoder.outputFormat = .binary
    // A top-level scalar or array is not a property list by itself: box it.
    return (try? encoder.encode(Box(v: value))) ?? Data()
}

public func decodeValue<T: Decodable>(_ type: T.Type, _ data: Data?) -> T? {
    guard let data else { return nil }
    return (try? PropertyListDecoder().decode(Box<T>.self, from: data))?.v
}

private struct Box<T> {
    var v: T
}

extension Box: Encodable where T: Encodable {}
extension Box: Decodable where T: Decodable {}

extension Write {
    public static func put<T: Encodable>(_ store: StoreName, _ key: String, _ value: T) -> Write {
        Write(key: key, store: store, value: encodeValue(value))
    }

    public static func delete(_ store: StoreName, _ key: String) -> Write {
        Write(key: key, store: store, value: nil)
    }
}

/// The database off the caller's thread, one call after another in the order
/// they were made — as IndexedDB transactions commit on the web.
public final class DbQueue: @unchecked Sendable {
    public let db: LocalDb
    private let queue = DispatchQueue(label: "se.altu.draw.localdb", qos: .userInitiated)

    public init(_ db: LocalDb) {
        self.db = db
    }

    private func run<T>(_ work: @escaping (LocalDb) throws -> T) async throws -> T {
        let db = self.db
        return try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result { try work(db) })
            }
        }
    }

    public func write(_ writes: [Write]) async throws {
        if writes.isEmpty { return }
        try await run { try $0.write(writes) }
    }

    public func get<T: Decodable>(_ type: T.Type, _ store: StoreName, _ key: String) async -> T? {
        (try? await run { decodeValue(type, try $0.get(store, key)) }) ?? nil
    }

    public func all<T: Decodable>(_ type: T.Type, _ store: StoreName) async -> [(key: String, value: T)] {
        let rows = (try? await run { try $0.all(store) }) ?? []
        return rows.compactMap { row in decodeValue(type, row.value).map { (row.key, $0) } }
    }

    public func has(_ store: StoreName, _ key: String) async -> Bool {
        ((try? await run { try $0.get(store, key) }) ?? nil) != nil
    }

    public func destroy() async {
        _ = try? await run { try $0.destroy() }
    }
}

// ── In memory ───────────────────────────────────────────────────────────

public final class MemoryDb: LocalDb, @unchecked Sendable {
    private var stores: [StoreName: [String: Data]] = [:]
    private let lock = NSLock()
    /// Set by a test to make every write fail.
    public var failWrites = false

    public init() {}

    public func all(_ store: StoreName) throws -> [(key: String, value: Data)] {
        lock.lock()
        defer { lock.unlock() }
        return (stores[store] ?? [:]).sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    public func destroy() throws {
        lock.lock()
        defer { lock.unlock() }
        stores = [:]
    }

    public func get(_ store: StoreName, _ key: String) throws -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return stores[store]?[key]
    }

    public func keys(_ store: StoreName) throws -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return (stores[store] ?? [:]).keys.sorted()
    }

    public func write(_ writes: [Write]) throws {
        lock.lock()
        defer { lock.unlock() }
        if failWrites { throw CocoaError(.fileWriteUnknown) }
        for write in writes { stores[write.store, default: [:]][write.key] = write.value }
    }
}

// ── SQLite ──────────────────────────────────────────────────────────────

/// `<folder>/altu-draw.sqlite`. The folder is the account's own
/// (Application Support/Accounts/<user id>), and `destroy` removes all of it.
public final class SqliteDb: LocalDb, @unchecked Sendable {
    public static let fileName = "altu-draw.sqlite"
    /// 1: the six stores of the first release; 2: `shared` (issue #11).
    public static let schemaVersion = 2

    private let folder: URL
    private var queue: DatabaseQueue?
    private let lock = NSLock()

    public init(folder: URL) throws {
        self.folder = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var configuration = Configuration()
        configuration.label = "se.altu.draw.account"
        let queue = try DatabaseQueue(path: folder.appendingPathComponent(SqliteDb.fileName).path, configuration: configuration)
        // The schema is one key → value table per store. Creating each one
        // "if not exists" is the whole migration: a database from an older
        // version gains the tables of stores added since (`shared`, schema 2)
        // and keeps everything it had. `user_version` records the schema.
        try queue.write { db in
            for store in StoreName.allCases {
                try db.execute(sql: "CREATE TABLE IF NOT EXISTS \(store.rawValue) (key TEXT PRIMARY KEY NOT NULL, value BLOB NOT NULL) WITHOUT ROWID")
            }
            let version = try Int.fetchOne(db, sql: "PRAGMA user_version") ?? 0
            if version < SqliteDb.schemaVersion { try db.execute(sql: "PRAGMA user_version = \(SqliteDb.schemaVersion)") }
        }
        self.queue = queue
    }

    private func open() throws -> DatabaseQueue {
        lock.lock()
        defer { lock.unlock() }
        guard let queue else { throw CocoaError(.fileNoSuchFile) }
        return queue
    }

    public func all(_ store: StoreName) throws -> [(key: String, value: Data)] {
        try open().read { db in
            try Row.fetchAll(db, sql: "SELECT key, value FROM \(store.rawValue) ORDER BY key").map { ($0["key"] as String, $0["value"] as Data) }
        }
    }

    public func destroy() throws {
        lock.lock()
        let queue = self.queue
        self.queue = nil
        lock.unlock()
        try? queue?.close()
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
    }

    public func get(_ store: StoreName, _ key: String) throws -> Data? {
        try open().read { db in
            try Data.fetchOne(db, sql: "SELECT value FROM \(store.rawValue) WHERE key = ?", arguments: [key])
        }
    }

    public func keys(_ store: StoreName) throws -> [String] {
        try open().read { db in try String.fetchAll(db, sql: "SELECT key FROM \(store.rawValue) ORDER BY key") }
    }

    public func write(_ writes: [Write]) throws {
        if writes.isEmpty { return }
        try open().write { db in
            for write in writes {
                if let value = write.value {
                    try db.execute(
                        sql: "INSERT INTO \(write.store.rawValue) (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                        arguments: [write.key, value]
                    )
                } else {
                    try db.execute(sql: "DELETE FROM \(write.store.rawValue) WHERE key = ?", arguments: [write.key])
                }
            }
        }
    }
}
