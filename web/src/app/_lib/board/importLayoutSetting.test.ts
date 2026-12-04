// SPDX-License-Identifier: AGPL-3.0-or-later

import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

/** A localStorage stand-in on a fake `window`. */
function fakeWindow() {
  const items = new Map<string, string>();
  return {
    addEventListener: () => {},
    localStorage: {
      getItem: (key: string) => items.get(key) ?? null,
      setItem: (key: string, value: string) => void items.set(key, value),
    },
    items,
  };
}

let win: ReturnType<typeof fakeWindow>;
const load = async () => (await import("./importLayoutSetting")).importLayoutStore;

beforeEach(() => {
  vi.resetModules();
  win = fakeWindow();
  vi.stubGlobal("window", win);
});
afterEach(() => vi.unstubAllGlobals());

describe("importLayoutStore (spec §10.3)", () => {
  it("asks before the first choice, and keeps the answer", async () => {
    const store = await load();
    store.hydrate();
    expect(store.getSnapshot()).toEqual({ asking: false, layout: null });
    const pending = store.layoutForImport();
    expect(store.getSnapshot().asking).toBe(true);
    store.set("vertical");
    await expect(pending).resolves.toBe("vertical");
    expect(store.getSnapshot()).toEqual({ asking: false, layout: "vertical" });
    expect(win.items.get("canvas.importLayout")).toBe("vertical");
  });

  it("uses a stored choice without asking", async () => {
    win.items.set("canvas.importLayout", "horizontal");
    const store = await load();
    await expect(store.layoutForImport()).resolves.toBe("horizontal");
    expect(store.getSnapshot()).toEqual({ asking: false, layout: "horizontal" });
  });

  it("follows a choice stored after the store was read (another tab, a test)", async () => {
    const store = await load();
    store.hydrate();
    win.items.set("canvas.importLayout", "vertical");
    await expect(store.layoutForImport()).resolves.toBe("vertical");
  });

  it("leaving while asking goes on horizontally and stores nothing", async () => {
    const store = await load();
    const pending = store.layoutForImport();
    store.cancelAsk();
    await expect(pending).resolves.toBe("horizontal");
    expect(store.getSnapshot()).toEqual({ asking: false, layout: null });
    expect(win.items.has("canvas.importLayout")).toBe(false);
  });

  it("ignores a malformed entry", async () => {
    win.items.set("canvas.importLayout", "Vertical");
    const store = await load();
    store.hydrate();
    expect(store.getSnapshot().layout).toBeNull();
  });

  it("Settings changes the choice", async () => {
    win.items.set("canvas.importLayout", "horizontal");
    const store = await load();
    store.hydrate();
    store.set("vertical");
    await expect(store.layoutForImport()).resolves.toBe("vertical");
  });
});
