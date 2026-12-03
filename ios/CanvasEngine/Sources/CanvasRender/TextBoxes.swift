// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CoreGraphics
import CoreText
import Foundation

/// Text boxes as the web's text layer shows them (spec §9.6 "Display";
/// web/src/app/_components/board/text/text.module.css `.box`), laid out and
/// drawn with Core Text — the engine WebKit itself sets text with:
///
/// - Hanken Grotesk at weight 600, then the system font (`system-ui`) for
///   what Hanken has no glyph for;
/// - letter spacing −0.005 em, line height 1.25, padding 6 × 10 board units;
/// - `white-space: pre-wrap` with `overflow-wrap: anywhere`: text wraps at the
///   box's width, a word too long for a line breaks inside, spaces and tabs
///   are kept, a line feed starts a new line.
///
/// Sizes are board units: a box is laid out once at its own font size and
/// drawn through the camera, as the web's world layer scales its boxes.
/// Boxes whose LaTeX is rendered are not drawn here (CanvasLatex).
public enum BoardFont {
    public static let family = "Hanken Grotesk"
    /// `font-weight: 600` on the variable font's `wght` axis.
    public static let weight = 600.0
    private static let wghtAxis = 0x7767_6874 // 'wght'

    /// Make the bundled font file known to Core Text in this process (tests;
    /// the app lists it under `UIAppFonts`). Safe to call again.
    @discardableResult
    public static func register(_ url: URL) -> Bool {
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }

    private static let lock = NSLock()
    private static var cache: [Double: CTFont] = [:]

    /// What follows Hanken Grotesk in the CSS font list: the system font at
    /// the box's weight (`system-ui`), then the system font's own fallback
    /// list — the one WebKit walks, with the system's emoji and CJK faces.
    private static func fallbacks(_ size: Double) -> [CTFontDescriptor] {
        guard let base = CTFontCreateUIFontForLanguage(.system, CGFloat(size), nil) else { return [] }
        let traits: [CFString: Any] = [kCTFontWeightTrait: 0.3] // semibold
        let descriptor = CTFontDescriptorCreateCopyWithAttributes(
            CTFontCopyFontDescriptor(base), [kCTFontTraitsAttribute: traits] as CFDictionary
        )
        let system = CTFontCreateWithFontDescriptor(descriptor, CGFloat(size), nil)
        let languages = Locale.preferredLanguages as CFArray
        let rest = (CTFontCopyDefaultCascadeListForLanguages(system, languages) as? [CTFontDescriptor]) ?? []
        return [descriptor] + rest
    }

    /// Hanken Grotesk 600 at `size`, falling back to the system font.
    public static func font(_ size: Double) -> CTFont {
        lock.lock()
        defer { lock.unlock() }
        if let hit = cache[size] { return hit }
        var attributes: [CFString: Any] = [
            kCTFontFamilyNameAttribute: family,
            kCTFontVariationAttribute: [wghtAxis: weight],
        ]
        let cascade = fallbacks(size)
        if !cascade.isEmpty { attributes[kCTFontCascadeListAttribute] = cascade }
        let font = CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes(attributes as CFDictionary), CGFloat(size), nil)
        if cache.count > 256 { cache.removeAll() }
        cache[size] = font
        return font
    }
}

/// One text box set in lines. Coordinates are relative to the box's top-left
/// corner, y down, in the box's own units.
public struct TextBoxLayout {
    public struct Line {
        public let line: CTLine
        /// The top of the line's glyph box (the font's ascent above the
        /// baseline), below the box's top edge.
        public let top: Double
        /// The font's ascent: the baseline is this far below `top`.
        public let ascent: Double
        /// The baseline's distance below the box's top edge, before
        /// `TextBoxPainter` moves the line to the pixel grid.
        public var baseline: Double { top + ascent }
        /// Where the line starts, from the box's left edge.
        public let x: Double
        /// The line was set at a font size this many times smaller than the
        /// box's (1 for every ordinary size).
        public let scale: Double
    }

    public let lines: [Line]

