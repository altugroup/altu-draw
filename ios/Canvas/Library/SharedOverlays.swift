// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import SwiftUI

/// What sharing puts over any page: the share dialog, the profile prompt,
/// "You need access" and the other link pages, "no longer have access", and
/// a toast (spec/collaboration.md §1.4, §1.6, §8.1).
struct SharedOverlays: View {
    @ObservedObject private var share = ShareModel.shared
    @ObservedObject private var model = AppModel.shared
    @ObservedObject private var safety = SafetyModel.shared
    private var strings: Strings { Strings.current }

    var body: some View {
        ZStack {
            if let problem = share.problem { linkPage(problem) }
            if share.lost != nil {
                NoticePage(title: strings.lostTitle, text: strings.lostText, link: strings.allBoards) {
                    share.lost = nil
                    model.route = .home
                }
                .accessibilityIdentifier("access-lost")
            }
            if let target = share.sheet { ShareDialog(target: target) { share.sheet = nil } }
            if share.askingProfile { ProfilePrompt() }
            // Reporting and blocking (§13), above the share dialog they may open from.
            if let report = safety.report { ReportSheet(target: report).id(report.id) }
            if let ask = safety.blockAsk { BlockConfirm(target: ask) }
            if let toast = share.toast {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.canvas(size: Tokens.Font.Size.body, weight: .bold))
                        .foregroundStyle(Color(Tokens.Color.white))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(Color(Tokens.Color.brandNavy)))
                        .shadow(Tokens.Shadow.panel)
                        .accessibilityIdentifier("share-toast")
                }
                .padding(.bottom, 40)
                .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder
    private func linkPage(_ problem: LinkOutcome) -> some View {
        let close = {
            share.problem = nil
            model.route = .home
        }
        Group {
            switch problem {
            case .paused: NoticePage(title: strings.pausedTitle, text: strings.pausedText, link: strings.allBoards, action: close)
            case .full: NoticePage(title: strings.fullTitle, text: strings.fullText(30), link: strings.allBoards, action: close)
            case .disabled: NoticePage(title: strings.needAccessTitle, text: strings.disabledText, link: strings.allBoards, action: close)
            case .offline: NoticePage(title: strings.offlineTitle, text: strings.offlineText, link: strings.allBoards, action: close)
            default: NoticePage(title: strings.needAccessTitle, text: strings.needAccessText, link: strings.allBoards, action: close)
            }
        }
        .accessibilityIdentifier("link-problem")
    }
}

/// "How should others see you?" (§1.4 step 2, §2.1): a display name of 1–40
/// characters and one of the eight presence colours.
struct ProfilePrompt: View {
    @ObservedObject private var share = ShareModel.shared
    @State private var name: String
    @State private var colour: Int
    @State private var saving = false
    /// From Settings → "Name others see" (§2.1): the current profile, and what
    /// closes the dialog; nil for the prompt before sharing or opening a share.
    private let onDone: (() -> Void)?
    private var strings: Strings { Strings.current }

    init(editing: Profile? = nil, onDone: (() -> Void)? = nil) {
        _name = State(initialValue: editing?.displayName ?? "")
        _colour = State(initialValue: editing?.colour ?? defaultColour(AppModel.shared.state.user?.id ?? ""))
        self.onDone = onDone
    }

    private func cancel() {
        if let onDone { onDone() } else { share.cancelProfile() }
    }

