// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import Foundation

/// A small zip writer for the account export. Entries are written one at a
/// time to a sink, so only one file is held in memory at once. Text entries
/// are deflated; files that are compressed already (pictures) are stored.
/// Zip64 records are written when the archive needs them (more than 65,535
/// entries or 4 GiB).
/// Mirrors web/src/app/_lib/export/zip.ts.

/// Where the archive's bytes go, in order.
public protocol ZipSink: AnyObject {
    func write(_ chunk: [UInt8]) throws
}

/// The archive as a file on disk.
public final class FileZipSink: ZipSink {
    private let handle: FileHandle

    /// Creates (or empties) the file at `url`.
    public init(_ url: URL) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
        }
        handle = try FileHandle(forWritingTo: url)
    }

    public func write(_ chunk: [UInt8]) throws {
        if chunk.isEmpty { return }
        try handle.write(contentsOf: Data(chunk))
    }

    public func close() throws { try handle.close() }
}

public struct ZipError: Error, CustomStringConvertible, Equatable {
    public let description: String
}

private struct Entry {
    var compressed: Int
    var crc: UInt32
    var method: UInt16
    var name: [UInt8]
    var offset: Int
    var size: Int
}

/// MS-DOS date and time of `at` (local time), as zip headers carry them.
func dosTime(_ at: Date, calendar: Calendar = .current) -> (date: UInt16, time: UInt16) {
    let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: at)
    let year = max(1980, parts.year ?? 1980)
    let date = ((year - 1980) << 9) | ((parts.month ?? 1) << 5) | (parts.day ?? 1)
    let time = ((parts.hour ?? 0) << 11) | ((parts.minute ?? 0) << 5) | ((parts.second ?? 0) >> 1)
    return (UInt16(truncatingIfNeeded: date), UInt16(truncatingIfNeeded: time))
}

/// Little-endian fields, appended.
private struct Fields {
    var bytes: [UInt8] = []

    init(_ capacity: Int) { bytes.reserveCapacity(capacity) }

    func u16(_ value: UInt16) -> Fields {
        var next = self
        next.bytes.append(UInt8(value & 0xff))
        next.bytes.append(UInt8(value >> 8))
        return next
    }

    func u16(_ value: Int) -> Fields { u16(UInt16(truncatingIfNeeded: value)) }

    func u32(_ value: UInt32) -> Fields {
        var next = self
        for shift in stride(from: 0, to: 32, by: 8) { next.bytes.append(UInt8((value >> UInt32(shift)) & 0xff)) }
        return next
    }

    func u32(_ value: Int) -> Fields { u32(UInt32(truncatingIfNeeded: value)) }

    func u64(_ value: Int) -> Fields {
        var next = self
        let wide = UInt64(value)
        for shift in stride(from: 0, to: 64, by: 8) { next.bytes.append(UInt8((wide >> UInt64(shift)) & 0xff)) }
        return next
    }

    func raw(_ value: [UInt8]) -> Fields {
        var next = self
        next.bytes.append(contentsOf: value)
        return next
    }
}

private let MAX32 = 0xffff_ffff