    public init(lines: [Line], height: Double, right: Double) {
        self.lines = lines
        self.height = height
        self.right = right
    }
    /// The box's content height with its padding: what CSS calls the
    /// `offsetHeight` of a box with no minimum height.
    public let height: Double
    /// The furthest any line reaches to the right, from the box's left edge.
    public let right: Double
}

/// Sizes Core Text sets type at reliably. Outside them (the `extremes`
/// sample board has an 18 000-unit and a 0.02-unit font) the box is laid out
/// at a size inside the range and scaled.
private let LAYOUT_SIZE_RANGE = 1.0...1024.0

/// WebKit's layout unit: 1/64 px, rounded toward zero.
private func layoutUnit(_ value: Double) -> Double { (value * 64).rounded(.towardZero) / 64 }

/// Lay a text out as a box `width` wide (board units) at `fontSize`.
public func layoutTextBox(text: String, width: Double, fontSize: Double, color: String = "#ffffff") -> TextBoxLayout {
    let size = min(max(fontSize, LAYOUT_SIZE_RANGE.lowerBound), LAYOUT_SIZE_RANGE.upperBound)
    let scale = fontSize > 0 ? fontSize / size : 1
    let font = BoardFont.font(size)
    let letterSpacing = -0.005 * size
    // CSS centres the font's ascent + descent in the line: half of what is
    // left of the line height goes above the glyph box (negative for this
    // font). Lines are 1.25 × the font size apart; nothing is rounded here
    // (WebKit 27.2, which drew the golden pictures, works in 1/64 units;
    // `TextBoxPainter` does the one rounding it does, to the pixel grid).
    let lineHeight = layoutUnit(TEXT_LINE_HEIGHT * fontSize)
    let ascent = Double(CTFontGetAscent(font)) * scale
    let descent = Double(CTFontGetDescent(font)) * scale
    let above = layoutUnit((lineHeight - (ascent + descent)) / 2)
    let padding = (x: TEXT_PADDING.x, y: TEXT_PADDING.y)

    // `tab-size: 8`: eight space advances. (Without the letter spacing:
    // that is where the golden pictures put the stop.)
    var space: CGGlyph = 0
    var spaceChar: UniChar = 0x20
    var advance = CGSize.zero
    if CTFontGetGlyphsForCharacters(font, &spaceChar, &space, 1) { CTFontGetAdvancesForGlyphs(font, .horizontal, &space, &advance, 1) }
    var tabInterval = CGFloat(8 * Double(advance.width))
    let emptyStops = [] as CFArray
    let paragraph: CTParagraphStyle = withUnsafePointer(to: &tabInterval) { interval in
        withUnsafePointer(to: emptyStops) { stops in
            let settings = [
                CTParagraphStyleSetting(spec: .defaultTabInterval, valueSize: MemoryLayout<CGFloat>.size, value: interval),
                CTParagraphStyleSetting(spec: .tabStops, valueSize: MemoryLayout<CFArray>.size, value: stops),
            ]
            return CTParagraphStyleCreate(settings, settings.count)
        }
    }
    let attributes: [CFString: Any] = [
        kCTFontAttributeName: font,
        kCTKernAttributeName: letterSpacing,
        kCTForegroundColorAttributeName: (CSSColor(color) ?? CSSColor(r: 1, g: 1, b: 1)).cgColor,
        kCTParagraphStyleAttributeName: paragraph,
    ]

    // A line feed starts a new line; the one that ends the text does not
    // leave an empty line behind it (a block of pre-wrapped text in CSS).
    var paragraphs = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
    if paragraphs.count > 1, paragraphs.last == "" { paragraphs.removeLast() }
    if text.isEmpty { paragraphs = [] }

    // Laid out at `size`; everything horizontal is scaled back by `scale`.
    let contentWidth = max(0, width - 2 * padding.x) / scale
    var lines: [TextBoxLayout.Line] = []
    var top = padding.y
    var right = 0.0
    for piece in paragraphs {
        if piece.isEmpty {
            top += lineHeight
            continue
        }
        let attributed = CFAttributedStringCreate(nil, piece as CFString, attributes as CFDictionary)!
        let typesetter = CTTypesetterCreateWithAttributedString(attributed)
        let length = CFAttributedStringGetLength(attributed)
        var start = 0
        while start < length {
            // Breaks between words; inside a word only when the word alone
            // is wider than the line (`overflow-wrap: anywhere`).
            var count = contentWidth > 0
                ? CTTypesetterSuggestLineBreak(typesetter, start, contentWidth)
                // A box narrower than its padding: every character on a line of its own, spaces too.
                : CFStringGetRangeOfComposedCharactersAtIndex(piece as CFString, start).length
            if count <= 0 { count = max(1, CTTypesetterSuggestClusterBreak(typesetter, start, contentWidth)) }
            let line = CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count))
            lines.append(.init(line: line, top: top + above, ascent: ascent, x: padding.x, scale: scale))
            let lineWidth = CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line)
            right = max(right, padding.x + lineWidth * scale)
            top += lineHeight
            start += count
        }
    }
    return TextBoxLayout(lines: lines, height: top + padding.y, right: right)
}

