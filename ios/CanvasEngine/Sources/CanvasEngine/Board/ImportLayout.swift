// SPDX-License-Identifier: AGPL-3.0-or-later

/// Where imported pages go (spec §10.3). Pure: sizes in, board rectangles out.
/// Mirrors web/src/app/_lib/board/importLayout.ts.

public struct PageSize: Equatable, Sendable {
    public var height: Double
    public var width: Double

    public init(height: Double, width: Double) {
        self.height = height
        self.width = width
    }
}

public struct Placed: Equatable, Sendable {
    public var height: Double
    public var width: Double
    public var x: Double
    public var y: Double

    public init(height: Double, width: Double, x: Double, y: Double) {
        self.height = height
        self.width = width
        self.x = x
        self.y = y
    }
}

public let GRID_COLUMNS = 4
public let GAP_RATIO: Double = 0.06
/// A dropped file after the first moves this far down and right (screen px).
public let DROP_STEP_PX: Double = 48
private let ASSUMED_VIEW_WIDTH: Double = 900

/// Page width for a fresh column: clamp(0.8 × view width, 360, 1000) px at this zoom.
public func defaultPageWidth(_ viewWidth: Double?, _ zoom: Double) -> Double {
    // `viewWidth && viewWidth > 0`: nil, 0, NaN and negatives take the assumed width.
    let view = viewWidth.flatMap { $0 > 0 ? $0 : nil } ?? ASSUMED_VIEW_WIDTH
    return jsMin(1000, jsMax(360, 0.8 * view)) / zoom
}

/// Lay pages out in a grid up to 4 wide, left to right then wrapping down,
/// every page `pageWidth` wide with its own aspect ratio. Rows are as tall as
/// their tallest page, pages top-aligned, with a 6% gap. Relative to (0, 0).
public func gridLayout(_ pages: [PageSize], _ pageWidth: Double) -> (height: Double, pages: [Placed], width: Double) {
    let gap = GAP_RATIO * pageWidth
    var placed: [Placed] = []
    placed.reserveCapacity(pages.count)
    var y = 0.0
    var width = 0.0
    var row = 0
    while row * GRID_COLUMNS < pages.count {
        let slice = pages[(row * GRID_COLUMNS)..<min((row + 1) * GRID_COLUMNS, pages.count)]
        var rowHeight = 0.0
        for (column, page) in slice.enumerated() {
            let height = page.width > 0 ? (pageWidth * page.height) / page.width : pageWidth
            let x = Double(column) * (pageWidth + gap)
            placed.append(Placed(height: height, width: pageWidth, x: x, y: y))
            rowHeight = jsMax(rowHeight, height)
            width = jsMax(width, x + pageWidth)
        }
        y += rowHeight + gap
        row += 1
    }
    return (height: jsMax(0, y - gap), pages: placed, width: width)
}

public func offsetPlaced(_ pages: [Placed], _ dx: Double, _ dy: Double) -> [Placed] {
    pages.map { Placed(height: $0.height, width: $0.width, x: $0.x + dx, y: $0.y + dy) }
}

/// A dropped file's pages: the grid centred on the drop point (board units).
public func placeDropped(_ pages: [PageSize], _ pageWidth: Double, _ center: Point) -> [Placed] {
    let grid = gridLayout(pages, pageWidth)
    return offsetPlaced(grid.pages, center.x - grid.width / 2, center.y - grid.height / 2)
}

/// Where pasted content continues the column (spec §10.3): below the lowest
/// edge of any content, aligned with the image whose bottom is lowest.
/// Returns the first file's top-left and the page width to use.
public func pasteColumn(_ board: Board, _ fallbackWidth: Double) -> (pageWidth: Double, x: Double, y: Double) {
    var lowest = -Double.infinity
    for image in board.images { lowest = jsMax(lowest, image.y + image.height) }
    for text in board.texts { lowest = jsMax(lowest, text.y + text.height) }
    for stroke in board.strokes {
        // The geometry plus half the line width (the neon aura is not content).
        let ink = strokeInkBounds(stroke)
        let reach = stroke.brush == .neon ? 0.6 * stroke.width : 0
        lowest = jsMax(lowest, ink.maxY - reach)
    }
    if lowest == -Double.infinity { return (pageWidth: fallbackWidth, x: 0, y: 0) }

    var column: (width: Double, x: Double)?
    var columnBottom = -Double.infinity
    for image in board.images {
        let bottom = image.y + image.height
        if bottom > columnBottom {
            columnBottom = bottom
            column = (width: image.width, x: image.x)
        }
    }
    let pageWidth = column?.width ?? fallbackWidth
    return (pageWidth: pageWidth, x: column?.x ?? 0, y: lowest + GAP_RATIO * pageWidth)
}
