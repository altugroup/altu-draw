// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import SwiftUI

/// Others on the open board, kept fresh from the live channel (§6.1).
@MainActor
final class PresenceModel: ObservableObject {
    @Published private(set) var tick = 0
    private var unsubscribe: (() -> Void)?
    private weak var live: LiveSync?

    func attach(_ live: LiveSync?) {
        guard live !== self.live else { return }
        unsubscribe?()
        self.live = live
        unsubscribe = live?.subscribe { [weak self] in self?.tick &+= 1 }
    }

    deinit { unsubscribe?() }
}

/// The avatar stack in the board header (collaboration §6.1): up to five
/// circles, then "+n"; a press opens the people menu. Hidden when no one else is here.
struct PeopleStack: View {
    @ObservedObject var session: BoardSession
    @StateObject private var model = PresenceModel()
    @StateObject private var teachingModel = TeachingModel()
    private var strings: Strings { Strings.current }

    var body: some View {
        let _ = model.tick
        let _ = teachingModel.tick
        let stack = stackNow()
        HStack(spacing: Tokens.Size.toolbarGap) {
            if !stack.shown.isEmpty {
                // The reaction button, left of the stack (collaboration §7.5).
                if session.teaching.canReact { ReactButton(session: session) }
                Button { session.toggleMenu(.people) } label: {
                    HStack(spacing: -6) {
                        ForEach(stack.shown) { person in
                            ZStack {
                                InitialsAvatar(name: person.displayName.isEmpty ? strings.someone : person.displayName, colour: person.colour, size: 28)
                                    .overlay(Circle().stroke(Color(Tokens.Color.white), lineWidth: 2))
                                    .accessibilityIdentifier("presence-avatar")
                                // A reaction shows on the sender's avatar for REACTION_MS (collaboration §7.5).
                                if let id = session.link?.id, let reaction = session.link?.live?.reaction(id, userId: person.userId) {
                                    ReactionBubble(reaction: reaction)
                                }
                            }
                        }
                        if stack.more > 0 {
                            ZStack {
                                Text(strings.morePeople(stack.more))
                                    .font(.canvas(size: 11.52, weight: .heavy))
                                    .foregroundStyle(Color(Tokens.Color.panelText))
                                    .frame(width: 28, height: 28)
                                    .background(Circle().fill(Color(Tokens.Color.panelBackground)))
                                    .overlay(Circle().stroke(Color(Tokens.Color.white), lineWidth: 2))
                                    .accessibilityLabel(strings.morePeopleTitle(stack.more))
                                    .accessibilityIdentifier("presence-more")
                                // A bubble beyond the five avatars shown goes on the "+n" circle (§7.5).
                                if let hidden = moreBubble(stack.shown) { ReactionBubble(reaction: hidden) }
                            }
                        }
                    }
                    .frame(minHeight: Tokens.Size.toolbarButton)
                }
                .buttonStyle(PlainPress())
                .menuTrigger(.people)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(strings.peopleHere)
                .accessibilityIdentifier("presence-avatars")
            } else {
                // Something to appear, so the model attaches while no one else is here.
                Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
            }
        }
        .onAppear {
            model.attach(session.link?.live)
            teachingModel.attach(session.link?.live)
        }
    }

    private func moreBubble(_ shown: [PresencePerson]) -> Reaction? {
        guard let live = session.link?.live, let id = session.link?.id else { return nil }
        let everyone = avatarStack(live.others(id), selfUserId: live.userId, max: Int.max).shown
        let seen = Set(shown.map(\.userId))
        return everyone.lazy.filter { !seen.contains($0.userId) }.compactMap { live.reaction(id, userId: $0.userId) }.first
    }

    private func stackNow() -> (shown: [PresencePerson], more: Int) {
        guard let live = session.link?.live, let id = session.link?.id else { return ([], 0) }
        return avatarStack(live.others(id), selfUserId: live.userId)
    }
}

/// The people menu (§6.1): each person with their role and Go to, then
/// "Where is everyone" and "People with access".
struct PeopleMenu: View {
    @ObservedObject var session: BoardSession
    let onOverview: () -> Void
    @StateObject private var model = PresenceModel()
    private var strings: Strings { Strings.current }

