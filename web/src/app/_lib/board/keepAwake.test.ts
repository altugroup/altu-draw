// SPDX-License-Identifier: AGPL-3.0-or-later

import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { KEEP_AWAKE_IDLE_MS, KeepAwake } from "./keepAwake";

// Twin: ios/CanvasEngine/Tests/CanvasEngineTests/KeepAwakeTests.swift
describe("KeepAwake (spec §17.9)", () => {
  beforeEach(() => {
    vi.useFakeTimers();
  });
  afterEach(() => {
    vi.useRealTimers();
  });

  function rig() {
    const calls: boolean[] = [];
    const keep = new KeepAwake((awake) => calls.push(awake));
    return { calls, keep };
  }

  it("is 15 minutes", () => {
    expect(KEEP_AWAKE_IDLE_MS).toBe(900_000);
  });

  it("keeps the screen awake while showing, and lets go when no longer showing", () => {
    const { calls, keep } = rig();
    keep.setShowing(true);
    expect(calls).toEqual([true]);
    keep.setShowing(true);
    expect(calls).toEqual([true]);
    keep.setShowing(false);
    expect(calls).toEqual([true, false]);
    expect(vi.getTimerCount()).toBe(0);
  });

  it("lets go after 15 minutes without input; the next input takes it back", () => {
    const { calls, keep } = rig();
    keep.setShowing(true);
    vi.advanceTimersByTime(KEEP_AWAKE_IDLE_MS - 1);
    expect(calls).toEqual([true]);
    vi.advanceTimersByTime(1);
    expect(calls).toEqual([true, false]);
    keep.input();
    expect(calls).toEqual([true, false, true]);
  });

  it("each input starts the 15 minutes again", () => {
    const { calls, keep } = rig();
    keep.setShowing(true);
    vi.advanceTimersByTime(10 * 60_000);
    keep.input();
    vi.advanceTimersByTime(10 * 60_000);
    expect(calls).toEqual([true]);
    vi.advanceTimersByTime(5 * 60_000);
    expect(calls).toEqual([true, false]);
  });

  it("input while not showing does nothing; coming back counts as input", () => {
    const { calls, keep } = rig();
    keep.setShowing(true);
    keep.setShowing(false);
    keep.input();
    expect(calls).toEqual([true, false]);
    vi.advanceTimersByTime(2 * KEEP_AWAKE_IDLE_MS);
    keep.setShowing(true);
    expect(calls).toEqual([true, false, true]);
    keep.dispose();
    expect(calls).toEqual([true, false, true, false]);
    expect(vi.getTimerCount()).toBe(0);
  });
});