/// How tall a box is shown: its stored height, or its content when that is
/// taller (CSS `min-height`). What the web reports as `offsetHeight`.
public func shownTextHeight(_ box: TextBox, _ layout: TextBoxLayout) -> Double {
    max(box.height, layout.height)
}

public struct TextBoxPainter {
    /// Core Graphics' font smoothing thickens glyphs on macOS; WebKit's
    /// pictures of the web app are without it, and iPadOS has none.
    public var smoothFonts = false
    /// Glyph positions snapped to the sub-pixel grid Core Graphics caches
    /// glyphs on, as WebKit paints text (measured against the goldens: with
    /// it the text of `eraser-undo@home` differs in 0.001% of the pixels,
    /// without it in 0.067%).
    public var quantize = true

    public init() {}

    /// Draw `layout` with the box's top-left corner at the origin of the
    /// current space of `context`, which must be y-down (as `DrawListRenderer`
    /// and UIKit set a context up).
    ///
    /// WebKit moves the top of each line's glyph box to a whole device pixel
    /// *of the page* — before the board's zoom is applied — and sets the
    /// baseline the font's ascent below that. `originY` is the box's own
    /// place on the board and `dpr` the screen's scale, for that rounding.
    public func draw(_ layout: TextBoxLayout, in context: CGContext, originY: Double = 0, dpr: Double = 1) {
        context.saveGState()
        context.setShouldAntialias(true)
        context.setAllowsFontSmoothing(true)
        context.setShouldSmoothFonts(smoothFonts)
        context.setAllowsFontSubpixelPositioning(true)
        context.setShouldSubpixelPositionFonts(true)
        context.setAllowsFontSubpixelQuantization(quantize)
        context.setShouldSubpixelQuantizeFonts(quantize)
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        for line in layout.lines {
            let top = ((originY + line.top) * dpr + 0.5).rounded(.down) / dpr - originY
            let origin = CGPoint(x: line.x, y: top + line.ascent)
            if line.scale == 1 {
                context.textPosition = origin
                CTLineDraw(line.line, context)
            } else {
                context.saveGState()
                context.translateBy(x: origin.x, y: origin.y)
                context.scaleBy(x: line.scale, y: line.scale)
                context.textPosition = .zero
                CTLineDraw(line.line, context)
                context.restoreGState()
            }
        }
        context.restoreGState()
    }

    /// Draw text boxes over a board bitmap: `context` is a bitmap context
    /// `height` device pixels tall with its origin at the bottom left.
    public func draw(_ boxes: [TextBox], camera: Camera, dpr: Double, in context: CGContext, height: Int, layout: (TextBox) -> TextBoxLayout) {
        context.saveGState()
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        for box in boxes {
            context.saveGState()
            context.translateBy(x: CGFloat((box.x * camera.zoom + camera.x) * dpr), y: CGFloat((box.y * camera.zoom + camera.y) * dpr))
            context.scaleBy(x: CGFloat(camera.zoom * dpr), y: CGFloat(camera.zoom * dpr))
            draw(layout(box), in: context, originY: box.y, dpr: dpr)
            context.restoreGState()
        }
        context.restoreGState()
    }
}

public func layoutTextBox(_ box: TextBox) -> TextBoxLayout {
    layoutTextBox(text: box.text, width: box.width, fontSize: box.fontSize, color: box.color)
}
