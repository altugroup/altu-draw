// SPDX-License-Identifier: AGPL-3.0-or-later

import type { LocalDb } from "./local";
import type { BillingState, Remote } from "./remote";

/**
 * The account's plan as the server reports it (`get_billing_state`,
 * docs/billing-contract.md), kept on the device so the app knows it offline.
 *
 * The server decides: its SQL refuses a canvas beyond the free plan's limit
 * whatever this says. This copy only lets the app show the paywall before
 * trying, and hide everything about buying when billing is off (a
 * self-hosted copy: `billing_enabled` false, everything unlocked).
 */

const KEY = "billing";

export class BillingStore {
  /** Null until the server has been asked once on this device. */
  state: BillingState | null = null;
  private refreshing: Promise<void> | null = null;

  constructor(
    private readonly db: LocalDb,
    private readonly remote: Remote,
    private readonly onChange: (previous: BillingState | null, next: BillingState) => void
  ) {}

  async load() {
    this.state = (await this.db.get<BillingState>("meta", KEY)) ?? null;
  }

  /** Ask the server. Concurrent calls share one request. */
  refresh(): Promise<void> {
    this.refreshing ??= this.fetch().finally(() => {
      this.refreshing = null;
    });
    return this.refreshing;
  }

  private async fetch() {
    const next = await this.remote.billingState();
    const previous = this.state;
    this.state = next;
    await this.db.write([{ key: KEY, store: "meta", value: next }]).catch(() => {});
    this.onChange(previous, next);
  }

  /** Whether anything about buying is shown at all. */
  get enabled(): boolean {
    return this.state?.billing_enabled === true;
  }

  /** Whether the free plan's limits apply to this account. */
  get limited(): boolean {
    return this.state !== null && this.state.billing_enabled && !this.state.entitled;
  }

  /**
   * Whether the canvas is read-only on the free plan (the server's list,
   * as last heard). The server refuses changes to it whatever this says.
   */
  isReadOnly(id: string): boolean {
    return this.limited && (this.state?.read_only_canvases?.includes(id) ?? false);
  }

  /** Whether `more` canvases can be added to `live` existing ones. */
  canAddCanvases(live: number, more = 1): boolean {
    const max = this.state?.limits.max_canvases ?? null;
    return !this.limited || max === null || live + more <= max;
  }
}
