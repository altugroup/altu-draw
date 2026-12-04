// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasLatex
import UIKit

/// The results the selected formula can be completed with (spec §9.7):
/// a list in the look of the board's popovers, centred 8 px under the
/// selection frame, each row with its label and the result as it will look
/// (KaTeX, through the same renderer as the boxes). Choosing a row adds it.
/// The twin of `AutocompleteMenu` in web/src/app/_components/board/overlay/BoardOverlay.tsx.
@MainActor
final class AutocompleteMenuView: UIView {
    var onChoose: (AutocompleteOption) -> Void = { _ in }
    /// A result picture arrived: the menu has a new size.
    var onSizeChange: () -> Void = {}
    private(set) var options: [AutocompleteOption] = []
    private var rows: [Row] = []
    private var pictures: [String: UIImage] = [:]
    private var rendering: Set<String> = []

    private static let padding: CGFloat = 6
    private static let gap: CGFloat = 2
    private static let rowInsets = UIEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
    /// The label column: 5.5 em of 0.82 rem.
    private static let labelWidth: CGFloat = 5.5 * 0.82 * 16
    private static let resultFontSize = 1.05 * 16.0

    private final class Row: UIButton {
        let label = UILabel()
        let result = UIImageView()
        let fallback = UILabel()
        var option: AutocompleteOption?
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(Tokens.Color.panelBackground)
        layer.borderWidth = 1
        layer.borderColor = UIColor(Tokens.Color.panelBorder).cgColor
        layer.cornerRadius = Tokens.Radius.panel
        let token = Tokens.Shadow.panel
        layer.shadowColor = UIColor(token.color).withAlphaComponent(1).cgColor
        layer.shadowOpacity = Float(token.color.alpha)
        layer.shadowRadius = token.blur / 2
        layer.shadowOffset = CGSize(width: token.x, height: token.y)
        accessibilityIdentifier = "autocomplete-menu"
        accessibilityLabel = Strings.current.autocomplete
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Show these results (rows are made again only when they change).
    func show(_ options: [AutocompleteOption], renderer: LatexRenderer?) {
        if options == self.options { return }
        self.options = options
        for row in rows { row.removeFromSuperview() }
        rows = options.enumerated().map { index, option in makeRow(option, index: index) }
        for option in options { render(option.line, renderer: renderer) }
        setNeedsLayout()
    }

    private func labelText(_ option: AutocompleteOption) -> String { Strings.current.autocompleteLabel(option) }

