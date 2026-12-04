// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasMath
import Foundation

/// The app's one math recognizer (spec §9.7): the model is loaded once and
/// kept for every board. A Debug build may bundle the model (`math`, copied
/// from web/public/math by project.yml); otherwise it is downloaded from the
/// app's web server (WEB_URL) the first time someone converts.
@MainActor
enum MathRecognition {
    static let shared = WebMathRecognizer(
        bundledModel: Bundle.main.url(forResource: "math", withExtension: nil),
        server: AppConfig.webBaseURL
    )
}
