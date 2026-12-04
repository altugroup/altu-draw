// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import SwiftUI
import UIKit

/// Follow mode and the teaching tools on the open board (collaboration §7):
/// the follower's camera and its chip, the leader's "{n} following you",
/// the toasts, and the Laser tool's touches. The channel side, including
/// the press → trail → ping rules, is `LiveSync` (LiveTeaching.swift). The
/// twin of the web's share/TeachingLayer.tsx.
@MainActor
final class BoardTeaching: ObservableObject {
    /// The leader's name while following (the chip "Following {name} · Stop").
    @Published private(set) var followingName: String?
    /// How many follow this device (the chip "{n} following you").
    @Published private(set) var followers = 0
    /// The Laser tool is on (More menu, editors and owner only).
    @Published private(set) var laserOn = false
    @Published private(set) var tick = 0
    /// The Laser turned on or off: presence's `tool` changes.
    var onToolChanged: (() -> Void)?

    private weak var engine: BoardEngine?
    private(set) weak var live: LiveSync?
    private(set) var boardId: String?
    /// The leader's newest view; the camera goes there, eased (§7.1).
    private var target: BoardView?
    /// Set while this class moves the camera, so the move does not stop following.
    private var applying = false
    /// The camera this class (or the person) last left the board at.
    private var lastCamera: Camera?
    private var lastViewport: CGSize?
    private var glide: CADisplayLink?
    private var glideFrom = Camera(x: 0, y: 0, zoom: 1)
    private var glideTo = Camera(x: 0, y: 0, zoom: 1)
    private var glideStart = 0.0
    private var glideMs = 0.0
    private var retry: Timer?
    /// Touches down on the board: they hold the camera still (§7.1).
    private var pressed = 0
    private var unsubscribe: [() -> Void] = []
    // The laser touch in progress.
    private var laserTouch: ObjectIdentifier?
    private weak var laserFinger: UITouch?

    func attach(engine: BoardEngine, live: LiveSync, boardId: String) {
        self.engine = engine
        self.live = live
        self.boardId = boardId
        lastCamera = engine.camera
        lastViewport = engine.viewport.map { CGSize(width: $0.width, height: $0.height) }
        live.onFollow = { [weak self] event in self?.followEvent(event) }
        unsubscribe.append(engine.subscribeCamera { [weak self] in MainActor.assumeIsolated { self?.cameraMoved() } })
        unsubscribe.append(live.subscribe { [weak self] in MainActor.assumeIsolated { self?.presenceChanged() } })
        // Picking a tool or brush puts the Laser away.
        var last = (engine.state.tool, engine.state.brush, engine.state.shape)
        unsubscribe.append(engine.ui.subscribe { [weak self, weak engine] in
            guard let self, let engine else { return }
            let next = (engine.state.tool, engine.state.brush, engine.state.shape)
            if next != last {
                last = next
                MainActor.assumeIsolated { if self.laserOn { self.setLaser(false) } }
            }
        })
    }

    func detach() {
        unsubscribe.forEach { $0() }
        unsubscribe = []
        stopGlide()
        retry?.invalidate()
        if let live, let boardId {
            live.onFollow = nil
            live.laserRelease(boardId)
            live.stopFollowing(.stop)
        }
    }

    // ── Follow (§7.1, §7.2) ─────────────────────────────────────────────

    private func followEvent(_ event: FollowEvent) {
        let strings = Strings.current
        switch event {
        case .started(_, let name, let summoned, let view):
            followingName = name.isEmpty ? strings.someone : name
            if summoned { engine?.showNotice(strings.broughtEveryone(followingName!)) }
            if let view { leaderMoved(view) }
        case .view(let view):
            leaderMoved(view)
        case .stopped(let left, let name):
            target = nil
            followingName = nil
            stopGlide()
            retry?.invalidate()
            if left { engine?.showNotice(strings.leftBoard(name.isEmpty ? strings.someone : name)) }
        }
    }

    private func leaderMoved(_ view: BoardView) {
        target = view
        move()
    }

