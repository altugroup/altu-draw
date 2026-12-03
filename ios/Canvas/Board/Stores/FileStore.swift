// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import Foundation

/// Where a board's picture files come from and go to (docs/PLAN.md §4, §5
/// "Image files"). A file is named by the SHA-256 of its bytes and never
/// changes. Called off the main thread by the importer and the decoder.
protocol FileStore: AnyObject {
    /// Keep a processed picture and name it by its hash. Every upload
    /// starts here.
    func put(_ bytes: Data, format: ImageFormat, width: Int, height: Int) throws -> FileRef
    /// The file's bytes, or nil when this device does not have it.
    func bytes(_ file: FileRef) -> Data?
    /// The file's bytes from the device, else from the server (and then kept
    /// on the device); nil when neither has it.
    func load(_ file: FileRef) async -> Data?
}

/// The account's files: the device's copy in the account's database, the
/// rest in Supabase Storage (`AccountFiles`, the web's store/files.ts). A
/// picture is uploaded through the outbox when a board that shows it is saved.
final class AccountFileStore: FileStore {
    private let files: AccountFiles

    init(_ files: AccountFiles) {
        self.files = files
    }

    func put(_ bytes: Data, format: ImageFormat, width: Int, height: Int) throws -> FileRef {
        try files.put(bytes, format: format, width: width, height: height)
    }

    func bytes(_ file: FileRef) -> Data? { files.cached(file.hash) }
    func load(_ file: FileRef) async -> Data? { await files.load(file) }
}

/// Application Support/Files/{hash}.jpg|png: the pictures of the Debug
/// builds' scratch and sample boards, which belong to no account and are
/// never uploaded.
final class DeviceFileStore: FileStore {
    static let shared = DeviceFileStore()

    private let folder: URL
    private let lock = NSLock()

    init(folder: URL? = nil) {
        self.folder = folder ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Files", isDirectory: true)
    }

    private func url(_ file: FileRef) -> URL { folder.appendingPathComponent(file.fileName) }

    func put(_ bytes: Data, format: ImageFormat, width: Int, height: Int) throws -> FileRef {
        let file = FileRef(format: format, hash: CanvasStore.sha256Hex(bytes), height: height, width: width)
        lock.lock()
        defer { lock.unlock() }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: url(file).path) { try bytes.write(to: url(file), options: .atomic) }
        return file
    }

    func bytes(_ file: FileRef) -> Data? {
        try? Data(contentsOf: url(file))
    }

    func load(_ file: FileRef) async -> Data? { bytes(file) }

    /// Remove every stored file (tests).
    func removeAll() {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: folder)
    }
}
