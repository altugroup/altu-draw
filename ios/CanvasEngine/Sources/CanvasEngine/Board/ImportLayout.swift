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

/// How a file's pages are arranged (spec §10.3): `.horizontal` is the grid
/// up to 4 wide, `.vertical` one column, top to bottom.
public enum PageLayout: String, Equatable, Sendable, CaseIterable {
    case horizontal, vertical
}

public let GRID_COLUMNS = 4
/// The person's choice, per device (spec §20): `UserDefaults` in place of the
/// web's localStorage, under the same key and in the same form.
public let IMPORT_LAYOUT_STORAGE_KEY = "canvas.importLayout"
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

/// The stored choice; anything else (nothing stored yet) is nil.
public func parsePageLayout(_ raw: String?) -> PageLayout? {
    raw.flatMap(PageLayout.init(rawValue:))
}

/// Columns of the grid: 4 for horizontal, 1 for vertical.
public func layoutColumns(_ layout: PageLayout) -> Int { layout == .vertical ? 1 : GRID_COLUMNS }

/// Lay pages out in a grid up to 4 wide (horizontal) or 1 wide (vertical),
/// left to right then wrapping down, every page `pageWidth` wide with its own
/// aspect ratio. Rows are as tall as their tallest page, pages top-aligned,
/// with a 6% gap. Relative to (0, 0).
public func gridLayout(
    _ pages: [PageSize], _ pageWidth: Double, _ layout: PageLayout = .horizontal
) -> (height: Double, pages: [Placed], width: Double) {
    let columns = layoutColumns(layout)
    let gap = GAP_RATIO * pageWidth
    var placed: [Placed] = []
    placed.reserveCapacity(pages.count)
    var y = 0.0
    var width = 0.0
    var row = 0
    while row * columns < pages.count {
        let slice = pages[(row * columns)..<min((row + 1) * columns, pages.count)]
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
public func placeDropped(_ pages: [PageSize], _ pageWidth: Double, _ center: Point, _ layout: PageLayout = .horizontal) -> [Placed] {
    let grid = gridLayout(pages, pageWidth, layout)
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
        // The geometry plus half the line width.
        lowest = jsMax(lowest, strokeInkBounds(stroke).maxY)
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

/// Room kept above a pasted page's top edge, in screen px: the floating
/// toolbar (12–24 px from the top, 46 px tall), then the page's move grip
/// 28 px above its corner, with a little air.
public let IMPORT_TOP_MARGIN_PX: Double = 104

/// The camera after a paste (spec §10.3), keeping the zoom: centred on the
/// first new page, except that its top edge stays at least
/// `IMPORT_TOP_MARGIN_PX` below the top of the view. A page taller than the
/// view is shown from its top, where its grip is (issue #9).
public func importCamera(_ page: Placed, viewWidth: Double, viewHeight: Double, zoom: Double) -> Camera {
    let top = max(IMPORT_TOP_MARGIN_PX, (viewHeight - page.height * zoom) / 2)
    return Camera(x: viewWidth / 2 - (page.x + page.width / 2) * zoom, y: top - page.y * zoom, zoom: zoom)
}
