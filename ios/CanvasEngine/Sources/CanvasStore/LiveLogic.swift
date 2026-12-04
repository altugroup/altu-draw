// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// The pure rules of pushed sync (spec/collaboration.md §4.3–§4.5, §4.8):
/// the tunable constants, what to do with a `patch` message, and when this
/// device broadcasts its own. Mirrors the web's sync/realtime.ts; vectors
/// `realtime.patchMessage` and `realtime.patchThrottle`.

/// The constants of §4.8, with the server's overrides
/// (`app_config.realtime_tuning`: keys as named, numbers; unknown keys
/// ignored, missing keys take the default).
public struct RealtimeTuning: Codable, Equatable, Sendable {
    public var patchBroadcastMinMs = 2000.0
    public var patchBroadcastMax = 262_144
    public var gapWaitMs = 250.0
    public var liveResyncMs = 120_000.0
    public var liveUploadMs = 500.0
    public var hiddenLeaveMs = 60_000.0
    public var clientMsgPerS = 6.0
    public var clientMsgBurst = 10.0
    public var presenceMinMs = 2000.0
    public var liveEnabled = true
    public var cursorHz = 2.0
    public var cursorMinMovePx = 4.0
    public var cursorIdleMs = 1000.0
    public var cursorRoomMax = 8.0
    // ── Live strokes (§4.3 `live`, §6.3; phase 3) ──
    public var liveBatchMs = 250.0
    public var livePlaybackDelayMs = 300.0
    public var liveMaxPoints = 512
    public var ghostTimeoutMs = 5000.0
    /// `live` stroke streaming on or off; `liveEnabled` stays the channel's kill switch.
    public var liveStrokes = true
    /// Follow mode and the teaching tools (§7, phase 4) on or off.
    public var teachingEnabled = true
    public var laserFadeMs = 1500.0
    public var pingHoldMs = 500.0
    public var pingMs = 1000.0
    public var reactionMs = 3000.0
    public var reactionMinMs = 1000.0

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case patchBroadcastMinMs, patchBroadcastMax, gapWaitMs, liveResyncMs, liveUploadMs, hiddenLeaveMs, clientMsgPerS, clientMsgBurst
        case presenceMinMs, liveEnabled, cursorHz, cursorMinMovePx, cursorIdleMs, cursorRoomMax
        case liveBatchMs, livePlaybackDelayMs, liveMaxPoints, ghostTimeoutMs, liveStrokes, teachingEnabled
        case laserFadeMs, pingHoldMs, pingMs, reactionMs, reactionMinMs
    }

    /// A copy saved by an older version lacks the newer keys: they take their defaults.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) throws -> T { try c.decodeIfPresent(T.self, forKey: key) ?? fallback }
        patchBroadcastMinMs = try value(.patchBroadcastMinMs, patchBroadcastMinMs)
        patchBroadcastMax = try value(.patchBroadcastMax, patchBroadcastMax)
        gapWaitMs = try value(.gapWaitMs, gapWaitMs)
        liveResyncMs = try value(.liveResyncMs, liveResyncMs)
        liveUploadMs = try value(.liveUploadMs, liveUploadMs)
        hiddenLeaveMs = try value(.hiddenLeaveMs, hiddenLeaveMs)
        clientMsgPerS = try value(.clientMsgPerS, clientMsgPerS)
        clientMsgBurst = try value(.clientMsgBurst, clientMsgBurst)
        presenceMinMs = try value(.presenceMinMs, presenceMinMs)
        liveEnabled = try value(.liveEnabled, liveEnabled)
        cursorHz = try value(.cursorHz, cursorHz)
        cursorMinMovePx = try value(.cursorMinMovePx, cursorMinMovePx)
        cursorIdleMs = try value(.cursorIdleMs, cursorIdleMs)
        cursorRoomMax = try value(.cursorRoomMax, cursorRoomMax)
        liveBatchMs = try value(.liveBatchMs, liveBatchMs)
        livePlaybackDelayMs = try value(.livePlaybackDelayMs, livePlaybackDelayMs)
        liveMaxPoints = try value(.liveMaxPoints, liveMaxPoints)
        ghostTimeoutMs = try value(.ghostTimeoutMs, ghostTimeoutMs)
        liveStrokes = try value(.liveStrokes, liveStrokes)
        teachingEnabled = try value(.teachingEnabled, teachingEnabled)
        laserFadeMs = try value(.laserFadeMs, laserFadeMs)
        pingHoldMs = try value(.pingHoldMs, pingHoldMs)
        pingMs = try value(.pingMs, pingMs)
        reactionMs = try value(.reactionMs, reactionMs)
        reactionMinMs = try value(.reactionMinMs, reactionMinMs)
    }

    /// Known keys over the defaults: numbers finite and ≥ 0, `live_enabled`
    /// and `live_strokes` booleans; anything else is ignored (vector share.tuningFrom).
    public init(json: [String: Any]) {
        func isBool(_ value: Any?) -> Bool {
            guard let number = value as? NSNumber else { return false }
            return CFGetTypeID(number) == CFBooleanGetTypeID()
        }
        func number(_ key: String) -> Double? {
            guard let value = json[key] as? NSNumber, !isBool(value), value.doubleValue.isFinite, value.doubleValue >= 0 else { return nil }
            return value.doubleValue
        }
        if let value = number("PRESENCE_MIN_MS") { presenceMinMs = value }
        if let value = number("PATCH_BROADCAST_MIN_MS") { patchBroadcastMinMs = value }
        if let value = number("PATCH_BROADCAST_MAX") { patchBroadcastMax = Int(value) }
        if let value = number("GAP_WAIT_MS") { gapWaitMs = value }
        if let value = number("LIVE_RESYNC_MS") { liveResyncMs = value }
        if let value = number("LIVE_UPLOAD_MS") { liveUploadMs = value }
        if let value = number("HIDDEN_LEAVE_MS") { hiddenLeaveMs = value }
        if let value = number("CLIENT_MSG_PER_S") { clientMsgPerS = value }
        if let value = number("CLIENT_MSG_BURST") { clientMsgBurst = value }
        if let value = number("CURSOR_HZ") { cursorHz = value }
        if let value = number("CURSOR_MIN_MOVE_PX") { cursorMinMovePx = value }
        if let value = number("CURSOR_IDLE_MS") { cursorIdleMs = value }
        if let value = number("CURSOR_ROOM_MAX") { cursorRoomMax = value }
        if let value = number("LIVE_BATCH_MS") { liveBatchMs = value }
        if let value = number("LIVE_PLAYBACK_DELAY_MS") { livePlaybackDelayMs = value }
        if let value = number("LIVE_MAX_POINTS") { liveMaxPoints = Int(value) }
        if let value = number("GHOST_TIMEOUT_MS") { ghostTimeoutMs = value }
        if let value = number("LASER_FADE_MS") { laserFadeMs = value }
        if let value = number("PING_HOLD_MS") { pingHoldMs = value }
        if let value = number("PING_MS") { pingMs = value }
        if let value = number("REACTION_MS") { reactionMs = value }
        if let value = number("REACTION_MIN_MS") { reactionMinMs = value }
        if isBool(json["live_enabled"]), let value = json["live_enabled"] as? Bool { liveEnabled = value }
        if isBool(json["live_strokes"]), let value = json["live_strokes"] as? Bool { liveStrokes = value }
        if isBool(json["teaching_enabled"]), let value = json["teaching_enabled"] as? Bool { teachingEnabled = value }
    }
}