    var body: some View {
        let _ = model.tick
        let live = session.link?.live
        let id = session.link?.id ?? ""
        let people = live.map { presencePeople($0.others(id)).filter { [userId = $0.userId] in $0.userId != userId } } ?? []
        VStack(alignment: .leading, spacing: 6) {
            Text(strings.peopleHere)
                .font(.canvas(size: ToolbarMetrics.triggerFont, weight: .bold))
                .foregroundStyle(Color(Tokens.Color.panelText))
            ForEach(people) { person in
                let view = live?.viewOf(id, userId: person.userId)
                HStack(spacing: 8) {
                    InitialsAvatar(name: person.displayName.isEmpty ? strings.someone : person.displayName, colour: person.colour, size: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(person.displayName.isEmpty ? strings.someone : person.displayName)
                            .font(.canvas(size: 14, weight: .semibold))
                        Text(strings.presenceRole(person.role)).font(.canvas(size: 12, weight: .regular)).opacity(0.7)
                    }
                    .foregroundStyle(Color(Tokens.Color.panelText))
                    Spacer(minLength: 12)
                    Button(strings.goTo) {
                        guard let view else { return }
                        session.teaching.boardPressed()
                        session.engine.centerOn(Point(x: view.x + view.w / 2, y: view.y + view.h / 2))
                        session.openMenu = nil
                    }
                    .font(.canvas(size: 13, weight: .bold))
                    .disabled(view == nil)
                    .accessibilityHint(view == nil ? strings.noView : "")
                    .accessibilityIdentifier("presence-go-to")
                    // Follow (collaboration §7.1): a viewer cannot lead.
                    if let live, live.canFollow(id, userId: person.userId) {
                        let followed = person.keys.contains(live.following ?? "")
                        Button(followed ? strings.stop : strings.follow) {
                            if followed { session.teaching.stopFromChip() } else { live.follow(id, userId: person.userId) }
                            session.openMenu = nil
                        }
                        .font(.canvas(size: 13, weight: .bold))
                        .accessibilityIdentifier(followed ? "presence-unfollow" : "presence-follow")
                    }
                    // Report user… and Block user (collaboration §13).
                    let name = person.displayName.isEmpty ? strings.someone : person.displayName
                    Button(strings.reportUserAction) {
                        session.openMenu = nil
                        SafetyModel.shared.ask(report: ReportTarget(kind: .user, boardId: id, userId: person.userId, name: name))
                    }
                    .font(.canvas(size: 13, weight: .bold))
                    .accessibilityIdentifier("presence-report")
                    Button(strings.blockUserAction) {
                        session.openMenu = nil
                        SafetyModel.shared.ask(block: person.userId, name: name)
                    }
                    .font(.canvas(size: 13, weight: .bold))
                    .foregroundStyle(Color(Tokens.Color.statusDangerText))
                    .accessibilityIdentifier("presence-block")
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("presence-person")
            }
            Divider()
            if let live, live.canTeach(id), !people.isEmpty {
                Button(strings.bringEveryone) {
                    session.teaching.summon()
                    session.openMenu = nil
                }
                .font(.canvas(size: 14, weight: .semibold))
                .accessibilityIdentifier("presence-bring-everyone")
            }
            Button(strings.whereIsEveryone) {
                session.openMenu = nil
                onOverview()
            }
            .font(.canvas(size: 14, weight: .semibold))
            .accessibilityIdentifier("presence-overview")
            Button(strings.peopleWithAccess) {
                session.openMenu = nil
                ShareModel.shared.sheet = ShareTarget(id: id, kind: .canvas, title: session.title)
            }
            .font(.canvas(size: 14, weight: .semibold))
            .accessibilityIdentifier("presence-people-with-access")
        }
        .modifier(PanelLook(minWidth: 260))
        .onAppear { model.attach(live) }
    }
}

/// "Where is everyone" (§6.1): a small map of the board with everyone's
/// view outlined; a tap goes there.
struct OverviewPanel: View {
    @ObservedObject var session: BoardSession
    let onClose: () -> Void
    @StateObject private var model = PresenceModel()
    private var strings: Strings { Strings.current }

    var body: some View {
        let _ = model.tick
        let live = session.link?.live
        let id = session.link?.id ?? ""
        let engine = session.engine
        let others = live.map { presencePeople($0.others(id)).filter { [userId = $0.userId] in $0.userId != userId } } ?? []
        let views: [(PresencePerson, BoardView)] = others.compactMap { p in live?.viewOf(id, userId: p.userId).map { (p, $0) } }
        let mine = engine.viewport.map { viewOf(engine.camera, width: $0.width, height: $0.height) }
        let map = overviewCamera(content: contentBounds(engine.board.content), views: views.map(\.1) + (mine.map { [$0] } ?? []))
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(strings.whereIsEveryone).font(.canvas(size: ToolbarMetrics.triggerFont, weight: .bold))
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).frame(width: 32, height: 32).contentShape(Rectangle())
                }
                    .buttonStyle(PlainPress())
                    .accessibilityLabel(strings.close)
                    .accessibilityIdentifier("presence-overview-close")
            }
            .foregroundStyle(Color(Tokens.Color.panelText))
            Canvas { context, _ in
                guard let map else { return }
                func rect(_ v: BoardView) -> CGRect {
                    let p = toScreen(map, Point(x: v.x, y: v.y))
                    return CGRect(x: p.x, y: p.y, width: v.w * map.zoom, height: v.h * map.zoom)
                }
                if let content = contentBounds(engine.board.content) {
                    let r = rect(BoardView(x: content.minX, y: content.minY, w: content.maxX - content.minX, h: content.maxY - content.minY))
                    context.fill(Path(r), with: .color(Color(Tokens.Color.panelText).opacity(0.12)))
                }
                if let mine { context.stroke(Path(rect(mine)), with: .color(Color(Tokens.Color.panelText)), style: StrokeStyle(lineWidth: 1, dash: [3, 2])) }
                for (person, view) in views {
                    context.stroke(Path(rect(view)), with: .color(Color(presenceColour(person.colour))), lineWidth: 1.5)
                }
            }
            .frame(width: OVERVIEW_WIDTH, height: OVERVIEW_HEIGHT)
            .background(RoundedRectangle(cornerRadius: 4).fill(Color(Tokens.Color.white)))
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { tap in
                guard let map else { return }
                engine.centerOn(toBoard(map, Point(x: Double(tap.location.x), y: Double(tap.location.y))))
            })
            .accessibilityIdentifier("presence-overview-map")
            Text(strings.overviewHint).font(.canvas(size: 12, weight: .regular)).foregroundStyle(Color(Tokens.Color.panelText)).opacity(0.7)
        }
        .modifier(PanelLook(width: OVERVIEW_WIDTH + 2 * (ToolbarMetrics.panelPadding + ToolbarMetrics.border)))
        .onAppear { model.attach(live) }
    }
}
