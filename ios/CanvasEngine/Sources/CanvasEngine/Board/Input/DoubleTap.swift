// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Double-tap support (spec §8.2, §8.3): the recently committed strokes, the
/// Pencil double-tap decision and click-speck selection.
/// Mirrors web/src/app/_lib/board/input/doubleTap.ts.

public let RECENT_WINDOW_MS = 800.0
private let RECENT_LIMIT = 4
/// The two taps of a Pencil double-tap must be this close on screen.
private let DOUBLE_TAP_DISTANCE_PX = 24.0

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

/// Decide on lift whether the stroke just committed completes a Pencil
/// double-tap: both it and the previous stroke are click artifacts, the
/// previous one was committed within 800 ms, and the two are within 24 screen
/// px of each other (at the current zoom).
public func isPencilDoubleTap(_ recent: [RecentStroke], _ zoom: Double) -> Bool {
    if recent.count < 2 { return false }
    let last = recent[recent.count - 1]
    let previous = recent[recent.count - 2]
    if last.at - previous.at > RECENT_WINDOW_MS { return false }
    if !isClickArtifact(last.stroke, last.zoom) || !isClickArtifact(previous.stroke, previous.zoom) { return false }
    guard let a = firstPoint(last.stroke.geometry), let b = firstPoint(previous.stroke.geometry) else { return false }
    return hypot(a.x - b.x, a.y - b.y) * zoom <= DOUBLE_TAP_DISTANCE_PX
}

/// Click specks to remove when a double-tap opens a box or image (§8.3): the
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
