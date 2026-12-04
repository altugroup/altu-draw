// SPDX-License-Identifier: AGPL-3.0-or-later

import type { RealtimeChannel } from "@supabase/supabase-js";
import type { Supabase } from "../store/supabase";
import {
  RECONNECT_MS,
  realClock,
  type BoardChannel,
  type ChannelEvent,
  type ChannelHandlers,
  type ChannelState,
  type Clock,
  type PresenceState,
  type RealtimeTransport,
} from "./realtime";

/**
 * The live channel over Supabase Realtime (spec/collaboration.md §4.7):
 * one private channel per open board, authorised by the RLS policies on
 * `realtime.messages`. supabase-js hands refreshed access tokens to
 * Realtime itself. A join refused by RLS is `denied` and not retried; any
 * other drop rejoins with back-off.
 */

const DENIED = /unauthori[sz]ed|permission|not allowed|denied|forbidden/i;

class SupabaseBoardChannel implements BoardChannel {
  state: ChannelState = "joining";
  private channel: RealtimeChannel | null = null;
  /** Null on the audience topic (§7.5): no presence key, nothing tracked. */
  private presence: PresenceState | null;
  private attempt = 0;
  private retry: unknown = null;
  private closed = false;

  constructor(
    private readonly client: Supabase,
    private readonly topic: string,
    presence: PresenceState | null,
    private readonly handlers: ChannelHandlers,
    private readonly clock: Clock
  ) {
    this.presence = presence;
    this.open();
  }

  private setState(state: ChannelState) {
    if (this.state === state) return;
    this.state = state;
    this.handlers.onState(state);
  }

  private open() {
    const presence = this.presence;
    const channel = this.client.channel(this.topic, {
      config: presence
        ? { broadcast: { ack: false, self: false }, presence: { key: `${presence.userId}:${presence.deviceId}` }, private: true }
        : { broadcast: { ack: false, self: false }, private: true },
    });
    this.channel = channel;
    channel.on("broadcast", { event: "*" }, (message: { event: string; payload: unknown }) => {
      if (this.channel === channel) this.handlers.onMessage(message.event, message.payload);
    });
    if (presence) {
      channel.on("presence", { event: "sync" }, () => {
        if (this.channel === channel) this.handlers.onPresence(this.peers());
      });
    }
    channel.subscribe((status: string, error?: Error) => {
      if (this.channel !== channel || this.closed) return;
      if (status === "SUBSCRIBED") {
        this.attempt = 0;
        this.setState("joined");
        if (this.presence) void channel.track(this.presence).catch(() => {});
      } else if (status === "CHANNEL_ERROR" && error && DENIED.test(error.message)) {
        this.drop();
        this.setState("denied");
      } else if (status === "CHANNEL_ERROR" || status === "TIMED_OUT" || status === "CLOSED") {
        this.drop();
        this.setState("joining");
        const wait = RECONNECT_MS[Math.min(this.attempt, RECONNECT_MS.length - 1)];
        this.attempt += 1;
        this.retry = this.clock.later(() => {
          this.retry = null;
          if (!this.closed) this.open();
        }, wait);
      }
    });
  }

  private drop() {
    const channel = this.channel;
    this.channel = null;
    if (channel) void this.client.removeChannel(channel).catch(() => {});
  }

  /** Rejoin now (the page came to the front or went online) when not joined. */
  wake() {
    if (this.closed || this.state === "joined" || this.state === "denied") return;
    if (this.retry !== null) this.clock.clear(this.retry);
    this.retry = null;
    this.drop();
    this.open();
  }

  /** Raw: the caller took a token from the device's bucket (`DeviceSends`). */
  send(event: ChannelEvent, payload: object) {
    if (this.state !== "joined" || !this.channel) return;
    void this.channel.send({ event, payload, type: "broadcast" }).catch(() => {});
  }

  track(presence: PresenceState) {
    if (!this.presence) return;
    this.presence = presence;
    if (this.state === "joined") void this.channel?.track(presence).catch(() => {});
  }

  peers(): PresenceState[] {
    if (!this.presence) return [];
    const own = `${this.presence.userId}:${this.presence.deviceId}`;
    const state = (this.channel?.presenceState() ?? {}) as Record<string, PresenceState[]>;
    const out: PresenceState[] = [];
    for (const [key, entries] of Object.entries(state)) {
      if (key === own) continue;
      const entry = entries[entries.length - 1];
      if (entry && typeof entry === "object") out.push(entry);
    }
    return out;
  }

  refreshToken(accessToken: string) {
    void this.client.realtime.setAuth(accessToken);
  }

  leave() {
    this.closed = true;
    if (this.retry !== null) this.clock.clear(this.retry);
    this.retry = null;
    this.drop();
    this.setState("closed");
  }
}

export class SupabaseRealtimeTransport implements RealtimeTransport {
  private readonly open = new Set<SupabaseBoardChannel>();

  constructor(
    private readonly client: Supabase,
    private readonly clock: Clock = realClock
  ) {}

  join(topic: string, presence: PresenceState | null, handlers: ChannelHandlers): BoardChannel {
    const channel = new SupabaseBoardChannel(
      this.client,
      topic,
      presence,
      {
        ...handlers,
        onState: (state) => {
          if (state === "closed" || state === "denied") this.open.delete(channel);
          handlers.onState(state);
        },
      },
      this.clock
    );
    this.open.add(channel);
    return channel;
  }

  /** The audience topic (§7.5): broadcast only, no presence. */
  joinAudience(topic: string, handlers: ChannelHandlers): BoardChannel {
    return this.join(topic, null, handlers);
  }

  /** The page is back or online: channels waiting to rejoin try at once. */
  wake() {
    for (const channel of this.open) channel.wake();
  }
}
