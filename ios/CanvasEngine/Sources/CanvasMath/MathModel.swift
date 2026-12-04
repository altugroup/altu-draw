// SPDX-License-Identifier: AGPL-3.0-or-later

import CryptoKit
import Foundation

/// The on-device math model's files (spec §9.7): pix2text-mfr 1.5, pinned
/// to the revision and SHA-256 that web/math-model.mjs fetches for the web.
///
/// The app does not ship them (≈ 120 MB for a feature not everyone uses).
/// The first conversion downloads them from the app's own web server
/// (`WEB_URL/math/…`, where the web app serves the same files), checks
/// each against its SHA-256 and keeps them in Application Support. A Debug
/// build may instead bundle a `math` folder (web/public/math), used as is.
public enum MathModelFiles {
    public static let revision = "1cef9f0bdcd6a4c63df7de1311fb0894593340cc"
    public static let files: [(name: String, sha256: String, bytes: Int)] = [
        ("encoder_model.onnx", "080a3f660f08bc9ebcacdd96e34be6b6400f8c7e62d7cd0dd8251badc37f610b", 87_510_770),
        ("decoder_model.onnx", "917deb98e91a0453c5f234f58a0f32f9fb037de8527c7eb4ed394daf9e692f2a", 32_026_253),
        ("tokenizer.json", "4ffbeb2143e6a38324bb6111b7a8109530d38a076a8439aa5777535f0a32758a", 113_168),
    ]

    /// Where downloaded files are kept.
    public static func cacheDirectory() throws -> URL {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return support.appendingPathComponent("math-model/\(revision.prefix(12))", isDirectory: true)
    }

    /// A folder that holds every file (by name; a bundled folder is trusted, a cached one was checked when written).
    static func complete(_ directory: URL) -> Bool {
        files.allSatisfy { FileManager.default.fileExists(atPath: directory.appendingPathComponent($0.name).path) }
    }

    /// The folder with the model: `bundled` if complete, else the cache,
    /// downloading what is missing from `server` (the web app's origin).
    /// `progress` gets 0…1 over the bytes downloaded.
    public static func ensure(bundled: URL?, server: URL?, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        if let bundled, complete(bundled) { return bundled }
        let directory = try cacheDirectory()
        if complete(directory) { return directory }
        guard let server else { throw URLError(.unsupportedURL) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let total = Double(files.reduce(0) { $0 + $1.bytes })
        var done = 0.0
        for file in files {
            let target = directory.appendingPathComponent(file.name)
            if FileManager.default.fileExists(atPath: target.path) {
                done += Double(file.bytes)
                continue
            }
            let url = server.appendingPathComponent("math").appendingPathComponent(file.name)
            let start = done
            let data = try await download(url) { received in progress(min(1, (start + Double(received)) / total)) }
            guard SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == file.sha256 else {
                throw CocoaError(.fileReadCorruptFile)
            }
            try data.write(to: target, options: .atomic)
            done += Double(file.bytes)
        }
        progress(1)
        return directory
    }

    /// Download to a file, reporting bytes received; returns the file's data.
    private static func download(_ url: URL, progress: @escaping @Sendable (Int) -> Void) async throws -> Data {
        let watcher = DownloadProgress(progress)
        let (file, response) = try await URLSession.shared.download(from: url, delegate: watcher)
        defer { try? FileManager.default.removeItem(at: file) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try Data(contentsOf: file, options: .mappedIfSafe)
    }
}

private final class DownloadProgress: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let report: @Sendable (Int) -> Void
    init(_ report: @escaping @Sendable (Int) -> Void) { self.report = report }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        report(Int(totalBytesWritten))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}
