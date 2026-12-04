// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Double-click support (spec §8.1, §8.3): the recently committed strokes and
/// click-speck selection. Two taps of the Pencil tip are never a double-tap (§8.2).
/// Mirrors web/src/app/_lib/board/input/doubleTap.ts.

public let RECENT_WINDOW_MS = 800.0
private let RECENT_LIMIT = 4

public struct RecentStroke: Equatable, Sendable {
    public var at: Double
    public var stroke: Stroke
    public var zoom: Double

    public init(at: Double, stroke: Stroke, zoom: Double) {
        self.at = at
        self.stroke = stroke
        self.zoom = zoom
    }
}

public struct RecentStrokes: Sendable {
    private var items: [RecentStroke] = []

    public init() {}

    public mutating func add(_ stroke: Stroke, _ zoom: Double, _ at: Double) {
        items.append(RecentStroke(at: at, stroke: stroke, zoom: zoom))
        if items.count > RECENT_LIMIT { items.removeFirst() }
    }

    /// Newest last.
    public func list() -> [RecentStroke] { items }

    /// Committed within the last 800 ms.
    public func within(_ now: Double) -> [RecentStroke] {
        items.filter { now - $0.at <= RECENT_WINDOW_MS }
    }
}

/// Click specks to remove when a double-click opens a box or image (§8.3): the
/// candidates that are click artifacts with their first point inside the
/// rect. Larger ink is never removed.
public func speckIds(
    _ candidates: [(stroke: Stroke, zoom: Double)], x: Double, y: Double, width: Double, height: Double
) -> Set<String> {
    var ids: Set<String> = []
    for candidate in candidates {
        guard isClickArtifact(candidate.stroke, candidate.zoom), let first = firstPoint(candidate.stroke.geometry) else { continue }
        if pointInRect(first, x: x, y: y, width: width, height: height) { ids.insert(candidate.stroke.id) }
    }
    return ids
}
