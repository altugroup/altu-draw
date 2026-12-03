// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasLatex
import CoreGraphics
import Foundation

/// Rendered LaTeX boxes (docs/PLAN.md §3): pictures from the offscreen web
/// view, kept by what was rendered — source, width, font size, stored
/// height and colour — and by scale. A box asked for at a scale it has no
/// picture for gets the nearest one meanwhile, and the exact one is rendered
/// once the zoom has settled. Main thread only.
@MainActor
final class LatexCache {
    struct Key: Hashable {
        var text: String
        var width: Double
        var fontSize: Double
        var minHeight: Double
        var color: String

        init(_ box: TextBox) {
            text = box.text
            width = box.width
            fontSize = box.fontSize
            minHeight = box.height
            color = box.color
        }

        func job(_ scale: Double) -> LatexJob {
            LatexJob(text: text, width: width, fontSize: fontSize, minHeight: minHeight, color: color, scale: scale)
        }
    }

    private struct Entry {
        var pictures: [Double: LatexPicture] = [:]
        var height: Double?
        var usedAt = 0
    }

    let renderer: LatexRenderer
    /// A picture arrived: paint again.
    var onChange: () -> Void = {}
    private var entries: [Key: Entry] = [:]
    private var rendering: Set<LatexJob> = []
    private var wanted: [Key: Double] = [:]
    private var settleScheduled = false
    /// The last picture drawn for a box, with the box as it was then: shown
    /// stretched while the box is being scaled and its new picture is made.
    private var lastShown: [String: (box: TextBox, picture: LatexPicture)] = [:]
    private var tick = 0
    /// Rendered pictures, for tests.
    private(set) var renders = 0

    /// Pixels kept before the pictures used longest ago are dropped (4 bytes each).
    private static let pixelBudget = 16_000_000
    /// Wait this long after the last request before rendering, so a pinch
    /// renders once, at the zoom it ends on.
    private static let settle = 0.12

    init(fontURL: URL) {
        renderer = LatexRenderer(fontURL: fontURL)
    }

    /// The picture to draw for `box` now and where, in board units from the
    /// box's corner. Asks for the exact picture when it is not there yet.
    func picture(for box: TextBox, scale: Double) -> (image: CGImage, rect: CGRect)? {
        let key = Key(box)
        tick += 1
        entries[key, default: Entry()].usedAt = tick
        if let exact = entries[key]?.pictures[scale] {
            lastShown[box.id] = (box, exact)
            return (exact.image, exact.rect)
        }
        request(key, scale)
        // Another scale of the same box: nearest above, else the largest.
        if let pictures = entries[key]?.pictures, !pictures.isEmpty {
            let best = pictures.keys.filter { $0 >= scale }.min() ?? pictures.keys.max()!
            let picture = pictures[best]!
            lastShown[box.id] = (box, picture)
            return (picture.image, picture.rect)
        }
        // The box as it was (being scaled or recoloured): stretched to fit.
        if let last = lastShown[box.id], last.box.width > 0 {
            let factor = CGFloat(box.width / last.box.width)
            let rect = last.picture.rect
            return (last.picture.image, CGRect(x: rect.minX * factor, y: rect.minY * factor, width: rect.width * factor, height: rect.height * factor))
        }
        return nil
    }

    /// How tall the box is shown with its formulas, when that is known.
    func height(for box: TextBox, scale: Double) -> Double? {
        let key = Key(box)
        if let height = entries[key]?.height { return height }
        request(key, scale)
        return nil
    }

    func forget(_ id: String) {
        lastShown[id] = nil
    }

    private func request(_ key: Key, _ scale: Double) {
        wanted[key] = scale
        if settleScheduled { return }
        settleScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + LatexCache.settle) { [weak self] in MainActor.assumeIsolated { self?.renderWanted() } }
    }

    private func renderWanted() {
        settleScheduled = false
        let jobs = wanted
        wanted = [:]
        for (key, scale) in jobs {
            let job = key.job(scale)
            if entries[key]?.pictures[scale] != nil || rendering.contains(job) { continue }
            rendering.insert(job)
            renderer.render(job) { [weak self] picture in
                guard let self else { return }
                self.rendering.remove(job)
                guard let picture else { return }
                self.renders += 1
                var entry = self.entries[key] ?? Entry()
                // One picture a box is enough once the exact one is here.
                entry.pictures = [scale: picture]
                entry.height = picture.height
                entry.usedAt = self.tick
                self.entries[key] = entry
                self.trim()
                self.onChange()
            }
        }
    }

    private func trim() {
        func pixels(_ entry: Entry) -> Int { entry.pictures.values.reduce(0) { $0 + $1.image.width * $1.image.height } }
        var total = entries.values.reduce(0) { $0 + pixels($1) }
        if total <= LatexCache.pixelBudget { return }
        for (key, entry) in entries.sorted(by: { $0.value.usedAt < $1.value.usedAt }) {
            if total <= LatexCache.pixelBudget { break }
            total -= pixels(entry)
            entries[key] = nil
        }
    }
}
