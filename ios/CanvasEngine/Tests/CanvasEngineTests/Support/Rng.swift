// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// A small seeded generator (mulberry32) so fuzz runs repeat. The same
/// arithmetic as web/src/test/fixtures/rng.ts: a seed gives the same stream
/// of numbers in both languages.
final class Rng {
    private var state: UInt32

    init(_ seed: UInt32) { state = seed }

    /// Uniform in [0, 1).
    func next() -> Double {
        state = state &+ 0x6d2b_79f5
        var t = state
        t = (t ^ (t >> 15)) &* (t | 1)
        t ^= t &+ ((t ^ (t >> 7)) &* (t | 61))
        return Double(t ^ (t >> 14)) / 4_294_967_296
    }

    /// Uniform in [min, max).
    func range(_ min: Double, _ max: Double) -> Double { min + next() * (max - min) }

    /// Integer in [min, max].
    func int(_ min: Int, _ max: Int) -> Int { min + Int((next() * Double(max - min + 1)).rounded(.down)) }

    func pick<T>(_ list: [T]) -> T { list[int(0, list.count - 1)] }

    /// `bytes` random bytes as lower-case hex.
    func hex(_ bytes: Int) -> String {
        var out = ""
        for _ in 0..<bytes {
            let byte = int(0, 255)
            out += (byte < 16 ? "0" : "") + String(byte, radix: 16)
        }
        return out
    }

    func bytes(_ count: Int) -> [UInt8] { (0..<count).map { _ in UInt8(int(0, 255)) } }

    func shuffled<T>(_ list: [T]) -> [T] {
        var out = list
        var i = out.count - 1
        while i > 0 {
            out.swapAt(i, int(0, i))
            i -= 1
        }
        return out
    }
}
