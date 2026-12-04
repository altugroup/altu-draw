// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import UIKit

/// Others' strokes in progress (spec/collaboration.md §6.3): a second
/// `LiveInkView` just beneath this device's own live stroke, so a ghost
/// never repaints the board bitmap or the own stroke. A display link runs
/// only while a ghost still has points to play; each frame repaints only
/// the rectangles the newly due segments cover (the same dirty-rectangle
/// paint as the own stroke), and at most `GHOST_DRAW_MAX` ghosts are drawn,
/// so 120 Hz drawing stays smooth whatever arrives. Render only: never hit,
/// selected, saved or exported.
///
/// A ghost whose record has merged leaves the view only once the board
/// bitmap that contains its stroke is on screen (`boardPainted`), so the
/// stroke never blinks out between the two.
final class GhostInk: NSObject {
    let view = LiveInkView()
    private let session: BoardSession
    private var link: CADisplayLink?
    private var unsubscribe: (() -> Void)?
    /// The ghosts drawn at the last frame.
    private var shown: [Stroke] = []
    /// Merged ghosts kept until the board bitmap shows their strokes.
    private var handoff: [Stroke] = []
    /// Ghost ids already checked against the board (a late batch after the merge makes no second copy).
    private var checked: Set<String> = []
    private var stale: Set<String> = []

    /// At most this many ghosts are drawn at once (the newest).
    static let GHOST_DRAW_MAX = 8

    init(session: BoardSession) {
        self.session = session
        super.init()
        if let live = session.link?.live {
            unsubscribe = MainActor.assumeIsolated { live.subscribeGhosts { [weak self] in self?.wake() } }
        }
    }

    deinit {
        unsubscribe?()
        link?.invalidate()
    }

    private var live: LiveSync? { session.link?.live }
    private var boardId: String? { session.link?.id }

    /// A ghost arrived, grew or went: play from the next frame (after any
    /// merge in this turn has reached the board).
    func wake() {
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(frame(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func frame(_ link: CADisplayLink) {
        guard let live, let boardId else {
            stop()
            return
        }
        let (ghosts, playing) = MainActor.assumeIsolated { () -> ([Stroke], Bool) in
            let now = live.now()
            return (live.tickGhosts(boardId, now: now).strokes, live.ghostsPlaying(boardId, now: now))
        }
        show(ghosts)
        if !playing && handoff.isEmpty { stop() }
    }

    private func stop() {
        link?.invalidate()
        link = nil
    }

    private func show(_ ghosts: [Stroke]) {
        let board = session.engine.board
        // A ghost first seen after its stroke merged would draw it twice.
        for ghost in ghosts where !checked.contains(ghost.id) {
            checked.insert(ghost.id)
            if board.strokes.contains(where: { $0.id == ghost.id }) { stale.insert(ghost.id) }
        }
        let next = Array(ghosts.filter { !stale.contains($0.id) }.suffix(Self.GHOST_DRAW_MAX))
        let nextIds = Set(next.map(\.id))
        var dirty = CGRect.null
        let before = Dictionary(shown.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for stroke in next {
            if let old = before[stroke.id], case .freehand(let a) = old.geometry, case .freehand(let b) = stroke.geometry, b.count >= a.count, !a.isEmpty {
                if b.count > a.count { dirty = dirty.union(view.growthBounds(stroke, from: a.count)) }
            } else if before[stroke.id] != stroke {
                if let old = before[stroke.id] { dirty = dirty.union(view.paintBounds(old)) }
                dirty = dirty.union(view.paintBounds(stroke))
            }
        }
        for old in shown where !nextIds.contains(old.id) {
            if board.strokes.contains(where: { $0.id == old.id }) {
                // Merged: kept until the board bitmap has it.
                handoff.append(old)
            } else {
                dirty = dirty.union(view.paintBounds(old))
            }
        }
        if checked.count > 512 { checked = nextIds; stale = stale.intersection(nextIds) }
        shown = next
        if dirty.isNull { return }
        view.show(handoff + shown, dirty: dirty)
    }

    /// The board bitmap now on screen was painted from `board`: merged ghosts it shows leave.
    func boardPainted(_ board: Board) {
        guard !handoff.isEmpty else { return }
        let painted = Set(board.strokes.map(\.id))
        var dirty = CGRect.null
        handoff.removeAll { stroke in
            let done = painted.contains(stroke.id) || !session.engine.board.strokes.contains(where: { $0.id == stroke.id })
            if done { dirty = dirty.union(view.paintBounds(stroke)) }
            return done
        }
        if !dirty.isNull { view.show(handoff + shown, dirty: dirty) }
    }

    /// The camera or the paper changed: repaint everything.
    func repaint(camera: Camera, light: Bool) {
        view.camera = camera
        view.light = light
        view.show(handoff + shown, dirty: nil)
    }

    /// What is drawn (the test bridge): ghost ids, newest last.
    var drawnIds: [String] { shown.map(\.id) }
}