    /// Ease the camera to the leader's view; busy here (a touch down, a text box open), move when that ends.
    private func move() {
        guard let engine, let live, let target, live.following != nil, let size = engine.viewport, size.width > 0, size.height > 0 else { return }
        retry?.invalidate()
        if pressed > 0 || engine.ui.get().editingTextId != nil {
            retry = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.move() } }
            return
        }
        glideFrom = engine.camera
        glideTo = followCamera(target, width: size.width, height: size.height)
        glideStart = CACurrentMediaTime() * 1000
        glideMs = UIAccessibility.isReduceMotionEnabled ? 0 : 1000 / max(0.001, live.tuning.cursorHz)
        step()
        if glide == nil && !same(engine.camera, glideTo) {
            let link = CADisplayLink(target: GlideTarget { [weak self] in self?.step() }, selector: #selector(GlideTarget.fire))
            link.add(to: .main, forMode: .common)
            glide = link
        }
    }

    private func step() {
        guard let engine, live?.following != nil else { return stopGlide() }
        let next = followEase(from: glideFrom, to: glideTo, start: glideStart, duration: glideMs, now: CACurrentMediaTime() * 1000)
        applying = true
        engine.setCamera(next)
        applying = false
        lastCamera = engine.camera
        if same(next, glideTo) { stopGlide() }
    }

    private func stopGlide() {
        glide?.invalidate()
        glide = nil
    }

    private func same(_ a: Camera, _ b: Camera) -> Bool {
        abs(a.x - b.x) < 1e-6 && abs(a.y - b.y) < 1e-6 && abs(a.zoom - b.zoom) < 1e-9
    }

    /// The camera moved. One this class did not make stops following: a
    /// zoom as `zoom`, any other move as `pan`. A new viewport size refits
    /// the leader's view instead.
    private func cameraMoved() {
        guard let engine else { return }
        let now = engine.camera
        let viewport = engine.viewport.map { CGSize(width: $0.width, height: $0.height) }
        defer { lastViewport = viewport }
        if applying {
            lastCamera = now
            return
        }
        let before = lastCamera
        lastCamera = now
        guard let live, live.following != nil else { return }
        if let before, same(now, before) { return }
        if viewport != lastViewport, target != nil {
            move()
            return
        }
        live.stopFollowing(before.map { $0.zoom != now.zoom } == true ? .zoom : .pan)
    }

    /// Touches went down on the board: following stops (`press`), and the
    /// camera holds still until they lift.
    func boardPressed(_ count: Int = 0) {
        pressed += count
        if live?.following != nil { live?.stopFollowing(.press) }
    }

    func boardLifted(_ count: Int) {
        pressed = max(0, pressed - count)
    }

    func stopFromChip() {
        live?.stopFollowing(.stop)
    }

    private func presenceChanged() {
        guard let live, let boardId else { return }
        // A viewer board or the limit can take the Laser away.
        if laserOn, !live.canTeach(boardId) { setLaser(false) }
        let n = live.followers(boardId).count
        if n != followers { followers = n }
        tick &+= 1
    }

    // ── The Laser tool (§7.3, §7.4) ─────────────────────────────────────

    var canTeach: Bool {
        guard let live, let boardId else { return false }
        return live.canTeach(boardId)
    }

    func setLaser(_ on: Bool) {
        if let live, let boardId, laserTouch != nil { live.laserRelease(boardId) }
        laserTouch = nil
        laserFinger = nil
        let next = on && canTeach
        if next != laserOn {
            laserOn = next
            onToolChanged?()
        }
    }

    /// Whether a touch goes to the laser rather than the board: the Laser is
    /// on and no other laser touch is down. (A finger in Pencil-only mode still navigates.)
    func takesTouch(_ touch: UITouch, pencilOnly: Bool) -> Bool {
        laserOn && laserTouch == nil && !(pencilOnly && touch.type != .pencil)
    }

    private func points(_ at: CGPoint) -> (board: Point, screen: Point)? {
        guard let engine else { return nil }
        let screen = Point(x: Double(at.x), y: Double(at.y))
        return (toBoard(engine.camera, screen), screen)
    }

    /// The press starts nothing yet: a trail once it moves CURSOR_MIN_MOVE_PX,
    /// a ping if it holds still PING_HOLD_MS, nothing for a tap (§7.3, §7.4).
    func laserBegan(_ touch: UITouch, in view: UIView) {
        guard let live, let boardId, let at = points(touch.location(in: view)) else { return }
        laserTouch = ObjectIdentifier(touch)
        laserFinger = touch.type == .pencil ? nil : touch
        live.laserPress(boardId, board: at.board, screen: at.screen)
    }

    /// A second finger came down while a finger draws the laser: the trail
    /// ends (as a lifted finger ends it) and the finger is handed back, so
    /// the two navigate as with a drawing tool. Nil: no finger to hand back
    /// (none down, or the Pencil points; then the new finger is ignored).
    func handOffLaserFinger() -> UITouch? {
        guard let finger = laserFinger, laserTouch == ObjectIdentifier(finger) else { return nil }
        laserTouch = nil
        laserFinger = nil
        if let live, let boardId { live.laserRelease(boardId) }
        return finger
    }

    func laserMoved(_ touch: UITouch, in view: UIView, event: UIEvent?) {
        guard laserTouch == ObjectIdentifier(touch), let live, let boardId else { return }
        for sample in event?.coalescedTouches(for: touch) ?? [touch] {
            guard let at = points(sample.location(in: view)) else { continue }
            live.laserMove(boardId, board: at.board, screen: at.screen)
        }
    }

    func laserEnded(_ touch: UITouch) -> Bool {
        guard laserTouch == ObjectIdentifier(touch) else { return false }
        laserTouch = nil
        laserFinger = nil
        if let live, let boardId { live.laserRelease(boardId) }
        return true
    }

    // ── Bring everyone here (§7.2) and reactions (§7.5) ─────────────────

    func summon() {
        guard let engine, let live, let boardId, let size = engine.viewport else { return }
        if live.summon(boardId, view: viewOf(engine.camera, width: size.width, height: size.height)) {
            engine.showNotice(Strings.current.everyoneFollows)
        }
    }

    var canReact: Bool {
        guard let live, let boardId else { return false }
        return live.canReact(boardId)
    }

    /// The reaction button rests for REACTION_MIN_MS after a reaction.
    var reactionsResting: Bool {
        guard let live, let boardId else { return false }
        return live.reactionsResting(boardId)
    }

    func react(_ reaction: Reaction) {
        guard let live, let boardId else { return }
        _ = live.react(boardId, reaction)
        tick &+= 1
    }
}

/// A display link's target that does not keep its owner alive.
private final class GlideTarget: NSObject {
    let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func fire() { MainActor.assumeIsolated { action() } }
}