    var body: some View {
        LibraryModal(title: strings.profileTitle, identifier: "profile-dialog", onClose: cancel) {
            VStack(alignment: .leading, spacing: 12) {
                Text(strings.displayName)
                    .font(.canvas(size: 13, weight: .bold))
                    .foregroundStyle(Color(LibraryMetrics.inkSoft))
                FocusedField(text: $name, placeholder: strings.displayName, label: strings.displayName, identifier: "profile-name") { submit() }
                    .frame(height: 40)
                    .padding(.horizontal, 10)
                    .background(RoundedRectangle(cornerRadius: Tokens.Radius.control).strokeBorder(Color(LibraryMetrics.line), lineWidth: 1))
                HStack(spacing: 10) {
                    ForEach(0..<8, id: \.self) { index in
                        Button { colour = index } label: {
                            Circle()
                                .fill(Color(presenceColour(index)))
                                .frame(width: 28, height: 28)
                                .overlay(Circle().strokeBorder(Color(LibraryMetrics.ink), lineWidth: colour == index ? 3 : 0))
                        }
                        .buttonStyle(PlainPress())
                        .accessibilityIdentifier("profile-colour-\(index)")
                        .accessibilityValue(colour == index ? "selected" : "")
                    }
                }
                DialogActions {
                    LibraryButton(kind: .secondary, title: strings.cancel, identifier: "profile-cancel", action: cancel)
                    LibraryButton(kind: .primary, title: strings.continueLabel, identifier: "profile-continue", action: submit)
                        .disabled(cleanDisplayName(name) == nil || saving)
                }
            }
        }
    }

    private func submit() {
        guard cleanDisplayName(name) != nil, !saving else { return }
        saving = true
        Task {
            if let onDone {
                if let account = AppModel.shared.account, let clean = cleanDisplayName(name) {
                    do {
                        try await account.saveProfile(Profile(displayName: clean, colour: colour))
                        onDone()
                    } catch {
                        share.show(strings.shareFailed)
                    }
                }
            } else {
                _ = await share.saveProfile(name, colour)
            }
            saving = false
        }
    }
}

/// The eight presence colours: until `collab.colours` is in the tokens
/// (phase 2), the first eight of `ink.palette` that are not black or white (§2.1).
func presenceColour(_ index: Int) -> RGBA {
    let palette = Tokens.Ink.palette.filter { !["#ffffff", "#000000"].contains($0.lowercased()) }.prefix(8).compactMap { RGBA(hex: $0) }
    guard !palette.isEmpty else { return Tokens.Color.brandLavender }
    return palette[((index % palette.count) + palette.count) % palette.count]
}

/// The text colour on a presence colour: ink navy on the light ones (lime,
/// lavender, the yellows), where white would fall under 3:1, else white.
/// The twin of `inkOn` in web/src/app/_components/share/PresenceLayer.tsx.
func presenceInk(_ colour: RGBA) -> RGBA {
    func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
    let luminance = 0.2126 * linear(colour.red) + 0.7152 * linear(colour.green) + 0.0722 * linear(colour.blue)
    return luminance > 0.3 ? Tokens.Color.brandNavy : Tokens.Color.white
}

/// A round avatar with someone's initials in their colour (§2.1).
struct InitialsAvatar: View {
    let name: String?
    let colour: Int?
    var size = 24.0

    var body: some View {
        Text(initials(name ?? "?"))
            .font(.canvas(size: size * 0.42, weight: .bold))
            .foregroundStyle(Color(presenceInk(presenceColour(colour ?? 0))))
            .frame(width: size, height: size)
            .background(Circle().fill(Color(presenceColour(colour ?? 0))))
            .accessibilityHidden(true)
    }
}

/// The people mark on the owner's shared cards: a people icon and how many
/// have access of their own (collaboration §1.9).
struct SharedBadge: View {
    let people: Int
    private var strings: Strings { Strings.current }

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "person.2.fill").font(.system(size: 10, weight: .semibold))
            if people > 0 { Text("\(people)").font(.canvas(size: 11.52, weight: .heavy)) }
        }
        .foregroundStyle(Color(LibraryMetrics.ink))
        .padding(.horizontal, 7)
        .frame(minHeight: 22)
        .background(Capsule().fill(Color(Tokens.Color.white)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(strings.sharedPeople(people))
        .accessibilityIdentifier("shared-badge")
    }
}
