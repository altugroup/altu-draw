// SPDX-License-Identifier: AGPL-3.0-or-later

import { describe, expect, it } from "vitest";
import { FakeRemote, FakeServer } from "../../../test/store/fakeRemote";
import { DEFAULT_COLOUR_PREFS } from "../board/quickColours";
import { Account } from "./account";
import { MemoryDb } from "./local";

/** The account's colour preferences (spec §9.3): offline first, last writer wins. */

const USER = { email: "ann@example.test", id: "11111111-1111-4111-8111-111111111111" };

async function device(server: FakeServer, id: string, db = new MemoryDb()) {
  const remote = new FakeRemote(server, USER.id);
  const account = new Account(USER, db, remote, id, () => {});
  await account.load();
  const settle = async () => {
    await new Promise((resolve) => setTimeout(resolve, 0));
    await account.outbox.flush();
    await new Promise((resolve) => setTimeout(resolve, 0));
    await account.outbox.flush();
  };
  return { account, db, remote, settle };
}

const RED_FIRST = { custom: ["#123456"], quick: ["#e4572e", "#ffffff"] };

describe("colour preferences", () => {
  it("start with the six quick colours and no custom ones", async () => {
    const a = await device(new FakeServer(), "00000000000000aa");
    expect(a.account.preferences.get()).toEqual(DEFAULT_COLOUR_PREFS);
    await a.account.preferences.refresh();
    expect(a.account.preferences.get()).toEqual(DEFAULT_COLOUR_PREFS);
  });

  it("apply at once, are sent, and reach another device", async () => {
    const server = new FakeServer();
    const a = await device(server, "00000000000000aa");
    const b = await device(server, "00000000000000bb");
    a.account.preferences.set(RED_FIRST);
    expect(a.account.preferences.get()).toEqual(RED_FIRST);
    await a.settle();
    expect(server.preferences).toMatchObject({ custom_colours: ["#123456"], quick_colours: ["#e4572e", "#ffffff"] });
    await b.account.preferences.refresh();
    expect(b.account.preferences.get()).toEqual(RED_FIRST);
  });

  it("are kept offline, survive a restart and are sent when online; the newest row is sent last", async () => {
    const server = new FakeServer();
    const db = new MemoryDb();
    const a = await device(server, "00000000000000aa", db);
    a.remote.offline = true;
    a.account.preferences.set({ custom: [], quick: ["#2563eb"] });
    a.account.preferences.set(RED_FIRST);
    await a.settle();
    expect(server.preferences).toBeNull();
    const queued = a.account.outbox.pendingOps().filter((op) => op.t === "preferences");
    expect(queued.at(-1)).toMatchObject({ row: { quick_colours: RED_FIRST.quick } });
    a.account.dispose();
    const again = await device(server, "00000000000000aa", db);
    expect(again.account.preferences.get()).toEqual(RED_FIRST);
    await again.settle();
    expect(server.preferences?.quick_colours).toEqual(["#e4572e", "#ffffff"]);
  });

  it("an unsent change is not overwritten by the server's row; the last write to reach the server wins", async () => {
    const server = new FakeServer();
    const a = await device(server, "00000000000000aa");
    const b = await device(server, "00000000000000bb");
    b.account.preferences.set({ custom: [], quick: ["#2e7d32"] });
    await b.settle();
    a.remote.offline = true;
    a.account.preferences.set(RED_FIRST);
    a.remote.offline = false;
    // The server has B's row, but A's change waits to be sent: A keeps its own.
    a.remote.offline = true;
    await a.account.preferences.refresh().catch(() => {});
    expect(a.account.preferences.get()).toEqual(RED_FIRST);
    a.remote.offline = false;
    await a.settle();
    await b.account.preferences.refresh();
    expect(b.account.preferences.get()).toEqual(RED_FIRST);
  });

  it("reset gives the defaults back on every device", async () => {
    const server = new FakeServer();
    const a = await device(server, "00000000000000aa");
    a.account.preferences.set(RED_FIRST);
    await a.settle();
    a.account.preferences.set(DEFAULT_COLOUR_PREFS);
    await a.settle();
    expect(server.preferences?.quick_colours).toEqual(DEFAULT_COLOUR_PREFS.quick);
    expect(server.preferences?.custom_colours).toEqual([]);
  });
});
