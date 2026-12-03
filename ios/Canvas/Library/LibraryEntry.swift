// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine

/// The library's item, under a name of the app's own: SwiftUI has a
/// `LibraryItem` too (for Xcode's library), so the files that import SwiftUI
/// cannot say the engine's by name. This file does not import SwiftUI.
typealias LibraryEntry = LibraryItem
