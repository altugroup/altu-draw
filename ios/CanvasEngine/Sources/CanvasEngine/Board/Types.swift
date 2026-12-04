// SPDX-License-Identifier: AGPL-3.0-or-later

/// The board model (spec §16). Mirrors web/src/app/_lib/board/types.ts.
///
/// A board is three flat collections of items. Every item carries its own id
/// and is self-contained, so each one can be merged on its own by id. All
/// coordinates and sizes are in board units (1 unit = 1 screen px at 100%
/// zoom). Items are values: a change replaces the item.

public let BOARD_VERSION = 1

public struct Point: Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// The stored ink brushes. The stroke eraser is a tool, never stored. A
/// highlighter stroke draws like a pen stroke but is painted beneath every pen
/// stroke (spec §9.1, §13).
public enum Brush: String, Equatable, Sendable, CaseIterable {
    case pen
    case highlighter
}

public enum GeometryKind: String, Equatable, Sendable, CaseIterable {
    case freehand, line, square, circle, triangle, rightTriangle, polygon
}

/// Stroke geometry, exact for hit-testing and bounds:
/// - `freehand`: the drawn polyline.
/// - `line`: a segment.
/// - `square`: top-left corner and side (side > 0).
/// - `circle`: centre and radius (r > 0).
/// - `triangle`: the isosceles triangle filling this box, apex at top centre.
/// - `rightTriangle`: vertices (x0, y0), (x0, y1), (x1, y1); the right angle
///   is at (x0, y1).
/// - `polygon`: a closed outline from hold-to-snap (first point repeated last).
public enum StrokeGeometry: Equatable, Sendable {
    case freehand(points: [Point])
    case line(from: Point, to: Point)
    case square(x: Double, y: Double, side: Double)
    case circle(cx: Double, cy: Double, r: Double)
    case triangle(x: Double, y: Double, w: Double, h: Double)
    case rightTriangle(x0: Double, y0: Double, x1: Double, y1: Double)
    case polygon(points: [Point])

    public var kind: GeometryKind {
        switch self {
        case .freehand: return .freehand
        case .line: return .line
        case .square: return .square
        case .circle: return .circle
        case .triangle: return .triangle
        case .rightTriangle: return .rightTriangle
        case .polygon: return .polygon
        }
    }
}

public struct Stroke: Equatable, Sendable {
    public var brush: Brush
    public var color: String
    /// Fill colour for closed strokes (spec §9.5); nil when unfilled.
    public var fill: String?
    public var geometry: StrokeGeometry
    public var id: String
    /// 0.05–1.
    public var opacity: Double
    /// Line width in board units.
    public var width: Double
    /// The stroke's coordinates are stored on a grid of 2^-precision board
    /// units (spec/board-format.md §4). Set from the zoom when the stroke is
    /// drawn (`precisionForZoom`); nil only for strokes from before the
    /// binary format, where the encoder infers one.
    public var precision: Int?

    public init(
        brush: Brush = .pen, color: String, fill: String? = nil, geometry: StrokeGeometry, id: String,
        opacity: Double = 1, width: Double, precision: Int? = nil
    ) {
        self.brush = brush
        self.color = color
        self.fill = fill
        self.geometry = geometry
        self.id = id
        self.opacity = opacity
        self.width = width
        self.precision = precision
    }
}

public struct TextBox: Equatable, Sendable {
    public var color: String
    /// Font size in board units.
    public var fontSize: Double
    public var height: Double
    public var id: String
    public var text: String
    public var width: Double
    public var x: Double
    public var y: Double

    public init(color: String, fontSize: Double, height: Double, id: String, text: String, width: Double, x: Double, y: Double) {
        self.color = color
        self.fontSize = fontSize
        self.height = height
        self.id = id
        self.text = text
        self.width = width
        self.x = x
        self.y = y
    }

