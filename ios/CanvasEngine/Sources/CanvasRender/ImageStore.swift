// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CoreGraphics
import Foundation
import ImageIO

/// The decoded pictures a board draws, by the file's content hash
/// (`BoardImage.file.hash`). The engine asks `isReady`; the Core Graphics
/// backend asks `image`. Phase 6 fills it from the file cache and the
/// network; until then callers add pictures themselves.
///
/// Safe to use from several threads: the view renders off the main thread
/// while pictures arrive on it.
public final class ImageStore: @unchecked Sendable {
    private var images: [String: CGImage] = [:]
    private let lock = NSLock()

    public init() {}

    public func isReady(_ key: String) -> Bool { image(key) != nil }

    public func image(_ key: String) -> CGImage? {
        lock.lock()
        defer { lock.unlock() }
        return images[key]
    }

    public func set(_ image: CGImage, for key: String) {
        lock.lock()
        images[key] = image
        lock.unlock()
    }

    /// Decode JPEG or PNG bytes (ImageIO). The picture is drawn as stored:
    /// no EXIF rotation, as the web app's files are already upright.
    @discardableResult
    public func add(_ data: Data, for key: String) -> Bool {
        guard let image = decodeImage(data) else { return false }
        set(image, for: key)
        return true
    }

    /// Add a picture from a `data:image/…;base64,` URL.
    @discardableResult
    public func add(dataURL: String, for key: String) -> Bool {
        guard dataURL.hasPrefix("data:"), let comma = dataURL.firstIndex(of: ","),
              let data = Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...]), options: .ignoreUnknownCharacters)
        else { return false }
        return add(data, for: key)
    }

    /// Load every picture of `images` that is not there yet from `folder`,
    /// where files are named `<hash>.<jpg|png>` (the layout of fixtures/files
    /// and of the app's file cache). Returns the hashes that could not be
    /// loaded.
    @discardableResult
    public func load(_ images: [BoardImage], from folder: URL) -> [String] {
        var missing: [String] = []
        for item in images {
            let hash = item.file.hash
            if isReady(hash) { continue }
            if let data = try? Data(contentsOf: folder.appendingPathComponent(item.file.fileName)), add(data, for: hash) { continue }
            if !missing.contains(hash) { missing.append(hash) }
        }
        return missing
    }
}

public func decodeImage(_ data: Data) -> CGImage? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    // A file that says it is turned (EXIF orientation) is shown upright,
    // as a browser shows it.
    let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
    let orientation = (properties?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
    if orientation != 1, let width = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
       let height = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height),
        ]
        if let upright = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) { return upright }
    }
    return CGImageSourceCreateImageAtIndex(source, 0, nil)
}
