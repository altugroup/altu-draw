// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import Foundation

/// The account's image files (docs/PLAN.md §4, §5 "Image files").
/// Mirrors web/src/app/_lib/store/files.ts.
///
/// A file is named by the SHA-256 of its bytes and never changes, so the
/// device keeps every file it has seen in the account's database
/// (`files`: hash → bytes) and downloads each one at most once. On the server
/// it is `files/{user id}/{hash}.jpg|png` in Storage.
public struct CachedFile: Codable, Sendable {
    public var bytes: Data
    public var ext: String
    /// Known to be in Storage (uploaded from here, or downloaded).
    public var uploaded: Bool
}

/// supabase/migrations: unused_board_files skips files newer than this.
public let FILE_GRACE_MS = 60.0 * 60 * 1000

func mimeOf(_ ext: String) -> String { ext == "png" ? "image/png" : "image/jpeg" }

/// Safe to call from any thread: importing a picture and decoding one both
/// happen off the main thread.
public final class AccountFiles: @unchecked Sendable {
    private let userId: String
    private let db: LocalDb
    private let remote: Remote

    public init(userId: String, db: LocalDb, remote: Remote) {
        self.userId = userId
        self.db = db
        self.remote = remote
    }

    public func pathOf(_ hash: String, _ ext: String) -> String { "\(userId)/\(hash).\(ext)" }

    private func cachedFile(_ hash: String) -> CachedFile? {
        decodeValue(CachedFile.self, try? db.get(.files, hash))
    }

    /// Keep a processed picture on the device and name it by its hash. It is
    /// uploaded when a board that shows it is saved (`ensureRemote`, through
    /// the outbox), so this works offline. Every upload starts here.
    public func put(_ bytes: Data, format: ImageFormat, width: Int, height: Int) throws -> FileRef {
        let hash = sha256Hex(bytes)
        if (try db.get(.files, hash)) == nil {
            try db.write([.put(.files, hash, CachedFile(bytes: bytes, ext: format.fileExtension, uploaded: false))])
        }
        return FileRef(format: format, hash: hash, height: height, width: width)
    }

    /// The file's bytes when this device has them.
    public func cached(_ hash: String) -> Data? { cachedFile(hash)?.bytes }

    /// The file's bytes: from the device, else from the server (and then kept).
    public func load(_ file: FileRef) async -> Data? {
        if let cached = cachedFile(file.hash) { return cached.bytes }
        let ext = file.format.fileExtension
        guard let bytes = try? await remote.downloadFile(pathOf(file.hash, ext)) else { return nil }
        try? db.write([.put(.files, file.hash, CachedFile(bytes: bytes, ext: ext, uploaded: true))])
        return bytes
    }

    /// The file's bytes (for the account export): from the device, else from the server.
    public func bytes(_ hash: String, _ ext: String) async throws -> Data? {
        if let cached = cachedFile(hash) { return cached.bytes }
        return try await remote.downloadFile(pathOf(hash, ext))
    }

    /// Outbox step for an image that was put on a board: the file is in
    /// Storage and the board has its `board_files` row. Also repairs "undo
    /// after cleanup": a file this device still has but the server deleted
    /// (the board was compacted while the image was gone) is uploaded again.
    public func ensureRemote(_ boardId: String, _ hash: String, _ ext: String) async throws {
        let cached = cachedFile(hash)
        let path = pathOf(hash, ext)
        if var cached {
            var there = false
            if cached.uploaded { there = try await remote.fileExists(path) }
            if !there {
                try await remote.uploadFile(path, cached.bytes, mimeOf(ext))
                cached.uploaded = true
                try? db.write([.put(.files, hash, cached)])
            }
        }
        try await remote.recordBoardFile(boardId, hash, ext, cached?.bytes.count ?? 0)
    }

    /// After a compaction: delete from Storage the board's files that nothing
    /// shows any more (`keep` = the hashes the board still shows), then drop
    /// the board's rows for what it no longer shows.
    public func cleanupBoard(_ boardId: String, _ keep: [String]) async throws {
        let unused = try await remote.unusedBoardFiles(boardId, keep)
        try await remote.removeFiles(unused.map(\.path))
        // The server never lists a file recorded in the last hour (the patch
        // that shows it may still be on its way); leave those rows alone too.
        try await remote.forgetBoardFiles(boardId, keep, isoString(nowMs() - FILE_GRACE_MS))
    }
}