    /// Texts are equal when their code units are; Swift's `==` on `String`
    /// would also call canonically equivalent texts equal.
    public static func == (a: TextBox, b: TextBox) -> Bool {
        a.color == b.color && a.fontSize == b.fontSize && a.height == b.height && a.id == b.id
            && a.text.utf8.elementsEqual(b.text.utf8) && a.width == b.width && a.x == b.x && a.y == b.y
    }
}

/// Which side of the ink an image sits on.
public enum ImageLayer: String, Equatable, Sendable, CaseIterable {
    case behind
    case front
}

public enum ImageFormat: String, Equatable, Sendable, CaseIterable {
    case jpeg
    case png

    /// The file is `{hash}.jpg` or `{hash}.png`.
    public var fileExtension: String { self == .jpeg ? "jpg" : "png" }
}

/// An image file in storage (web: `FileRef` in codec/types.ts).
public struct FileRef: Equatable, Hashable, Sendable {
    public var format: ImageFormat
    /// SHA-256 of the file, 64 lower-case hex characters (`board_files.hash`).
    public var hash: String
    /// Pixel size of the file.
    public var height: Int
    public var width: Int

    public init(format: ImageFormat, hash: String, height: Int, width: Int) {
        self.format = format
        self.hash = hash
        self.height = height
        self.width = width
    }

    public var fileName: String { "\(hash).\(format.fileExtension)" }
}

public struct BoardImage: Equatable, Sendable {
    /// The picture: a file in storage. The board never holds image bytes
    /// (spec/board-format.md §1.1).
    public var file: FileRef
    public var height: Double
    public var id: String
    public var layer: ImageLayer
    /// Position within its layer group, lower = further back. A plain number
    /// so moving one image between two others only rewrites that image; ties
    /// break by id.
    public var order: Double
    public var width: Double
    public var x: Double
    public var y: Double

    public init(
        file: FileRef, height: Double, id: String, layer: ImageLayer, order: Double, width: Double, x: Double, y: Double
    ) {
        self.file = file
        self.height = height
        self.id = id
        self.layer = layer
        self.order = order
        self.width = width
        self.x = x
        self.y = y
    }
}

/// Content without the board wrapper: stickers and clipboard copies.
public struct BoardContent: Equatable, Sendable {
    public var images: [BoardImage]
    /// In creation order: later strokes paint over earlier ones.
    public var strokes: [Stroke]
    public var texts: [TextBox]

    public init(images: [BoardImage] = [], strokes: [Stroke] = [], texts: [TextBox] = []) {
        self.images = images
        self.strokes = strokes
        self.texts = texts
    }
}

public struct Board: Equatable, Sendable {
    /// The background colour and paper (spec §13). nil: the default, black
    /// with the square grid. Not an undo step; stored as one record.
    public var background: BoardBackground?
    public var images: [BoardImage]
    /// In creation order: later strokes paint over earlier ones.
    public var strokes: [Stroke]
    public var texts: [TextBox]
    public var version: Int

    public init(
        images: [BoardImage] = [], strokes: [Stroke] = [], texts: [TextBox] = [], version: Int = BOARD_VERSION,
        background: BoardBackground? = nil
    ) {
        self.background = background
        self.images = images
        self.strokes = strokes
        self.texts = texts
        self.version = version
    }

    public var content: BoardContent { BoardContent(images: images, strokes: strokes, texts: texts) }
}

public func emptyBoard() -> Board { Board() }

public enum ItemKind: String, Equatable, Sendable, CaseIterable {
    case stroke, text, image
}

public enum CollectionKey: String, Equatable, Sendable, CaseIterable {
    case strokes, texts, images
}

/// The item collections, by the name sync uses for each kind of record.
public let BOARD_COLLECTIONS: [(kind: ItemKind, list: CollectionKey)] = [
    (.stroke, .strokes),
    (.text, .texts),
    (.image, .images),
]

public enum BoardItem: Equatable, Sendable {
    case stroke(Stroke)
    case text(TextBox)
    case image(BoardImage)

    public var id: String {
        switch self {
        case .stroke(let item): return item.id
        case .text(let item): return item.id
        case .image(let item): return item.id
        }
    }
}