/// An actor, so deflating and writing happen off the main thread.
public actor ZipWriter {
    private var entries: [Entry] = []
    private var offset = 0
    private let stamp: (date: UInt16, time: UInt16)
    private let sink: ZipSink

    public init(_ sink: ZipSink, at: Date = Date()) {
        self.sink = sink
        stamp = dosTime(at)
    }

    private func put(_ chunk: [UInt8]) throws {
        try sink.write(chunk)
        offset += chunk.count
    }

    /// Add a text file (UTF-8), deflated when that makes it smaller.
    public func add(_ path: String, _ text: String) throws {
        try add(path, Array(text.utf8), compress: true)
    }

    /// Add a file. `compress` deflates it when that makes it smaller.
    public func add(_ path: String, _ bytes: [UInt8], compress: Bool) throws {
        if bytes.count >= MAX32 { throw ZipError(description: "\(path) is too large for the export") }
        let name = Array(path.utf8)
        var body = bytes
        var method: UInt16 = 0
        if compress && !bytes.isEmpty, let packed = deflateRaw(bytes), packed.count < bytes.count {
            body = packed
            method = 8
        }
        let entry = Entry(compressed: body.count, crc: crc32(bytes), method: method, name: name, offset: offset, size: bytes.count)
        let header = Fields(30 + name.count)
            .u32(0x0403_4b50)
            .u16(20)
            .u16(0x0800) // names are UTF-8
            .u16(method)
            .u16(stamp.time)
            .u16(stamp.date)
            .u32(entry.crc)
            .u32(entry.compressed)
            .u32(entry.size)
            .u16(name.count)
            .u16(0)
            .raw(name)
        try put(header.bytes)
        try put(body)
        entries.append(entry)
    }

    /// Write the directory. Nothing can be added afterwards.
    public func finish() throws {
        let start = offset
        for entry in entries {
            let far = entry.offset >= MAX32
            let extra = far ? Fields(12).u16(1).u16(8).u64(entry.offset).bytes : []
            let record = Fields(46 + entry.name.count + extra.count)
                .u32(0x0201_4b50)
                .u16(far ? 45 : 20)
                .u16(far ? 45 : 20)
                .u16(0x0800)
                .u16(entry.method)
                .u16(stamp.time)
                .u16(stamp.date)
                .u32(entry.crc)
                .u32(entry.compressed)
                .u32(entry.size)
                .u16(entry.name.count)
                .u16(extra.count)
                .u16(0)
                .u16(0)
                .u16(0)
                .u32(0)
                .u32(far ? MAX32 : entry.offset)
                .raw(entry.name)
                .raw(extra)
            try put(record.bytes)
        }
        let size = offset - start
        let count = entries.count
        let zip64 = count >= 0xffff || start >= MAX32 || size >= MAX32
        if zip64 {
            let end = offset
            try put(
                Fields(56).u32(0x0606_4b50).u64(44).u16(45).u16(45).u32(0).u32(0).u64(count).u64(count).u64(size).u64(start).bytes
            )
            try put(Fields(20).u32(0x0706_4b50).u32(0).u64(end).u32(1).bytes)
        }
        try put(
            Fields(22)
                .u32(0x0605_4b50)
                .u16(0)
                .u16(0)
                .u16(min(count, 0xffff))
                .u16(min(count, 0xffff))
                .u32(min(size, MAX32))
                .u32(min(start, MAX32))
                .u16(0).bytes
        )
    }
}

/// What JavaScript's `\s` matches (and `trim` removes).
private func isJsSpace(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.value {
    case 0x09...0x0d, 0x20, 0xa0, 0x1680, 0x2000...0x200a, 0x2028, 0x2029, 0x202f, 0x205f, 0x3000, 0xfeff: return true
    default: return false
    }
}

/// A safe file or folder name from a canvas or folder name.
public func safeName(_ name: String, _ fallback: String) -> String {
    // Control characters and what a file name may not hold become spaces; runs of white space become one space.
    var scalars: [Unicode.Scalar] = []
    for scalar in name.precomposedStringWithCanonicalMapping.unicodeScalars {
        let unsafe = scalar.value < 0x20 || scalar.value == 0x7f || "<>:\"/\\|?*".unicodeScalars.contains(scalar)
        if unsafe || isJsSpace(scalar) {
            if scalars.last != " " { scalars.append(" ") }
        } else {
            scalars.append(scalar)
        }
    }
    // trim()
    if scalars.first == " " { scalars.removeFirst() }
    if scalars.last == " " { scalars.removeLast() }
    // Leading dots, then trailing dots and spaces.
    while scalars.first == "." { scalars.removeFirst() }
    while scalars.last == "." || scalars.last == " " { scalars.removeLast() }
    var view = String.UnicodeScalarView()
    view.append(contentsOf: scalars)
    // slice(0, 80) counts UTF-16 code units, as JavaScript does.
    let cleaned = String(decoding: Array(String(view).utf16.prefix(80)), as: UTF16.self)
    return cleaned.isEmpty ? fallback : cleaned
}

/// Hands out paths that are unique in the archive, ignoring case.
public struct PathNames {
    private var taken: Set<String> = []

    public init() {}

    /// `dir/base` (plus " (2)", " (3)" … when taken); `exts` are reserved together.
    public mutating func take(_ dir: String, _ base: String, _ exts: [String] = [""]) -> String {
        var n = 1
        while true {
            let stem = "\(dir)\(n == 1 ? base : "\(base) (\(n))")"
            let keys = exts.map { "\(stem)\($0)".lowercased() }
            if keys.contains(where: taken.contains) {
                n += 1
                continue
            }
            taken.formUnion(keys)
            return stem
        }
    }
}
