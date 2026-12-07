// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import UIKit

/// The people on a shared board, drawn over it (spec/collaboration.md §6.1,
/// §6.2): others' cursors with their name, Pencil tips, viewport outlines,
/// and the text boxes someone else is typing in. Render only: it takes no
/// touches, and none of it is stored or becomes a board item. The twin of
/// the web's share/PresenceLayer.tsx.
final class PresenceOverlayView: UIView {
    private let session: BoardSession
    private var unsubscribe: [() -> Void] = []
    private var displayLink: CADisplayLink?
    private var expiry: Timer?
    private var engine: BoardEngine { session.engine }

    init(session: BoardSession) {
        self.session = session
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        contentMode = .redraw
        accessibilityIdentifier = "presence-layer"
        if let live = session.link?.live {
            unsubscribe.append(live.subscribeCursors { [weak self] in self?.cursorsMoved() })
            // Laser trails and ping rings (§7.3, §7.4) animate on the same display link.
            unsubscribe.append(live.subscribeTeaching { [weak self] in self?.cursorsMoved() })
        }
        unsubscribe.append(engine.subscribeCamera { [weak self] in self?.setNeedsDisplay() })
        unsubscribe.append(engine.subscribeBoard { [weak self] in self?.setNeedsDisplay() })
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        unsubscribe.forEach { $0() }
        displayLink?.invalidate()
        expiry?.invalidate()
    }

    private var live: LiveSync? { session.link?.live }
    private var boardId: String? { session.link?.id }

    // ── Redrawing: each frame while a cursor glides, and as cursors expire ──

