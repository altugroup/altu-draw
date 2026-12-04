// SPDX-License-Identifier: AGPL-3.0-or-later

import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { DEFAULT_BACKGROUND } from "./background";

let items: Map<string, string>;
const load = () => import("./lastBackground");

beforeEach(() => {
  vi.resetModules();
  items = new Map();
  vi.stubGlobal("window", {
    localStorage: {
      getItem: (key: string) => items.get(key) ?? null,
      setItem: (key: string, value: string) => void items.set(key, value),
    },
  });
});
afterEach(() => vi.unstubAllGlobals());

describe("the last background on this device (spec §13, §20)", () => {
  it("nothing chosen: new boards get none (the default)", async () => {
    const { backgroundForNewBoard, readLastBackground } = await load();
    expect(readLastBackground()).toBeNull();
    expect(backgroundForNewBoard()).toBeNull();
  });

  it("keeps the last choice in canvas.lastBackground; new boards take it", async () => {
    const { backgroundForNewBoard, LAST_BACKGROUND_KEY, rememberBackground } = await load();
    const paper = { ...DEFAULT_BACKGROUND, color: "#ffffff", pattern: "graph" as const };
    rememberBackground(paper);
    expect(LAST_BACKGROUND_KEY).toBe("canvas.lastBackground");
    expect(JSON.parse(items.get(LAST_BACKGROUND_KEY)!)).toEqual(paper);
    expect(backgroundForNewBoard()).toEqual(paper);
    // Back to the default: a new board stores nothing for it.
    rememberBackground(DEFAULT_BACKGROUND);
    expect(backgroundForNewBoard()).toBeNull();
  });

  it("ignores a damaged entry", async () => {
    items.set("canvas.lastBackground", "{not json");
    const { readLastBackground } = await load();
    expect(readLastBackground()).toBeNull();
  });
});
