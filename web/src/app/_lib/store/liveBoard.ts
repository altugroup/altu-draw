// SPDX-License-Identifier: AGPL-3.0-or-later

import {
  DeviceSends,
  PatchBroadcaster,
  audienceTopic,
  boardTopic,
  readKick,
  readPatchMessage,
  readRotate,
  realClock,
  type BoardChannel,
  type ChannelState,
  type Clock,
  type PresenceState,
  type RealtimeTransport,
} from "../sync/realtime";
import { UPLOAD_MS, type BoardStore } from "./boards";
import { fromBase64, toBase64 } from "./bytes";
import { LivePresence } from "./livePresence";
import { LiveTeaching } from "./liveTeaching";
import { RemoteError } from "./remote";
import type { SharingStore } from "./sharing";
import type { BoardAccessJson } from "./supabase";

/**
 * The open board's link to everyone else on it (spec/collaboration.md §4,
 * §8.1): `board_access` on open and with every change check of a shared
 * board, the live channel while the board is shared, open and visible,
 * `patch` broadcasts after this device's saves, and what arrives: patches
 * (merged, or a catch-up), `kick` and `rotate` (ask the server again),
 * and while joined the people on the board (`LivePresence`: presence,
 * cursors, the live-editor limit, the text box soft lock, `live` strokes
 * and ghosts). Every broadcast of the device takes its token from one
 * bucket (`DeviceSends`, §4.3).
 *
 * A board nobody shares makes no call and opens no channel.
 */

export type LostReason = "removed" | "deleted";

export type LiveBoardDeps = {
  boards: BoardStore;
  clock?: Clock;
  device: string;
  /** Whether the open board is shared at all: someone else's, or one of the account's with people on it. */
  isShared: (id: string) => boolean;
  /** Whether the board is someone else's (access can be lost). */
  isForeign: (id: string) => boolean;
  sharing: SharingStore;
  transport: RealtimeTransport | null;
  userId: string;
};

export class LiveBoard {
  boardId: string | null = null;
  /** The open board was closed because access ended (the page says so). */
  lost: { id: string; reason: LostReason } | null = null;
  private channel: BoardChannel | null = null;
  /** The people on the board while a channel is open (phase 2). */
  room: LivePresence | null = null;
  /** The teaching tools while a channel is open (phase 4, §7). */
  teaching: LiveTeaching | null = null;
  private audience: BoardChannel | null = null;
  private visibleNow = true;
  /** What the open board is doing here, for presence (§4.6). */
  private local: { editingTextId: string | null; tool: string } = { editingTextId: null, tool: "draw" };
  private channelEpoch: number | null = null;
  private broadcaster: PatchBroadcaster | null = null;
  private sends: DeviceSends | null = null;
  private peers = 0;
  private lastCheck = 0;
  private hiddenTimer: unknown = null;
  private hidden = false;
  private pendingReason: LostReason | null = null;
  private readonly clock: Clock;
  private readonly listeners = new Set<() => void>();

  constructor(private readonly deps: LiveBoardDeps) {
    this.clock = deps.clock ?? realClock;
  }

  subscribe = (listener: () => void) => {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  };

  private changed() {
    for (const listener of this.listeners) listener();
  }

  get state(): ChannelState | "none" {
    return this.channel?.state ?? "none";
  }

  /** Others on the channel (presence entries besides this device). */
  get others(): number {
    return this.channel?.state === "joined" ? this.peers : 0;
  }

  private relevant(id: string) {
    return this.deps.sharing.enabled && this.deps.isShared(id);
  }

  /** The board opened: learn its access, then join its channel if it is shared. */
  open(id: string) {
    if (this.boardId === id) return;
    this.close();
    this.boardId = id;
    this.lost = null;
    this.lastCheck = this.clock.now();
    if (this.relevant(id)) void this.refresh().catch(() => {});
  }

  /** The board's editing text box or tool changed (presence, §4.6; soft lock, §6.2). */
  setLocal(change: Partial<{ editingTextId: string | null; tool: string }>) {
    if (change.tool !== undefined && this.local.tool !== change.tool) this.teaching?.laserUp();
    this.local = { ...this.local, ...change };
    this.room?.setLocal(change);
  }

  /** The board closed. */
  close() {
    this.local = { editingTextId: null, tool: "draw" };
    this.leave();
    this.boardId = null;
    if (this.hiddenTimer !== null) this.clock.clear(this.hiddenTimer);
    this.hiddenTimer = null;
  }

  private leave() {
    this.teaching?.dispose();
    this.teaching = null;
    this.audience?.leave();
    this.audience = null;
    this.room?.dispose();
    this.room = null;
    this.channel?.leave();
    this.channel = null;
    this.channelEpoch = null;
    this.broadcaster?.dispose();
    this.broadcaster = null;
    this.sends?.dispose();
    this.sends = null;
    this.peers = 0;
  }

  /** The app came to the front or went online: a dropped channel rejoins now, not at its back-off (§4.7). */
  wake() {
    this.deps.transport?.wake?.();
  }

