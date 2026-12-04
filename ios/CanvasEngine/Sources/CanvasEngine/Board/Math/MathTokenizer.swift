// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Turning the math model's token ids back into LaTeX: a byte-level BPE
/// decode (join the token strings, map each character back to its byte,
/// read the bytes as UTF-8). Mirrors web/src/app/_lib/board/math/tokenizer.ts.
public struct MathTokenizer: Sendable {
    private var tokens: [Int: String] = [:]
    private var special = Set<Int>()
    private let bytes: [Character: UInt8]

    /// From tokenizer.json (`model.vocab` and `added_tokens`).
    public init(json: Data) throws {
        guard let root = try JSONSerialization.jsonObject(with: json) as? [String: Any],
              let model = root["model"] as? [String: Any], let vocab = model["vocab"] as? [String: Int]
        else { throw CocoaError(.coderReadCorrupt) }
        var added: [(String, Int, Bool)] = []
        for item in root["added_tokens"] as? [[String: Any]] ?? [] {
            if let content = item["content"] as? String, let id = item["id"] as? Int {
                added.append((content, id, item["special"] as? Bool ?? false))
            }
        }
        self.init(vocab: vocab, added: added)
    }

    public init(vocab: [String: Int], added: [(content: String, id: Int, special: Bool)] = []) {
        for (token, id) in vocab { tokens[id] = token }
        for token in added {
            tokens[token.id] = token.content
            if token.special { special.insert(token.id) }
        }
        bytes = byteDecoder()
    }

    /// LaTeX for the ids, special tokens dropped, tidied.
    public func decode(_ ids: [Int]) -> String {
        var out: [UInt8] = []
        for id in ids where !special.contains(id) {
            guard let token = tokens[id] else { continue }
            for char in token { if let byte = bytes[char] { out.append(byte) } }
        }
        return tidyLatex(String(decoding: out, as: UTF8.self))
    }
}

/// GPT-2's byte ↔ printable-character table, reversed: character → byte.
private func byteDecoder() -> [Character: UInt8] {
    var printable: [Int] = Array(33...126) + Array(161...172) + Array(174...255)
    var chars = printable
    var extra = 0
    for b in 0..<256 where !printable.contains(b) {
        printable.append(b)
        chars.append(256 + extra)
        extra += 1
    }
    var table: [Character: UInt8] = [:]
    for (index, byte) in printable.enumerated() {
        table[Character(UnicodeScalar(chars[index])!)] = UInt8(byte)
    }
    return table
}

/// Drop the model's spaces between tokens, keeping one only between a
/// control word and a letter that follows it (`\alpha x`).
public func tidyLatex(_ source: String) -> String {
    var out = ""
    for piece in source.split(whereSeparator: { $0.isWhitespace }) {
        if endsWithControlWord(out), let first = piece.unicodeScalars.first, isAsciiLetter(first) { out += " " }
        out += piece
    }
    return out
}

private func isAsciiLetter(_ scalar: UnicodeScalar) -> Bool {
    (scalar.value >= 65 && scalar.value <= 90) || (scalar.value >= 97 && scalar.value <= 122)
}

/// Whether the text ends with `\` followed by one or more ASCII letters.
private func endsWithControlWord(_ text: String) -> Bool {
    var sawLetter = false
    for scalar in text.unicodeScalars.reversed() {
        if isAsciiLetter(scalar) {
            sawLetter = true
            continue
        }
        return scalar == "\\" && sawLetter
    }
    return false
}
