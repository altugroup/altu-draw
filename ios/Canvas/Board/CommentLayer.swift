// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import SwiftUI

/// Comment pins (collaboration §7.6.5) over the board: a marker per thread
/// at its anchor (resolved ones only with "Show resolved comments" on), the
/// draft pin and its composer while the Comment tool places one, and the
/// open thread beside its pin. Pins are buttons over the board, so a press
/// on one never reaches a tool. Nothing here is drawn into the board, so
/// exports never see it. The twin of the web's share/CommentLayer.tsx.
struct CommentLayer: View {
    @ObservedObject var session: BoardSession
    @ObservedObject var comments: BoardComments
    let size: CGSize

    var body: some View {
        let _ = comments.tick
        let camera = session.engine.camera
        let writable = !session.readOnly
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            ForEach(comments.shown, id: \.root.id) { thread in
                if let anchor = thread.root.d.anchor {
                    let at = screen(camera, anchor)
                    if at.x > -40, at.y > -40, at.x < size.width + 40, at.y < size.height + 40 {
                        CommentPin(comments: comments, thread: thread).position(pinCentre(at))
                    }
                }
            }
            if let draft = comments.draft, let store = comments.store {
                let at = screen(camera, draft)
                PinShape()
                    .fill(Color(presenceColour(store.selfColour ?? 0)))
                    .overlay(PinShape().stroke(Color.white, style: StrokeStyle(lineWidth: 2, dash: [3, 2])))
                    .frame(width: 28, height: 28)
                    .position(pinCentre(at))
                    .accessibilityIdentifier("comment-draft")
                CommentField(
                    label: Strings.current.comment, placeholder: Strings.current.composer, submit: Strings.current.post, testId: "comment-composer",
                    onCancel: { comments.cancelDraft() }, onSubmit: { comments.post($0) }
                )
                .modifier(CommentPanel())
                .offset(beside(at))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("comment-composer")
            }
            if let id = comments.openThread, let thread = comments.shown.first(where: { $0.root.id == id }), let anchor = thread.root.d.anchor {
                ThreadPopover(comments: comments, thread: thread, writable: writable)
                    .offset(beside(screen(camera, anchor)))
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    private func screen(_ camera: Camera, _ point: Point) -> CGPoint {
        let p = toScreen(camera, point)
        return CGPoint(x: p.x, y: p.y)
    }

    /// The pin's point is its bottom-left tip (the web's 14 14 14 2 corners).
    private func pinCentre(_ at: CGPoint) -> CGPoint { CGPoint(x: at.x + 14, y: at.y - 14) }

    /// Where a popover beside a pin goes: to its right, inside the board.
    private func beside(_ pin: CGPoint) -> CGSize {
        let x = pin.x + 34 + 300 > size.width ? max(8, pin.x - 310) : pin.x + 34
        let y = min(max(8, pin.y - 28), max(8, size.height - 320))
        return CGSize(width: x, height: y)
    }
}

/// The pin's outline: a rounded square with a sharp bottom-left corner.
struct PinShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path(roundedRect: rect, cornerRadii: RectangleCornerRadii(topLeading: 14, bottomLeading: 2, bottomTrailing: 14, topTrailing: 14))
    }
}

private struct CommentPin: View {
    @ObservedObject var comments: BoardComments
    let thread: CommentThread

