// SPDX-License-Identifier: AGPL-3.0-or-later

#if DEBUG
import CanvasEngine
import CanvasStore
import SwiftUI
import UIKit

/// The account side of the UI-test bridge (see `UITestBridge`). Debug only.
///
/// - Launch environment `UITEST_SESSION` (JSON of a `StoredSession`) signs
///   the app in as if the code had just been typed: the tests sign in through
///   the API once and hand the session over, so each test does not need an
///   email. `UITEST_OFFLINE=1` starts with the network cut.
/// - With `-uiTestBridge YES`, two controls in the bottom-left corner:
///   **account-script** takes ops separated by ";" and **account-run** runs
///   them (its value counts the runs): `offline on|off` cuts or restores the
///   app's line to the server, `sync` does what coming to the front does,
///   `timer` what the 30 s timer does, `open <id>` opens a board by id,
///   `home` goes to the library, `lang en|sv` sets the language,
///   `plan-notice` asks for the paywall as a plan limit does, `settings
///   [export|delete]` opens Settings and `close` closes it and the paywall,
///   `billing` reads the plan again, `store …` drives the tests' App Store
///   (`TestStorefront`), `put-file` caches a picture, `stray`
///   leaves files and a setting behind for the sign-out checks, and
///   `copy-board` puts something of the app's own type on the pasteboard.
/// - **account-dump**'s value is JSON: who is signed in, what is waiting,
///   the library as this device has it, and what the device keeps (files,
///   settings, the Keychain item, the pasteboard) for the sign-out checks.
enum DebugSession {
    static func adoptIfAsked() {
        let environment = ProcessInfo.processInfo.environment
        if let text = environment["UITEST_SESSION"], let session = try? JSONDecoder().decode(StoredSession.self, from: Data(text.utf8)) {
            KeychainSessionStorage.shared.save(session)
        }
    }

    static var startsOffline: Bool { ProcessInfo.processInfo.environment["UITEST_OFFLINE"] == "1" }

    @MainActor
    static func run(_ script: String) {
        let model = AppModel.shared
        for op in script.split(separator: ";") {
            let words = op.split(separator: " ").map(String.init)
            guard let name = words.first else { continue }
            switch name {
            case "offline":
                model.transport.offline = words.count > 1 && words[1] == "on"
            case "sync":
                model.front()
            case "timer":
                Task { await model.account?.sync(.timer) }
            case "open":
                if words.count > 1 { model.route = .board(words[1]) }
            case "home":
                model.route = .home
            case "shared":
                // The Shared with me page, or a shared folder (collaboration §1.9).
                model.route = .shared(folder: words.count > 1 ? words[1] : nil)
            case "link":
                // A board or folder link, as a universal link would open it (§1.4).
                if words.count > 1, let url = URL(string: words[1]) { ShareModel.shared.open(url) }
            case "shares":
                Task { await model.account?.refreshShares() }
            case "lang":
                if words.count > 1, let lang = Lang(rawValue: words[1]) { model.setLang(lang) }
            case "plan-notice":
                model.openPaywall(.canvases)
            case "settings":
                model.openSettings(words.count > 1 && words[1] == "export" ? .export : words.count > 1 && words[1] == "delete" ? .delete : .account)
            case "close":
                model.settings = nil
                model.paywall = nil
            case "billing":
                // What coming to the front does for the plan, and nothing else.
                Task { try? await model.account?.billing.refresh() }
            case "put-file":
                // A picture in the device's cache that no board uses (the sign-out checks).
                _ = try? model.account?.files.put(Data([1, 2, 3]), format: .png, width: 1, height: 1)
            case "store":
                // The tests' App Store (TestStorefront).
                guard let store = TestStorefront.current, words.count > 1 else { break }
                switch words[1] {
                case "mode": store.mode = words.count > 2 ? TestStorefront.Mode(rawValue: words[2]) ?? .normal : .normal
                case "approve": store.approve()
                case "clear": store.clear()
                default: break
                }
            case "stray":
                // What earlier versions, or anything else, might have left behind.
                UserDefaults.standard.set("x", forKey: "altu-draw.stray")
                let files = FileManager.default
                for folder in [FileManager.SearchPathDirectory.cachesDirectory, .documentDirectory] {
                    try? Data("x".utf8).write(to: files.urls(for: folder, in: .userDomainMask)[0].appendingPathComponent("stray.txt"))
                }
                try? Data("x".utf8).write(to: files.temporaryDirectory.appendingPathComponent("stray.txt"))
            case "copy-board":
                UIPasteboard.general.setItems([[BoardSurfaceView.selectionType: Data("{}".utf8)]])
            default: break
            }
        }
    }