/// What a received `patch {seq, patch_b64?}` asks of the board (§4.4).
public enum PatchDecision: String, Equatable, Sendable {
    /// Already merged.
    case ignore
    /// The next seq with a body: decode and merge it.
    case merge
    /// A gap, no body, or a body that does not decode: `board_changes` after GAP_WAIT_MS.
    case catchUp
}

/// §4.4's table. `decodes` is whether the body decoded (ignored without one).
public func patchDecision(seq: Int, rowSeq: Int, hasBody: Bool, decodes: Bool) -> PatchDecision {
    if seq <= rowSeq { return .ignore }
    if seq == rowSeq + 1 && hasBody && decodes { return .merge }
    return .catchUp
}

/// One `patch` broadcast to send.
public struct PatchBroadcast: Equatable, Sendable {
    public var seq: Int
    /// Base64 of the patch as stored; nil when several waited or it is too long.
    public var body: String?

    public init(seq: Int, body: String?) {
        self.seq = seq
        self.body = body
    }

    public var payload: [String: Any] {
        var out: [String: Any] = ["v": 1, "seq": seq]
        if let body { out["patch_b64"] = body }
        return out
    }
}

/// At most one `patch` per PATCH_BROADCAST_MIN_MS per device (§4.3). A patch
/// stored sooner after the previous broadcast waits for the mark; if more
/// than one is waiting then, one is sent with the highest seq and no body.
public struct PatchThrottle: Sendable {
    public var minMs: Double
    public var maxBody: Int
    /// When the last broadcast went (ms), if any.
    public private(set) var lastSent: Double?
    /// Patches stored since, waiting for the mark.
    public private(set) var waiting: [PatchBroadcast] = []

    public init(minMs: Double = 2000, maxBody: Int = 262_144) {
        self.minMs = minMs
        self.maxBody = maxBody
    }

    /// A patch this device just stored. Returns what to send now (nil: wait for `due`).
    public mutating func stored(seq: Int, body: String?, now: Double) -> PatchBroadcast? {
        let message = PatchBroadcast(seq: seq, body: body.flatMap { $0.count > maxBody ? nil : $0 })
        if waiting.isEmpty, lastSent.map({ now - $0 >= minMs }) ?? true {
            lastSent = now
            return message
        }
        waiting.append(message)
        return nil
    }

    /// When the waiting broadcast may go (ms), or nil when nothing waits.
    public var due: Double? {
        guard !waiting.isEmpty else { return nil }
        return (lastSent ?? 0) + minMs
    }

    /// At or after `due`: what to send.
    public mutating func flush(now: Double) -> PatchBroadcast? {
        guard let due, now >= due else { return nil }
        let out = waiting.count == 1 ? waiting[0] : PatchBroadcast(seq: waiting.map(\.seq).max() ?? 0, body: nil)
        waiting = []
        lastSent = now
        return out
    }
}