  /** How long the open board waits before sending a patch (§4.5). */
  uploadDelay(): number {
    return this.others > 0 ? this.deps.sharing.tuning.LIVE_UPLOAD_MS : UPLOAD_MS;
  }

  /**
   * Ask the server for this account's access to the open board and act on
   * it: gone drops the board (§8.1); viewer or paused leaves it read-only
   * (the page reads the access); editor and ok sends what was set aside; a
   * new epoch moves to the new topic.
   */
  async refresh(): Promise<BoardAccessJson | null> {
    const id = this.boardId;
    if (!id || !this.relevant(id)) return null;
    let access: BoardAccessJson;
    try {
      access = await this.deps.sharing.boardAccessOf(id);
    } catch (error) {
      if (error instanceof RemoteError && error.failure !== "rejected") return null;
      throw error;
    }
    if (this.boardId !== id) return access;
    if (access.state === "gone") {
      this.leave();
      if (this.deps.isForeign(id)) {
        this.lost = { id, reason: this.pendingReason ?? "removed" };
        await this.deps.sharing.lose(id);
        this.changed();
      }
      this.pendingReason = null;
      return access;
    }
    this.pendingReason = null;
    if (access.role === "editor" && access.state === "ok") this.deps.sharing.retrySetAside((board) => board === id);
    this.join(access);
    this.room?.setLocal({ role: access.role ?? "viewer" });
    this.room?.gate();
    this.syncAudience();
    this.teaching?.gate();
    this.changed();
    return access;
  }

  private presence(access: BoardAccessJson): PresenceState {
    const profile = this.deps.sharing.profile;
    return {
      colourIndex: profile?.colour ?? this.deps.sharing.defaultColour(),
      device: "web",
      deviceId: this.deps.device,
      displayName: profile?.displayName ?? "",
      editingTextId: this.local.editingTextId,
      following: null,
      role: access.role ?? "viewer",
      since: this.clock.now(),
      tool: this.local.tool,
      userId: this.deps.userId,
      v: 1,
    };
  }

  /** Join (or move to) the board's topic when it should be joined (§4.1). */
  private join(access: BoardAccessJson) {
    const id = this.boardId;
    const transport = this.deps.transport;
    const epoch = access.epoch;
    if (!id || !transport || epoch === null || this.hidden) return;
    // live_enabled false (realtime_tuning) is the switch that keeps every client on polling (§4.8).
    if (access.liveEligible === false || !this.deps.sharing.tuning.live_enabled) {
      this.leave();
      return;
    }
    if (this.channel && this.channelEpoch === epoch && this.channel.state !== "denied" && this.channel.state !== "closed") return;
    this.leave();
    const tuning = () => this.deps.sharing.tuning;
    this.channelEpoch = epoch;
    const own = this.presence(access);
    const channel: BoardChannel = transport.join(boardTopic(id, epoch), own, {
      onMessage: (event, payload) => this.receive(id, event, payload),
      onPresence: (peers) => {
        if (this.channel !== channel) return;
        this.peers = peers.length;
        this.room?.setPeers(peers);
        this.teaching?.presenceChanged();
        this.teaching?.gate();
        this.changed();
      },
      onState: (state) => {
        if (this.channel !== channel) return;
        // Nothing goes out while not joined; ghosts of a dropped channel go (§6.3).
        this.room?.gate();
        this.teaching?.gate();
        if (state !== "joined") this.room?.ghosts.clear();
        if (state === "joined") {
          // Catch up once the join is confirmed (§4.4).
          this.lastCheck = this.clock.now();
          void this.deps.boards.check(id).catch(() => {});
        } else if (state === "denied") {
          void this.refresh().catch(() => {});
        }
        this.changed();
      },
    });
    this.channel = channel;
    // `react` goes on the audience topic (§7.5); every other broadcast on the board's.
    const sends = new DeviceSends(
      (event, payload) => (event === "react" ? this.audience?.send(event, payload) : channel.send(event, payload)),
      tuning(),
      this.clock
    );
    this.sends = sends;
    this.room = new LivePresence({
      boardId: id,
      canBroadcast: () => {
        const now = this.deps.sharing.getAccess(id);
        return (now?.role === "owner" || now?.role === "editor") && now.state === "ok";
      },
      channel,
      clock: this.clock,
      joined: () => channel.state === "joined",
      sends,
      maxLiveEditors: () => this.deps.sharing.maxLiveEditors,
      nodePeople: (board) => this.deps.sharing.api.nodePeople(board),
      onChange: () => this.changed(),
      own,
      tuning,
      visible: () => this.visibleNow,
    });
    const room = this.room;
    this.teaching = new LiveTeaching({
      canBroadcast: () => {
        const now = this.deps.sharing.getAccess(id);
        return (now?.role === "owner" || now?.role === "editor") && now.state === "ok";
      },
      clock: this.clock,
      joined: () => channel.state === "joined",
      onChange: () => this.changed(),
      room,
      sends,
      tuning,
      visible: () => this.visibleNow,
    });
    this.syncAudience();
    this.broadcaster = new PatchBroadcaster((payload) => channel.send("patch", payload), tuning, sends.bucket, this.clock);
  }