    @MainActor
    static func dump() -> String {
        let model = AppModel.shared
        let state = model.state
        let files = FileManager.default
        let support = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        func names(_ url: URL) -> [String] { ((try? files.contentsOfDirectory(atPath: url.path)) ?? []).sorted() }
        /// Every file under a folder, as "path size".
        func sizes(_ url: URL) -> [String] {
            (files.enumerator(atPath: url.path)?.allObjects as? [String] ?? []).compactMap { path in
                let attributes = try? files.attributesOfItem(atPath: url.appendingPathComponent(path).path)
                guard attributes?[.type] as? FileAttributeType == .typeRegular else { return nil }
                return "\(path) \((attributes?[.size] as? NSNumber)?.intValue ?? 0)"
            }.sorted()
        }
        var route = "library"
        var routeId = ""
        switch model.route {
        case .library(let folder, let trash):
            route = trash ? "trash" : "library"
            routeId = folder ?? ""
        case .board(let id):
            route = "board"
            routeId = id
        case .shared(let folder):
            route = "shared"
            routeId = folder ?? ""
        }
        let library = model.account?.library
        let defaults = Bundle.main.bundleIdentifier.flatMap { UserDefaults.standard.persistentDomain(forName: $0) } ?? [:]
        let out: [String: Any] = [
            "ready": state.ready, "accountReady": state.accountReady, "sessionEnded": state.sessionEnded,
            "user": state.user?.id ?? "", "email": state.user?.email ?? "", "device": model.account?.device ?? "",
            "pending": state.pending, "failed": state.failed, "blocked": state.blocked.map { "\($0)" } ?? "",
            "unsaved": model.account?.boards.unsaved ?? false, "route": route, "routeId": routeId, "synced": library?.synced ?? false, "offline": model.transport.offline,
            "items": (library?.getItems() ?? []).map { ["id": $0.id, "kind": $0.kind.rawValue, "name": $0.name, "parent": $0.parentId ?? ""] },
            "trash": (library?.getTrash() ?? []).map { ["id": $0.id, "name": $0.name, "inside": $0.inside] },
            "stickers": model.account?.stickers.list().map(\.number) ?? [],
            "billing": state.billing.map {
                [
                    "enabled": $0.billing_enabled, "entitled": $0.entitled, "max": $0.limits.max_canvases ?? -1, "source": $0.source ?? "",
                    "status": $0.status ?? "", "product": $0.product_id ?? "", "readOnly": ($0.read_only_canvases ?? []).sorted(),
                ] as [String: Any]
            } ?? [:],
            "paywall": model.paywall?.rawValue ?? "",
            "settings": model.settings.map { "\($0)" } ?? "",
            "lang": model.lang.rawValue,
            "failedCodes": model.account?.outbox.failedEntries().map { $0.code ?? "" } ?? [],
            "liveCanvases": library?.liveCanvases() ?? 0,
            // Shared boards and folders (collaboration §1.9).
            "sharing": [
                "on": ShareModel.shared.on,
                "entries": (model.account?.shared.entries ?? []).map {
                    ["id": $0.nodeId, "kind": $0.kind.rawValue, "title": $0.title, "role": $0.role.rawValue, "state": $0.state, "new": $0.isNew]
                },
                "owned": model.account?.shared.ownedCounts ?? [:],
                "sheet": ShareModel.shared.sheet?.id ?? "",
                "problem": ShareModel.shared.problem.map { "\($0)" } ?? "",
                "lost": ShareModel.shared.lost ?? "",
                "profile": model.account?.profile?.displayName ?? "",
                "live": model.account?.live.state.map { "\($0)" } ?? "",
                "peers": model.account?.live.peerCount ?? 0,
            ] as [String: Any],
            // The last export, while its file is still on the device.
            "export": ExportRunner.shared.file?.path ?? "",
            "exporting": ExportRunner.shared.progress != nil,
            // The App Store side (the StoreKit test session in the UI tests).
            "store": [
                "busy": PurchaseStore.shared.busy.map { "\($0)" } ?? "", "load": "\(PurchaseStore.shared.load)",
                "message": PurchaseStore.shared.message.map { "\($0)" } ?? "", "trial": PurchaseStore.shared.trialEligible,
                "managed": TestStorefront.current?.managed ?? -1, "transactions": TestStorefront.current?.transactions ?? -1,
            ] as [String: Any],
            "look": LookProbe.notes.filter { $0.key.hasPrefix("plan-") },
            // The picture `put-file` caches.
            "putFile": model.account?.files.cached("039058c6f2c0cb492c533b0a4d14ef77cc0f78abccced5287d84a1a2011cfb81") != nil,
            "tmp": names(files.temporaryDirectory),
            "webBase": AppConfig.webBaseURL?.absoluteString ?? "",
            // Sign in with Apple / Google (TestSocialProvider.swift).
            "social": [
                "authorize": DebugSocial.shared.lastAuthorizeURL, "hashedNonce": DebugSocial.shared.lastHashedNonce,
                "nonceMatched": DebugSocial.shared.nonceMatched.map { $0 ? "yes" : "no" } ?? "",
                "deleteBody": DebugSocial.shared.deleteBody ?? [:],
                "deleteBodies": DebugSocial.shared.deleteBodies,
                "providers": AppConfig.authProviders.map(\.rawValue),
                "identities": (model.identities ?? []).map { ["provider": $0.provider, "email": $0.email] },
            ] as [String: Any],
            // What the device keeps.
            "accounts": names(support.appendingPathComponent("Accounts")),
            "support": names(support),
            "caches": names(files.urls(for: .cachesDirectory, in: .userDomainMask)[0]),
            "cacheFiles": sizes(files.urls(for: .cachesDirectory, in: .userDomainMask)[0]),
            "documents": names(files.urls(for: .documentDirectory, in: .userDomainMask)[0]),
            "defaults": defaults.keys.sorted(),
            "session": KeychainSessionStorage.shared.load() != nil,
            "clipboardOwn": UIPasteboard.general.contains(pasteboardTypes: [BoardSurfaceView.selectionType]),
        ]
        return (try? JSONSerialization.data(withJSONObject: out, options: [.sortedKeys])).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }
}

