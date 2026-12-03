// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Pencil-only mode settings (spec §5.2–§5.4), per device.
/// Mirrors web/src/app/_lib/board/pencilOnly.ts.
///
/// Three flags in one stored entry, all off by default:
/// - `enabled`: only the Pencil draws; fingers navigate.
/// - `penSeen`: a pen has pressed the canvas on this device.
/// - `userChose`: the user toggled the setting, so auto-arming never
///   overrides it again.
///
/// The entry is the same JSON text the web keeps in `localStorage`; the iPad
/// app keeps it in `UserDefaults` (spec/platforms.md §5). A missing or
/// malformed value falls back to the defaults.

public struct PencilOnlyState: Equatable, Sendable {
    public var enabled: Bool
    public var penSeen: Bool
    public var userChose: Bool

    public init(enabled: Bool = false, penSeen: Bool = false, userChose: Bool = false) {
        self.enabled = enabled
        self.penSeen = penSeen
        self.userChose = userChose
    }
}

public let PENCIL_ONLY_STORAGE_KEY = "canvas.pencilOnly"

/// The stored entry as flags; anything malformed or missing is the defaults.
/// A flag is on only when it is exactly JSON `true`.
public func parsePencilOnly(_ raw: String?) -> PencilOnlyState {
    guard let raw, !raw.isEmpty, let data = raw.data(using: .utf8),
          let value = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? [String: Any]
    else { return PencilOnlyState() }
    func flag(_ key: String) -> Bool {
        // JSONSerialization gives NSNumber for numbers and booleans alike;
        // only a real boolean `true` counts (the web tests `=== true`).
        guard let number = value[key] as? NSNumber else { return false }
        return CFGetTypeID(number) == CFBooleanGetTypeID() && number.boolValue
    }
    return PencilOnlyState(enabled: flag("enabled"), penSeen: flag("penSeen"), userChose: flag("userChose"))
}

/// The entry to store for `state`.
public func serializePencilOnly(_ state: PencilOnlyState) -> String {
    "{\"enabled\":\(state.enabled),\"penSeen\":\(state.penSeen),\"userChose\":\(state.userChose)}"
}

/// The flags after a pen press (spec §5.2), as a pure rule: the first pen
/// ever seen is remembered and arms Pencil-only unless the user already
/// chose. `armed` is true when this press turned the mode on. A pen seen
/// before changes nothing.
public func afterPenPress(_ state: PencilOnlyState) -> (armed: Bool, state: PencilOnlyState) {
    if state.penSeen { return (false, state) }
    let arm = !state.userChose
    return (arm, PencilOnlyState(enabled: arm ? true : state.enabled, penSeen: true, userChose: state.userChose))
}

/// The store: the flags, where they are kept, and who wants to know.
public final class PencilOnlyStore {
    public private(set) var state: PencilOnlyState
    private let save: (String) -> Void
    private var listeners: [Int: () -> Void] = [:]
    private var nextListener = 1

    /// `load` reads the stored entry once; `save` writes it on every change.
    /// Without them the flags live in memory only.
    public init(load: () -> String? = { nil }, save: @escaping (String) -> Void = { _ in }) {
        state = parsePencilOnly(load())
        self.save = save
    }

    public init(state: PencilOnlyState) {
        self.state = state
        save = { _ in }
    }

    public func getSnapshot() -> PencilOnlyState { state }

    @discardableResult
    public func subscribe(_ listener: @escaping () -> Void) -> () -> Void {
        let id = nextListener
        nextListener += 1
        listeners[id] = listener
        return { [weak self] in self?.listeners[id] = nil }
    }

    private func write(_ next: PencilOnlyState) {
        state = next
        save(serializePencilOnly(next))
        for listener in listeners.values { listener() }
    }

    /// The toolbar toggle: sets the value and records that the user chose.
    public func setByUser(_ enabled: Bool) {
        write(PencilOnlyState(enabled: enabled, penSeen: state.penSeen, userChose: true))
    }

    /// A pen pressed the canvas (any tool, any modifiers). Returns true the
    /// first time this turns Pencil-only on, so the caller shows the notice.
    public func notePen() -> Bool {
        let next = afterPenPress(state)
        if next.state == state { return false }
        write(next.state)
        return next.armed
    }
}
