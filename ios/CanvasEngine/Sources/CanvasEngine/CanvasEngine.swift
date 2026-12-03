// SPDX-License-Identifier: AGPL-3.0-or-later

/// The board engine shared by the iPad app. Phase 0 holds only the design
/// tokens; the codec, geometry, hit-testing and the rest arrive in phase 4+.
public enum CanvasEngine {
    /// The board format version this engine reads and writes
    /// (web: BOARD_VERSION in _lib/board/types.ts).
    public static let boardVersion = 1
}
