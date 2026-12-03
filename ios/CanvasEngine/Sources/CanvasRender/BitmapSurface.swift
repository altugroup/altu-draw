// SPDX-License-Identifier: AGPL-3.0-or-later

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A bitmap the draw lists are executed on: 8-bit premultiplied RGBA, sRGB,
/// the same pixel format as a web canvas. Sizes are device pixels.
public final class BitmapSurface {
    public let width: Int
    public let height: Int
    public let context: CGContext

    public init?(width: Int, height: Int) {
        guard width > 0, height > 0,
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CSSColor.sRGB,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
              )
        else { return nil }
        self.width = width
        self.height = height
        self.context = context
    }

    public func makeImage() -> CGImage? { context.makeImage() }

    /// The pixels as straight (not premultiplied) RGBA, top row first — the
    /// form a PNG holds and the golden comparison reads.
    public func rgba() -> [UInt8] {
        guard let data = context.data else { return [] }
        let count = width * height * 4
        var out = [UInt8](UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: count))
        var index = 0
        while index < count {
            let alpha = Int(out[index + 3])
            if alpha != 255 && alpha != 0 {
                out[index] = UInt8(min(255, (Int(out[index]) * 255 + alpha / 2) / alpha))
                out[index + 1] = UInt8(min(255, (Int(out[index + 1]) * 255 + alpha / 2) / alpha))
                out[index + 2] = UInt8(min(255, (Int(out[index + 2]) * 255 + alpha / 2) / alpha))
            }
            index += 4
        }
        return out
    }
}

public func pngData(_ image: CGImage) -> Data? {
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(destination, image, nil)
    return CGImageDestinationFinalize(destination) ? data as Data : nil
}

/// Straight RGBA pixels (top row first) as a PNG.
public func pngData(rgba: [UInt8], width: Int, height: Int) -> Data? {
    guard rgba.count == width * height * 4, let provider = CGDataProvider(data: Data(rgba) as CFData),
          let image = CGImage(
              width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CSSColor.sRGB,
              bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
              provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
          )
    else { return nil }
    return pngData(image)
}

/// An image file's pixels as straight RGBA in sRGB, top row first.
public func decodeRGBA(_ data: Data) -> (pixels: [UInt8], width: Int, height: Int)? {
    guard let image = decodeImage(data), let surface = BitmapSurface(width: image.width, height: image.height) else { return nil }
    surface.context.setBlendMode(.copy)
    surface.context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return (surface.rgba(), image.width, image.height)
}