    var body: some View {
        let author = comments.store?.author(thread.root.d.author) ?? AuthorShown(colour: nil, kind: .former, name: nil)
        let name = comments.name(author)
        Button { comments.open(thread.root.id) } label: {
            Text(comments.mark(author))
                .font(.system(size: 11, weight: .heavy))
                .foregroundStyle(comments.ink(author))
                .frame(width: 28, height: 28)
                .background(PinShape().fill(comments.colour(author)))
                .overlay(PinShape().stroke(Color.white, lineWidth: 2))
                .overlay(alignment: .topTrailing) {
                    if !thread.replies.isEmpty {
                        Text("\(thread.replies.count)")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 4)
                            .frame(minWidth: 16, minHeight: 16)
                            .background(Capsule().fill(Color(red: 1, green: 59 / 255, blue: 48 / 255)))
                            .offset(x: 8, y: -6)
                            .accessibilityLabel(Strings.current.replies(thread.replies.count))
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if thread.resolved { Text("✓").font(.system(size: 11)).offset(x: 6, y: 4) }
                }
                .opacity(thread.resolved ? 0.5 : 1)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlainPress())
        .accessibilityLabel(Strings.current.commentBy(name))
        .accessibilityIdentifier("comment-pin")
        .accessibilityValue(thread.resolved ? "resolved" : "")
    }
}

/// The white card the composer and threads sit on.
private struct CommentPanel: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(10)
            .frame(width: 300, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(Tokens.Color.panelBorder), lineWidth: 1))
            .shadow(Tokens.Shadow.panel)
            .foregroundStyle(Color(red: 0x1d / 255, green: 0x1d / 255, blue: 0x27 / 255))
    }
}

/// A text field with the over-limit note; posts with its button or ⌘↩.
private struct CommentField: View {
    var initial = ""
    let label: String
    let placeholder: String
    let submit: String
    let testId: String
    var onCancel: (() -> Void)?
    let onSubmit: (String) -> Bool
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        let over = commentCharsOver(text)
        let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        VStack(alignment: .leading, spacing: 6) {
            TextField(placeholder, text: $text, axis: .vertical)
                .lineLimit(2...8)
                .font(.system(size: 14))
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).stroke(Color(Tokens.Color.panelBorder), lineWidth: 1))
                .focused($focused)
                .accessibilityLabel(label)
                .accessibilityIdentifier("\(testId)-field")
            if over > 0 {
                Text(Strings.current.tooLong(over)).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.red)
            }
            HStack(spacing: 8) {
                Button(submit) { send(empty: empty, over: over) }
                    .font(.system(size: 13, weight: .bold))
                    .disabled(empty || over > 0)
                    .keyboardShortcut(.return, modifiers: .command)
                    .accessibilityIdentifier("\(testId)-submit")
                if let onCancel {
                    Button(Strings.current.commentCancel, action: onCancel)
                        .font(.system(size: 13, weight: .semibold))
                        .keyboardShortcut(.escape, modifiers: [])
                        .accessibilityIdentifier("\(testId)-cancel")
                }
            }
        }
        .onAppear {
            text = initial
            focused = true
        }
    }

    private func send(empty: Bool, over: Int) {
        guard !empty, over == 0 else { return }
        if onSubmit(text) { text = "" }
    }
}

private struct ThreadPopover: View {
    @ObservedObject var comments: BoardComments
    let thread: CommentThread
    let writable: Bool

    var body: some View {
        let strings = Strings.current
        let store = comments.store
        let author = store?.author(thread.root.d.author) ?? AuthorShown(colour: nil, kind: .former, name: nil)
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(strings.comment).font(.system(size: 14, weight: .bold))
                    Spacer()
                    Button(strings.commentClose) { comments.open(nil) }
                        .font(.system(size: 13, weight: .semibold))
                        .accessibilityIdentifier("comment-close")
                }
                ForEach(Array(([thread.root] + thread.replies).enumerated()), id: \.element.id) { index, comment in
                    CommentItem(comments: comments, comment: comment, isRoot: index == 0, resolved: thread.resolved, writable: writable)
                }
                if store?.allowed(.reply, writable: writable) == true {
                    CommentField(
                        label: strings.reply, placeholder: strings.replyPlaceholder, submit: strings.reply, testId: "comment-reply",
                        onSubmit: { store?.reply(thread.root.id, $0) != nil }
                    )
                }
            }
        }
        .frame(maxHeight: 460)
        .fixedSize(horizontal: false, vertical: true)
        .modifier(CommentPanel())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(strings.commentBy(comments.name(author)))
        .accessibilityIdentifier("comment-thread")
    }
}