  private receive(id: string, event: string, payload: unknown) {
    if (this.boardId !== id) return;
    if (event === "patch") {
      const message = readPatchMessage(payload);
      if (!message) return;
      let body: Uint8Array | null = null;
      if (message.patch_b64 !== undefined) {
        try {
          body = fromBase64(message.patch_b64);
        } catch {
          body = null;
        }
      }
      void this.deps.boards.receivePatch(id, message.seq, body);
    } else if (event === "kick") {
      const kick = readKick(payload);
      // Only a reason to ask the server (§4.3): never acted on alone.
      if (kick && (kick.userId === this.deps.userId || kick.userId === "*")) {
        if (kick.reason === "deleted") this.pendingReason = "deleted";
        void this.refresh().catch(() => {});
      }
    } else if (event === "rotate") {
      if (readRotate(payload)) void this.refresh().catch(() => {});
    } else if (event === "cursor") {
      this.room?.receiveCursor(payload);
    } else if (event === "live") {
      this.room?.receiveLive(payload);
    } else if (event === "summon" || event === "laser" || event === "ping") {
      this.teaching?.receive(event, payload);
    }
  }

  /**
   * The audience topic (§7.5) beside a joined-or-joining board channel while
   * teaching is on; left with it. Its own state never touches the board's.
   */
  private syncAudience() {
    const id = this.boardId;
    const transport = this.deps.transport;
    const epoch = this.channelEpoch;
    const want = !!id && !!this.channel && epoch !== null && !!transport?.joinAudience && this.deps.sharing.tuning.teaching_enabled;
    if (!want) {
      if (this.audience) {
        this.audience.leave();
        this.audience = null;
        this.teaching?.setAudience(null);
      }
      return;
    }
    // A refused audience join stays refused until the next topic (like the board's, §4.7).
    if (this.audience) return;
    const audience: BoardChannel = transport!.joinAudience!(audienceTopic(id!, epoch!), {
      onMessage: (event, payload) => {
        if (this.audience === audience && this.boardId === id) this.teaching?.receiveAudience(event, payload);
      },
      onPresence: () => {},
      onState: () => {
        if (this.audience !== audience) return;
        this.teaching?.setAudience(audience);
        this.changed();
      },
    });
    this.audience = audience;
    this.teaching?.setAudience(audience);
  }

  /** Records with these ids were merged into a board (§6.3: the open board's ghosts with those ids go). */
  merged(boardId: string, ids: readonly string[]) {
    if (boardId === this.boardId) this.room?.merged(ids);
  }

  /**
   * After the owner removed someone or changed their role (§4.3 `kick`): a
   * courtesy on the open board's channel so their device asks the server at
   * once. Sent only while joined; the epoch rotation is what cuts them off.
   */
  kick(userId: string, reason: "removed" | "role" | "deleted") {
    if (this.channel?.state !== "joined" || !this.sends) return false;
    this.sends.queued("kick", { reason, userId, v: 1 });
    return true;
  }

  /** This device's outbox stored a patch: tell the others (throttled, §4.3). */
  stored(boardId: string, seq: number, packed: Uint8Array) {
    if (boardId !== this.boardId || !this.broadcaster || this.channel?.state !== "joined") return;
    this.broadcaster.stored(seq, toBase64(packed));
  }

  /**
   * The change check (§4.4): every 30 s while not joined, every
   * `LIVE_RESYNC_MS` while joined; a shared board also asks `board_access`.
   */
  async check(reason: "start" | "front" | "timer") {
    const id = this.boardId;
    if (!id) return;
    const now = this.clock.now();
    if (reason === "timer" && this.channel?.state === "joined" && now - this.lastCheck < this.deps.sharing.tuning.LIVE_RESYNC_MS) return;
    this.lastCheck = now;
    await this.deps.boards.checkActive();
    if (this.relevant(id)) await this.refresh().catch(() => {});
  }

  /** The page was hidden or came back: leave after `HIDDEN_LEAVE_MS`, rejoin on return. */
  visibility(visible: boolean) {
    this.visibleNow = visible;
    this.room?.gate();
    this.teaching?.gate();
    if (visible) {
      this.hidden = false;
      if (this.hiddenTimer !== null) this.clock.clear(this.hiddenTimer);
      this.hiddenTimer = null;
      if (this.boardId && !this.channel && this.relevant(this.boardId)) void this.refresh().catch(() => {});
      return;
    }
    if (this.hiddenTimer !== null) return;
    this.hiddenTimer = this.clock.later(() => {
      this.hiddenTimer = null;
      this.hidden = true;
      this.leave();
      this.changed();
    }, this.deps.sharing.tuning.HIDDEN_LEAVE_MS);
  }
}