    private func makeRow(_ option: AutocompleteOption, index: Int) -> Row {
        let row = Row(type: .custom)
        row.option = option
        row.layer.cornerRadius = 6
        row.label.text = labelText(option)
        row.label.font = font(0.82 * 16, weight: .semibold)
        row.label.textColor = UIColor(Tokens.Color.panelTextStrong).withAlphaComponent(0.7)
        row.fallback.text = option.line
        row.fallback.font = .monospacedSystemFont(ofSize: 0.82 * 16, weight: .regular)
        row.fallback.textColor = UIColor(Tokens.Color.panelTextStrong)
        row.result.contentMode = .topLeft
        for view in [row.label, row.fallback, row.result] as [UIView] {
            view.isUserInteractionEnabled = false
            row.addSubview(view)
        }
        row.isAccessibilityElement = true
        row.accessibilityLabel = "\(labelText(option)), \(option.line)"
        row.accessibilityIdentifier = "autocomplete-option-\(index)"
        row.accessibilityTraits = .button
        row.addAction(UIAction { [weak self, weak row] _ in
            guard let option = row?.option else { return }
            self?.onChoose(option)
        }, for: .touchUpInside)
        row.addAction(UIAction { [weak row] _ in row?.backgroundColor = UIColor(Tokens.Color.panelRaised) }, for: [.touchDown, .touchDragEnter])
        row.addAction(UIAction { [weak row] _ in row?.backgroundColor = .clear }, for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        addSubview(row)
        return row
    }

    private func font(_ size: CGFloat, weight: UIFont.Weight) -> UIFont {
        UIFont(name: Tokens.Font.family, size: size).map {
            UIFont(descriptor: $0.fontDescriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight]]), size: size)
        } ?? .systemFont(ofSize: size, weight: weight)
    }

    /// The result's LaTeX as KaTeX draws it, made once per line.
    private func render(_ line: String, renderer: LatexRenderer?) {
        guard let renderer, pictures[line] == nil, !rendering.contains(line) else { return }
        rendering.insert(line)
        let scale = Double(window?.screen.scale ?? UIScreen.main.scale)
        let job = LatexJob(text: "$\(line)$", width: 800, fontSize: Self.resultFontSize, minHeight: 0, color: "#eceef7", scale: scale)
        renderer.render(job) { [weak self] picture in
            guard let self else { return }
            self.rendering.remove(line)
            guard let picture else { return }
            // The picture covers the formula's ink (with a small margin), in
            // board units: here points, as the job's font size is in points.
            // The page lays the formula out in a wide box: keep only its ink.
            let image = Self.trimmed(picture.image) ?? picture.image
            self.pictures[line] = UIImage(cgImage: image, scale: CGFloat(picture.scale), orientation: .up)
            self.setNeedsLayout()
            self.onSizeChange()
        }
    }

    /// The picture without the transparent columns right of its ink.
    private static func trimmed(_ image: CGImage) -> CGImage? {
        let width = image.width, height = image.height
        guard width > 0, height > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var minX = width, maxX = -1
        for y in 0..<height {
            for x in 0..<width where bytes[(y * width + x) * 4 + 3] > 0 {
                minX = min(minX, x)
                maxX = max(maxX, x)
            }
        }
        guard maxX >= minX else { return nil }
        let margin = 2
        let left = max(0, minX - margin), right = min(width, maxX + 1 + margin)
        return image.cropping(to: CGRect(x: left, y: 0, width: right - left, height: height))
    }

    /// The menu's size for its rows.
    var preferredSize: CGSize {
        var width: CGFloat = 160
        var height = Self.padding * 2
        for (index, row) in rows.enumerated() {
            let size = rowSize(row)
            width = max(width, size.width + Self.padding * 2)
            height += size.height + (index > 0 ? Self.gap : 0)
        }
        return CGSize(width: width, height: height)
    }

    private func resultSize(_ row: Row) -> CGSize {
        if let option = row.option, let picture = pictures[option.line] { return picture.size }
        return row.fallback.sizeThatFits(CGSize(width: 2000, height: 100))
    }

    private func rowSize(_ row: Row) -> CGSize {
        let label = row.label.sizeThatFits(CGSize(width: 400, height: 100))
        let result = resultSize(row)
        let insets = Self.rowInsets
        return CGSize(
            width: insets.left + max(Self.labelWidth, label.width) + 12 + result.width + insets.right,
            height: insets.top + max(label.height, result.height) + insets.bottom
        )
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        var y = Self.padding
        for row in rows {
            let size = rowSize(row)
            row.frame = CGRect(x: Self.padding, y: y, width: bounds.width - 2 * Self.padding, height: size.height)
            let insets = Self.rowInsets
            let labelSize = row.label.sizeThatFits(CGSize(width: 400, height: 100))
            let inner = size.height - insets.top - insets.bottom
            row.label.frame = CGRect(x: insets.left, y: insets.top + (inner - labelSize.height) / 2, width: max(Self.labelWidth, labelSize.width), height: labelSize.height)
            let resultX = row.label.frame.maxX + 12
            let result = resultSize(row)
            let frame = CGRect(x: resultX, y: insets.top + (inner - result.height) / 2, width: result.width, height: result.height)
            if let option = row.option, let picture = pictures[option.line] {
                row.result.image = picture
                row.result.frame = frame
                row.result.isHidden = false
                row.fallback.isHidden = true
            } else {
                row.fallback.frame = frame
                row.result.isHidden = true
                row.fallback.isHidden = false
            }
            #if DEBUG
            // For the UI tests (autocomplete-005): whether the row shows the
            // result as KaTeX drew it, or still the raw LaTeX.
            if UITestBridge.isOn { row.accessibilityValue = row.result.isHidden ? "raw" : "katex" }
            #endif
            y += size.height + Self.gap
        }
    }
}
