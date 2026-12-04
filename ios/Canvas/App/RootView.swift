// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasStore
import SwiftUI

/// The app needs an account (docs/PLAN.md §5): without one this shows the
/// sign-in page. A signed-in device opens straight away, offline too. The
/// twin of web/src/app/_components/AuthGate.tsx and the web's routes.
struct RootView: View {
    @ObservedObject private var model = AppModel.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            Color(Tokens.Color.libraryBackground).ignoresSafeArea()
            if model.store == nil {
                NoServer()
            } else if !model.state.ready {
                EmptyView()
            } else if model.state.user == nil {
                SignInView(sessionEnded: model.state.sessionEnded)
            } else if model.state.accountReady {
                // Signed in, and the account's copy on this device has been read.
                Group {
                    switch model.route {
                    case .library(let folder, let trash):
                        LibraryView(requestedFolder: folder, showTrash: trash)
                    case .board(let id):
                        BoardPage(id: id).id(id)
                    case .shared(let folder):
                        SharedView(folder: folder)
                    }
                }
                // The texts are read when a view is made: a new language makes them anew.
                .id(model.lang)
                SharedOverlays()
                if let tab = model.settings { SettingsView(tab: tab) }
                // Above Settings: the paywall also opens from there.
                if let reason = model.paywall, model.state.billing?.billing_enabled == true { PaywallView(reason: reason) }
            }
            #if DEBUG
            if UITestBridge.isOn, !UITestBridge.isQuiet { AccountBridgeView() }
            #endif
        }
        // The header is navy up to the top edge: the status bar's text is light.
        .preferredColorScheme(.dark)
        .onAppear {
            model.start()
            PurchaseStore.shared.start()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.front() } else if phase == .background { model.back() }
        }
        // Board and folder links (collaboration §1.2, §1.8): as a universal
        // link once the app has the associated domain, or handed over as a URL.
        .onOpenURL { ShareModel.shared.open($0) }
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
            if let url = activity.webpageURL { ShareModel.shared.open(url) }
        }
    }
}

/// The build names no server (Config.xcconfig): nothing can be opened.
private struct NoServer: View {
    var body: some View {
        NoticePage(
            title: "No server", text: "This build of Altu Draw does not say which server to use. Set SUPABASE_URL and SUPABASE_ANON_KEY in Config.xcconfig.",
            link: "Source code"
        ) { UIApplication.shared.open(AppConfig.sourceURL) }
    }
}
