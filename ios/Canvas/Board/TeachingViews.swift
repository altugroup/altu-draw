// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import SwiftUI

/// "Following {name} · Stop" while following, and "{n} following you"
/// while leading, under the toolbar (collaboration §7.1).
struct FollowChip: View {
    @ObservedObject var teaching: BoardTeaching
    private var strings: Strings { Strings.current }

    var body: some View {
        VStack(spacing: 6) {
            if let name = teaching.followingName {
                HStack(spacing: 10) {
                    Text(strings.following(name) + " ·")
                        .font(.canvas(size: ToolbarMetrics.triggerFont, weight: .semibold))
                        .accessibilityIdentifier("follow-chip-label")
                    Button(strings.stop) { teaching.stopFromChip() }
                        .font(.canvas(size: ToolbarMetrics.triggerFont, weight: .bold))
                        .accessibilityIdentifier("follow-stop")
                }
                .modifier(ChipStyle())
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("follow-chip")
            }
            if teaching.followers > 0 {
                Text(strings.followingYou(teaching.followers))
                    .font(.canvas(size: ToolbarMetrics.triggerFont, weight: .semibold))
                    .modifier(ChipStyle())
                    .accessibilityIdentifier("leader-chip")
            }
        }
    }
}

private struct ChipStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .foregroundStyle(Color(Tokens.Color.panelTextStrong))
            .padding(.horizontal, 14)
            .frame(minHeight: Tokens.Size.toolbarButton)
            .background(
                Capsule().fill(Color(Tokens.Color.panelBackground)).strokeBorder(Color(Tokens.Color.panelBorder), lineWidth: 1)
            )
            .shadow(Tokens.Shadow.panel)
    }
}

/// The reaction button (§7.5): left of the avatar stack while the audience
/// topic is joined and teaching is on; this device's own reaction shows on
/// it for REACTION_MS. A press opens the four reactions.
struct ReactButton: View {
    @ObservedObject var session: BoardSession
    @StateObject private var model = TeachingModel()
    private var strings: Strings { Strings.current }

    var body: some View {
        let _ = model.tick
        let own = session.link.flatMap { link in link.live?.ownReaction(link.id) }
        ZStack {
            Button { session.toggleMenu(.react) } label: {
                IconGlyph(icon: .smile)
                    .foregroundStyle(Color(Tokens.Color.panelText))
                    .frame(width: Tokens.Size.toolbarButton, height: Tokens.Size.toolbarButton)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlainPress())
            .menuTrigger(.react)
            .accessibilityLabel(strings.react)
            .accessibilityIdentifier("react-button")
            if let own { ReactionBubble(reaction: own, identifier: "own-reaction").allowsHitTesting(false) }
        }
        .onAppear { model.attach(session.link?.live) }
    }
}

/// The four reactions 👍 ❓ 🎉 ✋, for everyone on the board, viewers too;
/// at most one per REACTION_MIN_MS (the buttons rest in between).
struct ReactMenu: View {
    @ObservedObject var session: BoardSession
    @StateObject private var model = TeachingModel()
    private var strings: Strings { Strings.current }

    var body: some View {
        let _ = model.tick
        let resting = session.teaching.reactionsResting
        HStack(spacing: 6) {
            ForEach(Reaction.allCases, id: \.self) { reaction in
                Button {
                    session.teaching.react(reaction)
                    session.openMenu = nil
                } label: {
                    Text(reaction.emoji).font(.system(size: 22)).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(PlainPress())
                .disabled(resting)
                .opacity(resting ? 0.4 : 1)
                .accessibilityLabel(strings.reactionName(reaction))
                .accessibilityIdentifier("react-\(reaction.rawValue)")
            }
        }
        .modifier(PanelLook(minWidth: 0))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(strings.react)
        .accessibilityIdentifier("reactions")
        .onAppear { model.attach(session.link?.live) }
    }
}

/// A reaction's bubble on an avatar, for REACTION_MS (§7.5).
struct ReactionBubble: View {
    let reaction: Reaction
    var identifier = "reaction-bubble"

    var body: some View {
        Text(reaction.emoji)
            .font(.system(size: 14))
            .padding(3)
            .background(Circle().fill(Color(Tokens.Color.white)))
            .shadow(radius: 1)
            .offset(x: 10, y: 14)
            .transition(.scale.combined(with: .opacity))
            .accessibilityLabel(Strings.current.reactionName(reaction))
            .accessibilityIdentifier(identifier)
    }
}

/// Refreshes a view when lasers, pings or reactions change.
@MainActor
final class TeachingModel: ObservableObject {
    @Published private(set) var tick = 0
    private var unsubscribe: (() -> Void)?
    private weak var live: LiveSync?

    func attach(_ live: LiveSync?) {
        guard live !== self.live else { return }
        unsubscribe?()
        self.live = live
        unsubscribe = live?.subscribeTeaching { [weak self] in self?.tick &+= 1 }
    }

    deinit { unsubscribe?() }
}