    private func cursorsMoved() {
        setNeedsDisplay()
        if displayLink == nil {
            let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
        if expiry == nil {
            expiry = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] timer in
                guard let self else { return timer.invalidate() }
                self.setNeedsDisplay()
                if self.cursors().isEmpty {
                    timer.invalidate()
                    self.expiry = nil
                }
            }
        }
    }

    @objc private func tick(_ link: CADisplayLink) {
        setNeedsDisplay()
        guard let live else { return link.invalidate() }
        let now = live.now()
        let teaching = boardId.map { id in MainActor.assumeIsolated { live.teachingAnimating(id, now: now) } } ?? false
        if !teaching && !cursors().contains(where: { now - $0.cursor.at < duration + 50 }) {
            link.invalidate()
            displayLink = nil
        }
    }

    private var duration: Double { 1000 / max(0.001, live?.tuning.cursorHz ?? 2) }

    private func cursors() -> [(entry: PresenceEntry, cursor: RemoteCursor)] {
        guard let live, let boardId else { return [] }
        return MainActor.assumeIsolated { live.cursors(boardId) }
    }

    // ── Drawing ─────────────────────────────────────────────────────────

    override func draw(_ rect: CGRect) {
        guard let live, let boardId, let context = UIGraphicsGetCurrentContext() else { return }
        let (others, cursors, now, idle) = MainActor.assumeIsolated {
            (live.others(boardId), live.cursors(boardId), live.now(), live.tuning.cursorIdleMs)
        }
        let camera = engine.camera
        drawTeaching(live, boardId, now: now, camera: camera, in: context)
        guard !others.isEmpty else { return }
        let strings = Strings.current
        func name(_ entry: PresenceEntry) -> String { entry.displayName.isEmpty ? strings.someone : entry.displayName }
        func screen(_ x: Double, _ y: Double) -> CGPoint {
            let p = toScreen(camera, Point(x: x, y: y))
            return CGPoint(x: p.x, y: p.y)
        }

        // Viewport outlines: one per person, their newest view (§6.1).
        if let size = engine.viewport, size.width > 0 {
            let mine = viewOf(camera, width: size.width, height: size.height)
            var newest: [String: (PresenceEntry, RemoteCursor)] = [:]
            // A `live` tip carries no view: it keeps the last one, or draws none.
            for item in cursors where item.cursor.hasView && newest[item.entry.userId].map({ $0.1.at < item.cursor.at }) ?? true {
                newest[item.entry.userId] = (item.entry, item.cursor)
            }
            for (entry, cursor) in newest.values.sorted(by: { $0.0.userId < $1.0.userId }) where outlineShown(cursor.message.view, mine: mine) {
                let view = cursor.message.view
                let origin = screen(view.x, view.y)
                let box = CGRect(x: origin.x, y: origin.y, width: view.w * camera.zoom, height: view.h * camera.zoom)
                let colour = presenceColour(entry.colourIndex).uiColor
                context.setStrokeColor(colour.cgColor)
                context.setLineWidth(1.5)
                context.stroke(box.insetBy(dx: 0.75, dy: 0.75))
                label(name(entry), at: CGPoint(x: box.minX + 4, y: box.minY + 3), colour: colour, pill: false)
            }
        }

        // Text boxes someone else is typing in (§6.2).
        let locks = softLocks(others, selfKey: live.selfKey)
        for box in engine.board.texts {
            guard let holder = locks[box.id] else { continue }
            let origin = screen(box.x, box.y)
            let frame = CGRect(x: origin.x, y: origin.y, width: box.width * camera.zoom, height: box.height * camera.zoom)
            let colour = presenceColour(holder.colourIndex).uiColor
            context.setStrokeColor(colour.cgColor)
            context.setLineWidth(2)
            context.stroke(frame.insetBy(dx: -2, dy: -2))
            let text = strings.isTyping(name(holder))
            let size = labelSize(text)
            label(text, at: CGPoint(x: frame.minX - 2, y: frame.minY - 4 - size.height), colour: colour, pill: true)
        }

        // Cursors and Pencil tips (§6.1).
        for (entry, cursor) in cursors {
            let colour = presenceColour(entry.colourIndex).uiColor
            if let tip = cursor.message.tip, now - cursor.at < idle + CURSOR_LINGER_MS {
                let at = screen(tip.x, tip.y)
                if tip.hover {
                    context.setStrokeColor(colour.cgColor)
                    context.setLineWidth(1.5)
                    context.strokeEllipse(in: CGRect(x: at.x - 3, y: at.y - 3, width: 6, height: 6))
                } else {
                    context.setFillColor(colour.cgColor)
                    context.fillEllipse(in: CGRect(x: at.x - 2, y: at.y - 2, width: 4, height: 4))
                }
            }
            guard cursorShown(idleMs: idle, inPresence: true, lastAt: cursor.at, now: now, x: cursor.message.x),
                  let position = cursor.position(now: now, durationMs: duration)
            else { continue }
            let at = screen(position.x, position.y)
            arrow(at: at, colour: colour, in: context)
            label(name(entry), at: CGPoint(x: at.x + 14, y: at.y + 14), colour: colour, pill: true)
        }
    }

    /// Laser trails (#ff3b30, 4 px with a soft glow, each segment at its end
    /// point's opacity) and ping rings (the sender's colour, 3 px), §7.3 and
    /// §7.4, as the web's TeachingLayer draws them.
    private func drawTeaching(_ live: LiveSync, _ boardId: String, now: Double, camera: Camera, in context: CGContext) {
        let (lasers, pings) = MainActor.assumeIsolated { live.teaching(boardId, now: now) }
        func screen(_ x: Double, _ y: Double) -> CGPoint {
            let p = toScreen(camera, Point(x: x, y: y))
            return CGPoint(x: p.x, y: p.y)
        }
        let red = UIColor(red: 1, green: 59 / 255, blue: 48 / 255, alpha: 1)
        context.saveGState()
        context.setLineCap(.round)
        context.setLineJoin(.round)
        for trail in lasers {
            let points = trail.dots.map { (at: screen($0.x, $0.y), alpha: $0.alpha) }
            for pass in [(width: 10.0, alpha: 0.3, blur: 6.0), (width: 4.0, alpha: 1.0, blur: 0.0)] {
                context.setShadow(offset: .zero, blur: pass.blur, color: pass.blur > 0 ? red.cgColor : nil)
                context.setLineWidth(pass.width)
                for index in points.indices where points[index].alpha > 0 {
                    let a = points[max(0, index - 1)].at
                    let b = points[index].at
                    context.setStrokeColor(red.withAlphaComponent(CGFloat(points[index].alpha * pass.alpha)).cgColor)
                    context.move(to: a)
                    context.addLine(to: index == 0 ? CGPoint(x: b.x + 0.01, y: b.y) : b)
                    context.strokePath()
                }
            }
        }
        context.setShadow(offset: .zero, blur: 0, color: nil)
        let duration = max(1, live.tuning.pingMs)
        let reduced = UIAccessibility.isReduceMotionEnabled
        context.setLineWidth(3)
        for ping in pings {
            guard let ring = pingRing(elapsed: now - ping.at, duration: duration, reducedMotion: reduced) else { continue }
            let at = screen(ping.x, ping.y)
            guard bounds.insetBy(dx: -50, dy: -50).contains(at) else { continue }
            let colour = presenceColour(MainActor.assumeIsolated { live.colourOf(boardId, key: ping.key) }).uiColor
            let radius = CGFloat(max(0.5, ring.radius))
            context.setStrokeColor(colour.withAlphaComponent(CGFloat(ring.alpha)).cgColor)
            context.strokeEllipse(in: CGRect(x: at.x - radius, y: at.y - radius, width: 2 * radius, height: 2 * radius))
        }
        context.restoreGState()
    }

    /// The web's 14 × 18 arrow, its tip at the point, filled in the person's colour with a white edge.
    private func arrow(at point: CGPoint, colour: UIColor, in context: CGContext) {
        let path = UIBezierPath()
        let corners: [(CGFloat, CGFloat)] = [(1, 1), (1, 15), (5, 11), (8, 17), (10, 16), (7, 10), (13, 10)]
        for (index, corner) in corners.enumerated() {
            let p = CGPoint(x: point.x + corner.0 - 1, y: point.y + corner.1 - 1)
            if index == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        path.close()
        path.lineJoinStyle = .round
        path.lineWidth = 1.2
        colour.setFill()
        UIColor.white.setStroke()
        path.fill()
        path.stroke()
    }

    private static let labelFont = UIFont.systemFont(ofSize: 12, weight: .semibold)

    private func labelSize(_ text: String) -> CGSize {
        let size = (text as NSString).size(withAttributes: [.font: Self.labelFont])
        return CGSize(width: ceil(size.width) + 12, height: ceil(size.height) + 4)
    }

    /// Ink navy on the light presence colours, else white (`presenceInk`).
    private static func ink(on colour: UIColor) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        colour.getRed(&r, green: &g, blue: &b, alpha: &a)
        let ink = presenceInk(RGBA(red: Double(r), green: Double(g), blue: Double(b)))
        return UIColor(red: ink.red, green: ink.green, blue: ink.blue, alpha: 1)
    }

    /// A name: white (or ink navy) on the colour in a pill (cursors, typing), or in the colour on its own (outlines).
    private func label(_ text: String, at origin: CGPoint, colour: UIColor, pill: Bool) {
        let size = labelSize(text)
        if pill {
            let box = CGRect(origin: origin, size: size)
            colour.setFill()
            UIBezierPath(roundedRect: box, cornerRadius: size.height / 2).fill()
            (text as NSString).draw(at: CGPoint(x: origin.x + 6, y: origin.y + 2), withAttributes: [.font: Self.labelFont, .foregroundColor: Self.ink(on: colour)])
        } else {
            (text as NSString).draw(at: origin, withAttributes: [.font: Self.labelFont, .foregroundColor: colour])
        }
    }
}

private extension RGBA {
    var uiColor: UIColor { UIColor(red: red, green: green, blue: blue, alpha: alpha) }
}
