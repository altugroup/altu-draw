// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasCas
import CanvasEngine

/// The app's one computer algebra for "Autocomplete" (spec §9.7): loaded the
/// first time it is used and kept for every board.
@MainActor
enum Autocomplete {
    static let shared = JavaScriptCas()
}
