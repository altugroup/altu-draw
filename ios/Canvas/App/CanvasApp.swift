// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import SwiftUI

@main
struct CanvasApp: App {
    init() {
        #if DEBUG
        UITestBridge.resetIfAsked()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            // `-sampleBoard <name>` opens a bundled sample board, or the
            // scratch board (`local`), with no account: what the board twins
            // in CanvasUITests draw on. `-sampleBoard list` lists them.
            if UserDefaults.standard.string(forKey: "sampleBoard") != nil {
                SampleBoardsView()
            } else {
                RootView()
            }
            #else
            RootView()
            #endif
        }
    }
}
