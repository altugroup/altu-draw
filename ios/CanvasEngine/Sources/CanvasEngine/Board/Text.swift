// SPDX-License-Identifier: AGPL-3.0-or-later

/// Text box rules (spec §9.6). Mirrors web/src/app/_lib/board/text.ts.

public let NEW_BOX_PX = (height: 80.0, width: 260.0)
public let MIN_BOX_PX = (height: 44.0, width: 130.0)
public let TEXT_PADDING = (x: 10.0, y: 6.0)
public let TEXT_LINE_HEIGHT = 1.25

/// The font size, in screen px, that goes with a brush size.
public func fontSizePx(_ size: Double) -> Double { jsMax(18, 4 * size) }

/// A new, empty box with its top-left at `at`: 260 × 80 screen px and the
/// brush's font size, all in board units at this zoom.
public func newTextBox(_ at: Point, _ color: String, _ size: Double, _ zoom: Double, createId: IdSource = createItemId) -> TextBox {
    TextBox(
        color: color, fontSize: fontSizePx(size) / zoom, height: NEW_BOX_PX.height / zoom, id: createId(), text: "",
        width: NEW_BOX_PX.width / zoom, x: at.x, y: at.y
    )
}

/// The code points `String.prototype.trim` removes: WhiteSpace and
/// LineTerminator of ECMAScript.
private func isJsWhitespace(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.value {
    case 0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x20, 0xa0, 0x1680, 0x2000...0x200a, 0x2028, 0x2029, 0x202f, 0x205f, 0x3000, 0xfeff:
        return true
    default:
        return false
    }
}

/// Blank = empty after trimming JavaScript whitespace.
public func isBlankText(_ box: TextBox) -> Bool { isBlankText(box.text) }

public func isBlankText(_ text: String) -> Bool { text.unicodeScalars.allSatisfy(isJsWhitespace) }

public enum Corner: String, Equatable, Sendable, CaseIterable {
    case nw, ne, se, sw
}

/// The box after dragging `corner` by (dx, dy) from `start`: never smaller
/// than the minimum, the opposite corner stays put.
public func resizeBox(_ start: TextBox, _ corner: Corner, _ dx: Double, _ dy: Double, _ minWidth: Double, _ minHeight: Double) -> TextBox {
    let west = corner == .nw || corner == .sw
    let north = corner == .nw || corner == .ne
    let width = jsMax(minWidth, start.width + (west ? -dx : dx))
    let height = jsMax(minHeight, start.height + (north ? -dy : dy))
    var next = start
    next.height = height
    next.width = width
    next.x = west ? start.x + start.width - width : start.x
    next.y = north ? start.y + start.height - height : start.y
    return next
}

// ── LaTeX segments ─────────────────────────────────────────────────────

public enum TextSegment: Equatable, Sendable {
    case text(String)
    case math(display: Bool, tex: String)
}

private let DELIMITERS: [(close: [UInt16], display: Bool, open: [UInt16])] = [
    (Array("$$".utf16), true, Array("$$".utf16)),
    (Array("\\)".utf16), false, Array("\\(".utf16)),
    (Array("$".utf16), false, Array("$".utf16)),
    (Array("\\]".utf16), true, Array("\\[".utf16)),
]

private let BACKSLASH: UInt16 = 0x5c

private func escaped(_ source: [UInt16], _ index: Int) -> Bool {
    var count = 0
    var i = index - 1
    while i >= 0 && source[i] == BACKSLASH {
        count += 1
        i -= 1
    }
    return count % 2 == 1
}

private func startsWith(_ source: [UInt16], _ token: [UInt16], _ at: Int) -> Bool {
    at + token.count <= source.count && !token.indices.contains { source[at + $0] != token[$0] }
}

private func indexOf(_ source: [UInt16], _ token: [UInt16], _ from: Int) -> Int {
    var index = max(0, from)
    while index + token.count <= source.count {
        if startsWith(source, token, index) { return index }
        index += 1
    }
    return -1
}

private func findUnescaped(_ source: [UInt16], _ token: [UInt16], _ from: Int) -> Int {
    var index = indexOf(source, token, from)
    while index >= 0 && escaped(source, index) { index = indexOf(source, token, index + 1) }
    return index
}

/// Split a text into plain and LaTeX parts: `$…$` and `\(…\)` inline,
/// `$$…$$` and `\[…\]` display. An unclosed delimiter is plain text.
/// Indexing is by UTF-16 code unit, as in JavaScript.
public func splitLatex(_ sourceText: String) -> [TextSegment] {
    let source = Array(sourceText.utf16)
    var segments: [TextSegment] = []
    var plain: [UInt16] = []
    var index = 0
    func text(_ units: ArraySlice<UInt16>) -> String { String(decoding: units, as: UTF16.self) }
    func flush() {
        if !plain.isEmpty { segments.append(.text(text(plain[...]))) }
        plain = []
    }
    while index < source.count {
        guard let match = DELIMITERS.first(where: { startsWith(source, $0.open, index) && !escaped(source, index) }) else {
            plain.append(source[index])
            index += 1
            continue
        }
        let start = index + match.open.count
        let end = findUnescaped(source, match.close, start)
        if end < 0 {
            plain.append(contentsOf: source[index...])
            break
        }
        flush()
        segments.append(.math(display: match.display, tex: text(source[start..<end])))
        index = end + match.close.count
    }
    flush()
    return segments
}

public func hasLatex(_ source: String) -> Bool {
    splitLatex(source).contains { if case .math = $0 { return true } else { return false } }
}
