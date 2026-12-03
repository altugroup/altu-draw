// SPDX-License-Identifier: AGPL-3.0-or-later

/// The brush preview circle (spec §6.6).
/// Mirrors web/src/app/_lib/board/engine/brushPreview.ts; where the web sets
/// the style of one element, this publishes a `PreviewCircle` for the view.
///
/// It shows at a hovering mouse or Pencil in the Draw tool while no stroke is
/// open, at the cursor during Alt + wheel sizing, and at the view centre
/// while the Size or Opacity slider is dragged. While sizing or a slider drag
/// is in progress, a pointer leaving the canvas does not hide it.

/// "#rrggbb" (or "#rgb") at `alpha`, as an rgba() colour. Anything else
/// comes back unchanged. (The digits are read as JavaScript's `parseInt`
/// reads them: the longest valid prefix.)
public func withAlpha(_ hex: String, _ alpha: Double) -> String {
    var digits = hex
    if let hash = digits.firstIndex(of: "#") { digits.remove(at: hash) }
    if digits.utf16.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
    guard digits.utf16.count == 6, let value = parseIntHex(digits) else { return hex }
    // `>>` and `&` work on the 32-bit integer.
    let bits = Int32(truncatingIfNeeded: Int64(value))
    return "rgba(\((bits >> 16) & 255), \((bits >> 8) & 255), \(bits & 255), \(jsNumberString(alpha)))"
}

/// `Number.parseInt(text, 16)`, or nil for NaN.
private func parseIntHex(_ text: String) -> Double? {
    var units = Array(text.utf8)[...]
    while let first = units.first, first == 0x20 || (first >= 0x09 && first <= 0x0d) { units.removeFirst() }
    var negative = false
    if let first = units.first, first == UInt8(ascii: "-") || first == UInt8(ascii: "+") {
        negative = first == UInt8(ascii: "-")
        units.removeFirst()
    }
    if units.count >= 2, units.first == UInt8(ascii: "0"), units.dropFirst().first == UInt8(ascii: "x") || units.dropFirst().first == UInt8(ascii: "X") {
        units.removeFirst(2)
    }
    var value = 0.0
    var any = false
    for unit in units {
        let digit: Int
        switch unit {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): digit = Int(unit) - 48
        case UInt8(ascii: "a")...UInt8(ascii: "f"): digit = Int(unit) - 87
        case UInt8(ascii: "A")...UInt8(ascii: "F"): digit = Int(unit) - 55
        default: digit = -1
        }
        if digit < 0 { break }
        value = value * 16 + Double(digit)
        any = true
    }
    return any ? (negative ? -value : value) : nil
}

public struct PreviewLook: Equatable, Sendable {
    public var brush: BrushChoice
    public var color: String
    public var opacity: Double
    public var size: Double
    public var zoom: Double

    public init(brush: BrushChoice, color: String, opacity: Double, size: Double, zoom: Double) {
        self.brush = brush
        self.color = color
        self.opacity = opacity
        self.size = size
        self.zoom = zoom
    }
}

/// The circle to show: its diameter and top-left corner in the surface, in
/// points, and its two colours (CSS text).
public struct PreviewCircle: Equatable, Sendable {
    public var background: String
    public var borderColor: String
    public var diameter: Double
    public var x: Double
    public var y: Double
}

public final class BrushPreview {
    private var attached = false
    private var shown: PreviewCircle?
    private var hoverAt: Point?
    /// Alt + wheel sizing is in progress.
    private var sizing = false
    /// A Size/Opacity slider is being dragged: show at `center`.
    private var pinned = false
    private var center = Point(x: 0, y: 0)
    private let look: () -> PreviewLook

    /// Called whenever the circle to show changes (nil: hidden).
    public var onChange: ((PreviewCircle?) -> Void)?

    public init(_ look: @escaping () -> PreviewLook) {
        self.look = look
    }

    /// The circle on screen, or nil while hidden or detached.
    public var circle: PreviewCircle? { attached ? shown : nil }

    public func attach(_ attached: Bool) {
        self.attached = attached
        update()
        if !attached { onChange?(nil) }
    }

    /// A hovering pointer is at `screen` (points in the surface).
    public func hover(_ screen: Point) {
        hoverAt = screen
        update()
    }

    /// The pointer left or started drawing; sizing modes keep it.
    public func hide(_ force: Bool = false) {
        if force {
            sizing = false
            pinned = false
        }
        if !force && (sizing || pinned) { return }
        hoverAt = nil
        update()
    }

    /// Alt + wheel sizing at `screen`.
    public func startSizing(_ screen: Point) {
        sizing = true
        hoverAt = screen
        update()
    }

    public func stopSizing() {
        if !sizing { return }
        sizing = false
        update()
    }

    public var isAdjusting: Bool { sizing || pinned }

    /// Slider drag started or ended; `center` is the view centre.
    public func setPinned(_ pinned: Bool, _ center: Point) {
        self.pinned = pinned
        self.center = center
        update()
    }

    /// Re-apply the look (size, colour, zoom changed).
    public func update() {
        guard attached else { return }
        let before = shown
        if let at = pinned ? center : hoverAt {
            let look = look()
            if look.brush == .eraser {
                let diameter = 2 * eraserRadiusPx(look.size, look.zoom)
                shown = PreviewCircle(
                    background: "rgba(228, 87, 46, 0.12)", borderColor: "rgba(228, 87, 46, 0.7)", diameter: diameter,
                    x: at.x - diameter / 2, y: at.y - diameter / 2
                )
            } else {
                let diameter = jsMax(1, look.size * look.zoom)
                shown = PreviewCircle(
                    background: withAlpha(look.color, look.opacity), borderColor: "rgba(23, 32, 38, 0.16)", diameter: diameter,
                    x: at.x - diameter / 2, y: at.y - diameter / 2
                )
            }
        } else {
            shown = nil
        }
        if shown != before { onChange?(shown) }
    }
}
