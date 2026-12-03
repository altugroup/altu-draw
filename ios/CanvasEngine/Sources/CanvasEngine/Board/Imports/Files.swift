// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Import sources (spec §10.1): which files the board takes, and the
/// messages shown for problems. Pure.
/// Mirrors web/src/app/_lib/board/imports/files.ts.

public enum FileKind: String, Equatable, Sendable, CaseIterable {
    case image
    case pdf
    case other
}

/// `/\.pdf$/i`: the name ends in ".pdf", in any letter case (ASCII only, as
/// the regular expression compares).
private func endsInPdf(_ name: String) -> Bool {
    let suffix = Array(".pdf".utf16)
    let tail = name.utf16.suffix(suffix.count)
    guard tail.count == suffix.count else { return false }
    return zip(tail, suffix).allSatisfy { unit, wanted in
        let lower = unit >= 0x41 && unit <= 0x5a ? unit + 0x20 : unit
        return lower == wanted
    }
}

/// `name` is the file name, `type` its MIME type ("" when unknown).
public func fileKind(name: String, type: String) -> FileKind {
    if type == "application/pdf" || endsInPdf(name) { return .pdf }
    if type.utf16.starts(with: "image/".utf16) { return .image }
    return .other
}

/// One rendered page or picture, ready to become an image box.
public struct ImportedPage: Equatable, Sendable {
    public var file: FileRef
    public var height: Double
    public var width: Double

    public init(file: FileRef, height: Double, width: Double) {
        self.file = file
        self.height = height
        self.width = width
    }
}

/// A problem that stops one file (shown as the error card).
public struct ImportError: Error, Equatable, Sendable, LocalizedError {
    public var message: String

    public init(_ message: String) {
        self.message = message
    }

    public init(message: String) {
        self.message = message
    }

    public var errorDescription: String? { message }
}

/// The notice texts of spec §19 (`messages` on the web). "…" is U+2026.
public enum ImportMessages {
    public static func adding(_ name: String) -> String { "Adding \(name)\u{2026}" }
    public static func addingPage(_ index: Int, _ count: Int) -> String { "Adding page \(index) of \(count)\u{2026}" }
    public static func noPages(_ name: String) -> String { "\(name) had no pages to add." }
    public static func notDecodable(_ name: String) -> String { "\(name) is not an image this browser can open" }
    public static func pageLimit(_ limit: Int, _ total: Int) -> String { "Only the first \(limit) of \(total) pages were added." }
    public static func reading(_ name: String) -> String { "Reading \(name)\u{2026}" }
    public static func rendering(_ done: Int, _ count: Int) -> String { "Rendering pages \(done)/\(count)\u{2026}" }
    public static func unsupported(_ name: String) -> String { "\(name) is not an image or a PDF. Export it to PDF to add it." }
}

/// The image types that may be kept exactly as they are (the stored formats).
public let PASSTHROUGH_TYPES: Set<String> = ["image/jpeg", "image/png"]
public let PASSTHROUGH_MAX_BYTES: Double = 1.5 * 1024 * 1024
/// No stored picture is larger than this on its longest edge (PLAN §4).
public let PASSTHROUGH_MAX_EDGE: Double = 1600
public let REENCODE_MAX_EDGE: Double = 1600
public let PDF_PAGE_LIMIT = 80
public let PDF_RENDER_EDGE: Double = 1600
public let PDF_MAX_UPSCALE: Double = 4
public let JPEG_QUALITY: Double = 0.85

/// Whether an image file may be stored unchanged (spec §10.2): a small JPEG,
/// or a small PNG that really has transparent pixels. Everything else is
/// drawn at ≤ 1600 px and re-encoded.
public func keepsOriginal(_ type: String, _ bytes: Double, _ width: Double, _ height: Double, _ transparent: Bool = true) -> Bool {
    PASSTHROUGH_TYPES.contains(type) &&
        bytes <= PASSTHROUGH_MAX_BYTES &&
        jsMax(width, height) <= PASSTHROUGH_MAX_EDGE &&
        (type != "image/png" || transparent)
}

/// The stored format of a picture: PNG only when it has transparency.
public func storedFormat(_ transparent: Bool) -> ImageFormat { transparent ? .png : .jpeg }

/// Size for drawing with the longest edge at most `maxEdge`, never enlarged.
/// Whole numbers, at least 1 (`Math.round`: half up).
public func fitWithin(_ width: Double, _ height: Double, _ maxEdge: Double) -> PageSize {
    let scale = jsMin(1, maxEdge / jsMax(width, height))
    return PageSize(height: jsMax(1, jsRound(height * scale)), width: jsMax(1, jsRound(width * scale)))
}

/// PDF render scale: longest edge at 1600 px, enlarged at most 4×.
public func pdfScale(_ width: Double, _ height: Double) -> Double {
    jsMin(PDF_MAX_UPSCALE, PDF_RENDER_EDGE / jsMax(width, height))
}
