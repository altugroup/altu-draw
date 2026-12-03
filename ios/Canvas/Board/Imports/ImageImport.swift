// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasRender
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A file to import: its name, its media type and its bytes.
struct ImportFile {
    let name: String
    /// "image/png", "application/pdf", … ("" when unknown).
    let type: String
    let data: Data
}

/// Picture files on the iPad (spec §10.2), the twin of
/// web/src/app/_lib/board/imports/images.ts with ImageIO in place of an
/// image element and a canvas. Every stored picture is a JPEG, or a PNG when
/// it has transparency, at most 1600 px on its longest edge: a small JPEG
/// (or transparent PNG) is kept as it is; everything else is decoded and
/// re-encoded. The bytes go to the file store; the board gets a reference.
enum ImageImport {
    /// An RGBA bitmap `width` × `height` with `draw` painted into it.
    static func bitmap(_ width: Int, _ height: Int, _ draw: (CGContext) -> Void) -> CGContext? {
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        draw(context)
        return context
    }

    /// Whether any pixel of the bitmap is not fully opaque.
    static func hasTransparency(_ context: CGContext) -> Bool {
        guard let data = context.data else { return false }
        let bytes = data.bindMemory(to: UInt8.self, capacity: context.bytesPerRow * context.height)
        for y in 0..<context.height {
            var index = y * context.bytesPerRow + 3
            for _ in 0..<context.width {
                if bytes[index] < 255 { return true }
                index += 4
            }
        }
        return false
    }

    static func encode(_ image: CGImage, _ format: ImageFormat) -> Data? {
        let data = NSMutableData()
        let type = (format == .png ? UTType.png : UTType.jpeg).identifier as CFString
        guard let destination = CGImageDestinationCreateWithData(data, type, 1, nil) else { return nil }
        let options: [CFString: Any] = format == .png ? [:] : [kCGImageDestinationLossyCompressionQuality: JPEG_QUALITY]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// Encode a bitmap as the stored format and hand it to the file store.
    static func store(_ image: CGImage, _ format: ImageFormat, files: FileStore, images: ImageStore) throws -> FileRef {
        guard let data = encode(image, format) else { throw ImportError("could not encode the picture") }
        let file = try files.put(data, format: format, width: image.width, height: image.height)
        images.set(image, for: file.hash)
        return file
    }

    static func importImage(_ file: ImportFile, files: FileStore, images: ImageStore) throws -> ImportedPage {
        let failed = ImportError(ImportMessages.notDecodable(file.name))
        guard let source = CGImageSourceCreateWithData(file.data as CFData, nil), CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              var width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              var height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue, width > 0, height > 0
        else { throw failed }
        // The size as the picture is shown: a camera's sideways photo is turned.
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        if orientation >= 5 { swap(&width, &height) }
        let size = fitWithin(Double(width), Double(height), REENCODE_MAX_EDGE)
        let pixelWidth = max(1, Int(size.width))
        let pixelHeight = max(1, Int(size.height))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height),
        ]
        guard let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let canvas = bitmap(pixelWidth, pixelHeight, { context in
                  context.interpolationQuality = .high
                  context.draw(decoded, in: CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
              })
        else { throw failed }
        // A JPEG has no alpha channel; anything else is looked at.
        let transparent = file.type != "image/jpeg" && hasTransparency(canvas)
        if orientation == 1, keepsOriginal(file.type, Double(file.data.count), Double(width), Double(height), transparent) {
            let format: ImageFormat = file.type == "image/png" ? .png : .jpeg
            let ref = try files.put(file.data, format: format, width: width, height: height)
            if let image = canvas.makeImage(), pixelWidth == width, pixelHeight == height { images.set(image, for: ref.hash) } else { _ = images.add(file.data, for: ref.hash) }
            return ImportedPage(file: ref, height: Double(height), width: Double(width))
        }
        let format = storedFormat(transparent)
        var result = canvas
        if format == .jpeg {
            // On white, as PDF pages are: JPEG has no transparency to keep.
            guard let image = canvas.makeImage(), let flat = bitmap(pixelWidth, pixelHeight, { context in
                context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
                context.draw(image, in: CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
            }) else { throw failed }
            result = flat
        }
        guard let image = result.makeImage() else { throw failed }
        return ImportedPage(file: try store(image, format, files: files, images: images), height: Double(pixelHeight), width: Double(pixelWidth))
    }
}
