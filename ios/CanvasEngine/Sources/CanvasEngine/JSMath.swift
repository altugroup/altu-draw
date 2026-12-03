// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// The few places where JavaScript's arithmetic differs from Swift's
/// defaults, written once so the port gives the same numbers and strings
/// (fixtures/logic/README.md "Numbers and tolerance").

/// `Math.round`: to the nearest integer, ties towards +∞ (−2.5 → −2,
/// 2.5 → 3). Swift's `.rounded()` rounds ties away from zero.
@inline(__always)
public func jsRound(_ x: Double) -> Double {
    if !x.isFinite { return x }
    let floor = x.rounded(.down)
    return x - floor >= 0.5 ? floor + 1 : floor
}

/// `Number.prototype.toFixed(digits)` for a finite number: the exact decimal
/// value rounded half **up** in magnitude. `String(format:)` rounds an exact
/// tie to even instead, so ties are corrected here.
public func jsToFixed(_ x: Double, _ digits: Int) -> String {
    if !x.isFinite { return x.isNaN ? "NaN" : (x < 0 ? "-Infinity" : "Infinity") }
    let rounded = String(format: "%.\(digits)f", x)
    // A tie has a terminating expansion: digits, then exactly "5", then zeros.
    let exact = Array(String(format: "%.\(digits + 40)f", abs(x)).utf8)
    guard let dot = exact.firstIndex(of: UInt8(ascii: ".")) else { return rounded }
    let tail = exact[(dot + 1 + digits)...]
    guard tail.first == UInt8(ascii: "5"), tail.dropFirst().allSatisfy({ $0 == UInt8(ascii: "0") }) else { return rounded }
    // Half up in magnitude: bump the last kept digit of |x|.
    let kept = String(decoding: exact[..<(dot + 1 + digits)], as: UTF8.self)
    var digitsOnly = Array(kept.utf8.filter { $0 != UInt8(ascii: ".") })
    var i = digitsOnly.count - 1
    var carry = true
    while carry && i >= 0 {
        if digitsOnly[i] == UInt8(ascii: "9") {
            digitsOnly[i] = UInt8(ascii: "0")
            i -= 1
        } else {
            digitsOnly[i] += 1
            carry = false
        }
    }
    if carry { digitsOnly.insert(UInt8(ascii: "1"), at: 0) }
    var out = String(decoding: digitsOnly, as: UTF8.self)
    if digits > 0 {
        let split = out.index(out.endIndex, offsetBy: -digits)
        out = out[..<split] + "." + out[split...]
        if out.hasPrefix(".") { out = "0" + out }
    }
    return (x < 0 ? "-" : "") + out
}

/// A stable sort (JavaScript's `Array.prototype.sort` is stable; Swift's
/// `sorted` does not promise to be).
extension Array {
    func stableSorted(by areInIncreasingOrder: (Element, Element) -> Bool) -> [Element] {
        enumerated().sorted { a, b in
            if areInIncreasingOrder(a.element, b.element) { return true }
            if areInIncreasingOrder(b.element, a.element) { return false }
            return a.offset < b.offset
        }.map(\.element)
    }
}

/// A number as JavaScript prints it (`String(x)`): the shortest decimal that
/// round-trips, without a trailing ".0", exponents as `1e-7` / `1e+21`.
public func jsNumberString(_ value: Double) -> String {
    if value.isNaN { return "NaN" }
    if value.isInfinite { return value < 0 ? "-Infinity" : "Infinity" }
    if value == 0 { return "0" }
    // Swift's description is also the shortest round-trip form; only the
    // layout differs.
    var digits = "\(abs(value))"
    var exponent = 0
    if let e = digits.firstIndex(where: { $0 == "e" || $0 == "E" }) {
        exponent = Int(digits[digits.index(after: e)...]) ?? 0
        digits = String(digits[..<e])
    }
    // digits is "d.ddd" or "ddd.ddd": make it an integer string and a point position.
    var point = digits.count
    if let dot = digits.firstIndex(of: ".") {
        point = digits.distance(from: digits.startIndex, to: dot)
        digits.remove(at: dot)
    }
    point += exponent
    // Strip leading and trailing zeros.
    while digits.hasPrefix("0") && digits.count > 1 {
        digits.removeFirst()
        point -= 1
    }
    while digits.hasSuffix("0") && digits.count > 1 { digits.removeLast() }
    let n = point // the value is 0.digits × 10^n
    let k = digits.count
    var out: String
    if k <= n && n <= 21 {
        out = digits + String(repeating: "0", count: n - k)
    } else if 0 < n && n <= 21 {
        out = digits.prefix(n) + "." + digits.dropFirst(n)
    } else if -6 < n && n <= 0 {
        out = "0." + String(repeating: "0", count: -n) + digits
    } else {
        let e = n - 1
        let mantissa = k == 1 ? digits : digits.prefix(1) + "." + digits.dropFirst(1)
        out = mantissa + "e" + (e < 0 ? "-" : "+") + String(abs(e))
    }
    if value < 0 { out = "-" + out }
    return out
}
