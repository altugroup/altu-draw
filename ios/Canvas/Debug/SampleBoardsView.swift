// SPDX-License-Identifier: AGPL-3.0-or-later

#if DEBUG
import CanvasEngine
import SwiftUI

/// The scratch board of Debug builds, kept in a file between launches. It
/// belongs to no account and is never sent anywhere (`FileBoardStore`).
enum LocalCanvas {
    static let id = "local"
    static let title = "My board"
    static let store = FileBoardStore()

    static func open() -> BoardSession {
        var board = Board()
        do {
            if let stored = try store.load(id) { board = stored }
        } catch {
            NSLog("Altu Draw: the stored scratch board could not be read: \(error)")
        }
        return BoardSession(title: title, board: board, store: store, storeId: id)
    }
}

/// Debug builds started with `-sampleBoard <name>` skip the account and open
/// a bundled sample board directly (`local` is the scratch board); any other
/// value (`-sampleBoard list`) shows this list of them.
struct SampleBoardsView: View {
    @State private var open: SampleBoards.Loaded?
    @State private var showsLocal = false
    @State private var failure: String?
    private let entries = SampleBoards.all

    var body: some View {
        ZStack {
            Color(Tokens.Color.black).ignoresSafeArea()
            if showsLocal {
                BoardScreen(session: LocalCanvas.open()) { showsLocal = false }
            } else if let open {
                // A sample is a scratch copy: changes to it are not kept.
                BoardScreen(session: BoardSession(title: open.name, board: open.board, images: open.images)) { self.open = nil }
                    .id(open.name)
            } else {
                list
            }
        }
        .onAppear {
            guard open == nil, !showsLocal, let name = UserDefaults.standard.string(forKey: "sampleBoard") else { return }
            if name == LocalCanvas.id {
                showsLocal = true
            } else if let entry = SampleBoards.entry(named: name) {
                show(entry)
            }
        }
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("Boards")
                    .font(.canvas(size: Tokens.Font.Size.title, weight: .bold))
                    .foregroundStyle(Color(Tokens.Color.panelTextStrong))
                    .padding(.bottom, 4)
                    .accessibilityAddTraits(.isHeader)
                row(LocalCanvas.title, identifier: "local-canvas") { showsLocal = true }
                Text("Kept on this iPad between launches.")
                    .font(.canvas(size: Tokens.Font.Size.sm))
                    .foregroundStyle(Color(Tokens.Color.panelTextMuted))
                    .padding(.bottom, 16)
                Text("Sample boards")
                    .font(.canvas(size: Tokens.Font.Size.body, weight: .bold))
                    .foregroundStyle(Color(Tokens.Color.panelTextStrong))
                    .accessibilityAddTraits(.isHeader)
                Text("Debug build. These are the snapshots in fixtures/codec/boards; changes to them are not kept.")
                    .font(.canvas(size: Tokens.Font.Size.sm))
                    .foregroundStyle(Color(Tokens.Color.panelTextMuted))
                    .padding(.bottom, 8)
                if entries.isEmpty {
                    Text("No sample boards in this build.")
                        .font(.canvas(size: Tokens.Font.Size.sm))
                        .foregroundStyle(Color(Tokens.Color.panelTextMuted))
                        .accessibilityIdentifier("sample-boards-empty")
                }
                ForEach(entries) { entry in
                    row(entry.name, identifier: "sample-board-\(entry.name)") { show(entry) }
                }
                if let failure {
                    Text(failure)
                        .font(.canvas(size: Tokens.Font.Size.sm))
                        .foregroundStyle(Color(Tokens.Color.statusDangerText))
                        .accessibilityIdentifier("sample-board-error")
                }
            }
            .frame(maxWidth: 480, alignment: .leading)
            .padding(32)
            .frame(maxWidth: .infinity)
        }
    }

    private func row(_ title: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(.canvas(size: Tokens.Font.Size.body, weight: .medium))
                    .foregroundStyle(Color(Tokens.Color.panelTextStrong))
                Spacer()
                Image(CanvasIcon.chevronRight)
                    .resizable()
                    .frame(width: Tokens.Size.iconSmall, height: Tokens.Size.iconSmall)
                    .foregroundStyle(Color(Tokens.Color.panelTextMuted))
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: Tokens.Radius.control)
                    .fill(Color(Tokens.Color.panelBackground))
                    .strokeBorder(Color(Tokens.Color.panelBorder), lineWidth: 1)
            )
        }
        .accessibilityIdentifier(identifier)
    }

    private func show(_ entry: SampleBoards.Entry) {
        do {
            let loaded = try SampleBoards.load(entry)
            failure = loaded.missing.isEmpty ? nil : "\(entry.name): \(loaded.missing.count) picture(s) not in the bundle."
            open = loaded
        } catch {
            failure = "\(entry.name) could not be opened: \(error)"
        }
    }
}
#endif