/// A view whose accessibility value is computed when it is read.
private final class AccountDumpView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityIdentifier = "account-dump"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var accessibilityValue: String? {
        get { MainActor.assumeIsolated { DebugSession.dump() } }
        set {}
    }
}

private struct AccountDump: UIViewRepresentable {
    func makeUIView(context: Context) -> AccountDumpView { AccountDumpView() }
    func updateUIView(_ view: AccountDumpView, context: Context) {}
}

struct AccountBridgeView: View {
    @State private var script = ""
    @State private var runs = 0

    var body: some View {
        // In a narrow window (the bridge's `window` op) the row sits above
        // the board bridge's, which is at the same height otherwise.
        GeometryReader { proxy in
            controls
                .padding(.bottom, proxy.size.width < 700 ? 80 : 36)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
    }

    private var controls: some View {
        HStack(spacing: 6) {
            TextField("account", text: $script)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .frame(width: 90, height: 32)
                .contentShape(Rectangle())
                .accessibilityIdentifier("account-script")
                .onSubmit(run)
            Button("run", action: run)
                .frame(minWidth: 44, minHeight: 32)
                .contentShape(Rectangle())
                .accessibilityIdentifier("account-run")
                .accessibilityValue("\(runs)")
            AccountDump().frame(width: 8, height: 32)
        }
        .font(.system(size: 11))
        .foregroundStyle(Color.gray.opacity(0.6))
        .buttonStyle(.plain)
        .padding(.leading, 36)
    }

    private func run() {
        // Named scripts come from the launch environment, like the board bridge's.
        let text = ProcessInfo.processInfo.environment["UITEST_SCRIPT_\(script)"] ?? script
        DebugSession.run(text)
        script = ""
        runs += 1
        // Keys go to the board again (as after the board bridge's scripts),
        // or to nothing: not into this field.
        let canvas = BoardCanvasFinder.find()
        if let canvas, (canvas.superview as? BoardSurfaceView)?.isTyping != true {
            canvas.becomeFirstResponder()
        } else if canvas == nil {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
    }
}
#endif