private struct CommentItem: View {
    @ObservedObject var comments: BoardComments
    let comment: CommentRecord
    let isRoot: Bool
    let resolved: Bool
    let writable: Bool
    @State private var editing = false
    @State private var confirming = false

    var body: some View {
        let strings = Strings.current
        let store = comments.store
        let author = store?.author(comment.d.author) ?? AuthorShown(colour: nil, kind: .former, name: nil)
        let name = comments.name(author)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(comments.mark(author))
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundStyle(comments.ink(author))
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(comments.colour(author)))
                Text(name).font(.system(size: 13, weight: .bold)).accessibilityIdentifier("comment-author")
                Text(when(comment.d.at) + (comment.d.edited ? " \(strings.edited)" : ""))
                    .font(.system(size: 12)).opacity(0.6)
            }
            if editing {
                CommentField(
                    initial: comment.d.text, label: strings.commentEdit, placeholder: strings.composer, submit: strings.commentSave,
                    testId: "comment-edit", onCancel: { editing = false },
                    onSubmit: { text in
                        let ok = store?.edit(comment.id, text) == true
                        if ok { editing = false }
                        return ok
                    }
                )
            } else {
                Text(comment.d.text).font(.system(size: 14)).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("comment-text")
            }
            if confirming {
                HStack(spacing: 8) {
                    Text(strings.confirmDeleteThread).font(.system(size: 13))
                    Button(strings.deleteThread) {
                        confirming = false
                        store?.remove(comment.id)
                        comments.open(nil)
                    }
                    .foregroundStyle(Color.red)
                    .accessibilityIdentifier("comment-confirm-delete")
                    Button(strings.commentCancel) { confirming = false }
                }
                .font(.system(size: 13, weight: .semibold))
            } else if !editing {
                HStack(spacing: 10) {
                    if isRoot && can(.resolve) {
                        Button(resolved ? strings.reopen : strings.resolve) { store?.setResolved(comment.id, !resolved) }
                            .accessibilityIdentifier("comment-resolve")
                    }
                    if can(.edit) {
                        Button(strings.commentEdit) { editing = true }.accessibilityIdentifier("comment-edit")
                    }
                    if can(.delete) {
                        Button(isRoot ? strings.deleteThread : strings.commentDelete) {
                            if isRoot { confirming = true } else { store?.remove(comment.id) }
                        }
                        .foregroundStyle(Color.red)
                        .accessibilityIdentifier("comment-delete")
                    }
                    // Report comment… (collaboration §13.1): someone else's comment on a shared board.
                    if let store, let board = store.boardId, store.canReport(author: comment.d.author) {
                        Button(strings.reportCommentAction) {
                            let user = store.authorUserId(comment.d.author)
                            SafetyModel.shared.ask(report: ReportTarget(
                                kind: .comment, boardId: board, itemId: comment.id, userId: user, name: user == nil ? nil : name
                            ))
                        }
                        .accessibilityIdentifier("comment-report")
                    }
                }
                .font(.system(size: 13, weight: .semibold))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(isRoot ? "comment-root" : "comment-reply")
    }

    private func can(_ action: CommentAction) -> Bool {
        comments.store?.allowed(action, writable: writable, author: comment.d.author) == true
    }

    /// "now", "{n} min", "{n} h", then the date (§7.6.5).
    private func when(_ at: Int) -> String {
        let strings = Strings.current
        let minutes = Int(floor((Date().timeIntervalSince1970 * 1000 - Double(at)) / 60_000))
        if minutes < 1 { return strings.justNow }
        if minutes < 60 { return strings.minutesAgo(minutes) }
        if minutes / 60 < 24 { return strings.hoursAgo(minutes / 60) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: strings.lang == .sv ? "sv_SE" : "en_GB")
        formatter.setLocalizedDateFormatFromTemplate("d MMM yyyy")
        return formatter.string(from: Date(timeIntervalSince1970: Double(at) / 1000))
    }
}
