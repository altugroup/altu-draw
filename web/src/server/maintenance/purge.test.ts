// SPDX-License-Identifier: AGPL-3.0-or-later

import { afterEach, describe, expect, it, vi } from "vitest";

import { purgeRoute } from "./cron";
import { runPurge, type PurgeNode, type PurgePorts } from "./purge";

const DAY = 24 * 60 * 60 * 1000;
const HOUR = 60 * 60 * 1000;
const NOW = Date.UTC(2027, 0, 15);
const OWNER = "11111111-1111-4111-8111-111111111111";

type Node = { deletedAt: number | null; id: string; kind: "canvas" | "folder"; owner: string; parent: string | null };
type FileRow = { board: string; createdAt: number; hash: string; owner: string };

/**
 * A small model of the database and Storage with the rules of the SQL
 * functions (docs/billing-contract.md), plus a record of every call.
 */
function world() {
  const state = {
    calls: [] as string[],
    clock: NOW,
    files: [] as FileRow[],
    nodes: [] as Node[],
    objects: new Map<string, number>(), // path → created at
    pruned: 0,
    stickers: [] as { hashes: string[]; owner: string }[],
    /** Milliseconds every port call takes. */
    tick: 0,
  };
  const path = (owner: string, hash: string) => `${owner}/${hash}.png`;
  const spend = (call: string) => {
    state.calls.push(call);
    state.clock += state.tick;
  };
  const trashedLongEnough = (node: Node, days: number) => node.deletedAt !== null && node.deletedAt < state.clock - days * DAY;
  const removeNode = (id: string) => {
    for (const child of state.nodes.filter((node) => node.parent === id)) removeNode(child.id);
    state.nodes = state.nodes.filter((node) => node.id !== id);
    state.files = state.files.filter((file) => file.board !== id); // cascade
  };

  const ports: PurgePorts = {
    async candidates(days, limit) {
      spend("candidates");
      const old = state.nodes.filter((node) => trashedLongEnough(node, days));
      const canvases = old.filter((node) => node.kind === "canvas");
      const folders = old.filter((node) => node.kind === "folder" && !state.nodes.some((child) => child.parent === node.id));
      return [...canvases, ...folders].slice(0, limit).map((node): PurgeNode => ({ id: node.id, kind: node.kind, owner_id: node.owner }));
    },
    async deleteNode(node) {
      spend(`delete ${node.id}`);
      const found = state.nodes.find((candidate) => candidate.id === node.id);
      if (!found || found.deletedAt === null) return false;
      removeNode(node.id);
      return true;
    },
    async listUnused(boardId) {
      spend(`unused ${boardId}`);
      return state.files
        .filter((file) => file.board === boardId && file.createdAt < state.clock - HOUR)
        .filter((file) => !state.files.some((other) => other.owner === file.owner && other.hash === file.hash && other.board !== boardId))
        .filter((file) => !state.stickers.some((sticker) => sticker.owner === file.owner && sticker.hashes.includes(file.hash)))
        .map((file) => path(file.owner, file.hash));
    },
    now: () => state.clock,
    async orphans(limit) {
      spend("orphans");
      return [...state.objects.entries()]
        .filter(([, createdAt]) => createdAt < state.clock - HOUR)
        .map(([name]) => name)
        .filter((name) => {
          const [owner, file] = name.split("/");
          const hash = file.split(".")[0];
          const used = state.files.some((row) => row.owner === owner && row.hash === hash);
          const stuck = state.stickers.some((sticker) => sticker.owner === owner && sticker.hashes.includes(hash));
          return !used && !stuck;
        })
        .slice(0, limit);
    },
    async prune() {
      spend("prune");
      state.pruned += 1;
    },
    async purgeable(node, days) {
      spend(`check ${node.id}`);
      const found = state.nodes.find((candidate) => candidate.id === node.id);
      if (!found || !trashedLongEnough(found, days)) return false;
      return found.kind === "canvas" || !state.nodes.some((child) => child.parent === found.id);
    },
    async removeObjects(paths) {
      spend(`remove ${paths.join(",")}`);
      for (const name of paths) state.objects.delete(name);
    },
  };

  const add = {
    canvas(id: string, options: { owner?: string; parent?: string | null; trashedDaysAgo?: number | null } = {}) {
      const trashed = options.trashedDaysAgo ?? null;
      state.nodes.push({ deletedAt: trashed === null ? null : NOW - trashed * DAY, id, kind: "canvas", owner: options.owner ?? OWNER, parent: options.parent ?? null });
    },
    file(board: string, hash: string, options: { ageHours?: number; owner?: string } = {}) {
      const owner = options.owner ?? OWNER;
      const createdAt = NOW - (options.ageHours ?? 24 * 60) * HOUR;
      state.files.push({ board, createdAt, hash, owner });
      state.objects.set(path(owner, hash), createdAt);
    },
    folder(id: string, options: { parent?: string | null; trashedDaysAgo?: number | null } = {}) {
      const trashed = options.trashedDaysAgo ?? null;
      state.nodes.push({ deletedAt: trashed === null ? null : NOW - trashed * DAY, id, kind: "folder", owner: OWNER, parent: options.parent ?? null });
    },
    object(owner: string, hash: string, ageHours: number) {
      state.objects.set(path(owner, hash), NOW - ageHours * HOUR);
    },
  };

  return { add, path, ports, state };
}

const ids = (nodes: Node[]) => nodes.map((node) => node.id).sort();

describe("the purge", () => {
  it("removes a canvas trashed 31 days ago: its unshared file first, then the row", async () => {
    const { add, path, ports, state } = world();
    add.canvas("old", { trashedDaysAgo: 31 });
    add.file("old", "aaa");
    const result = await runPurge(ports);
    expect(result).toEqual({ canvases: 1, errors: 0, files: 1, folders: 0, more: false, orphans: 0 });
    expect(state.nodes).toEqual([]);
    expect(state.objects.has(path(OWNER, "aaa"))).toBe(false);
    const order = ["check old", "unused old", `remove ${path(OWNER, "aaa")}`, "delete old"].map((call) => state.calls.indexOf(call));
    expect(order.every((index) => index >= 0)).toBe(true);
    expect([...order].sort((a, b) => a - b)).toEqual(order);
  });

  it("leaves canvases trashed less than 30 days ago, and canvases not in the Trash", async () => {
    const { add, ports, state } = world();
    add.canvas("recent", { trashedDaysAgo: 29 });
    add.canvas("live");
    add.file("recent", "aaa");
    add.file("live", "bbb");
    const result = await runPurge(ports);
    expect(result).toMatchObject({ canvases: 0, files: 0, orphans: 0 });
    expect(ids(state.nodes)).toEqual(["live", "recent"]);
    expect(state.objects.size).toBe(2);
  });

  it("keeps a file that a live board of the account also uses", async () => {
    const { add, path, ports, state } = world();
    add.canvas("old", { trashedDaysAgo: 40 });
    add.canvas("live");
    add.file("old", "shared");
    add.file("live", "shared");
    add.file("old", "own");
    const result = await runPurge(ports);
    expect(result).toMatchObject({ canvases: 1, files: 1, orphans: 0 });
    expect(ids(state.nodes)).toEqual(["live"]);
    expect(state.objects.has(path(OWNER, "shared"))).toBe(true);
    expect(state.objects.has(path(OWNER, "own"))).toBe(false);
  });

  it("keeps a file a sticker uses, and another account's file with the same hash", async () => {
    const other = "22222222-2222-4222-8222-222222222222";
    const { add, path, ports, state } = world();
    add.canvas("old", { trashedDaysAgo: 40 });
    add.canvas("theirs", { owner: other });
    add.file("old", "stuck");
    add.file("old", "same");
    add.file("theirs", "same", { owner: other });
    state.stickers.push({ hashes: ["stuck"], owner: OWNER });
    await runPurge(ports);
    expect(state.objects.has(path(OWNER, "stuck"))).toBe(true);
    expect(state.objects.has(path(OWNER, "same"))).toBe(false);
    expect(state.objects.has(path(other, "same"))).toBe(true);
  });

  it("does not delete a folder that still has a child", async () => {
    const { add, ports, state } = world();
    add.folder("folder", { trashedDaysAgo: 40 });
    add.canvas("kept", { parent: "folder", trashedDaysAgo: 5 });
    const result = await runPurge(ports);
    expect(result).toMatchObject({ canvases: 0, folders: 0 });
    expect(ids(state.nodes)).toEqual(["folder", "kept"]);
  });

  it("does not delete a folder with a child even if it is listed as a candidate", async () => {
    const { add, ports, state } = world();
    add.folder("folder", { trashedDaysAgo: 40 });
    add.canvas("kept", { parent: "folder" });
    const listed = { ...ports, candidates: async (): Promise<PurgeNode[]> => [{ id: "folder", kind: "folder", owner_id: OWNER }] };
    const result = await runPurge(listed);
    expect(result).toMatchObject({ folders: 0 });
    expect(ids(state.nodes)).toEqual(["folder", "kept"]);
    expect(state.calls).not.toContain("delete folder");
  });

  it("removes a trashed folder once its canvases and sub-folders are gone, in the same run", async () => {
    const { add, ports, state } = world();
    add.folder("outer", { trashedDaysAgo: 40 });
    add.folder("inner", { parent: "outer", trashedDaysAgo: 40 });
    add.canvas("deep", { parent: "inner", trashedDaysAgo: 40 });
    add.file("deep", "aaa");
    const result = await runPurge(ports);
    expect(result).toEqual({ canvases: 1, errors: 0, files: 1, folders: 2, more: false, orphans: 0 });
    expect(state.nodes).toEqual([]);
    expect(state.objects.size).toBe(0);
  });

  it("leaves a canvas that was restored between the listing and the purge, with its files", async () => {
    const { add, ports, state } = world();
    add.canvas("old", { trashedDaysAgo: 40 });
    add.file("old", "aaa");
    const restoring: PurgePorts = {
      ...ports,
      async candidates(days, limit) {
        const page = await ports.candidates(days, limit);
        for (const node of state.nodes) node.deletedAt = null; // the user restores it now
        return page;
      },
    };
    const result = await runPurge(restoring);
    expect(result).toMatchObject({ canvases: 0, files: 0 });
    expect(ids(state.nodes)).toEqual(["old"]);
    expect(state.objects.size).toBe(1);
  });

  it("sweeps orphaned objects older than an hour and nothing else", async () => {
    const { add, path, ports, state } = world();
    add.canvas("live");
    add.file("live", "used");
    add.object(OWNER, "orphan", 5);
    add.object(OWNER, "justuploaded", 0.5);
    add.object(OWNER, "sticker", 5);
    state.stickers.push({ hashes: ["sticker"], owner: OWNER });
    const result = await runPurge(ports);
    expect(result).toEqual({ canvases: 0, errors: 0, files: 0, folders: 0, more: false, orphans: 1 });
    expect([...state.objects.keys()].sort()).toEqual([path(OWNER, "justuploaded"), path(OWNER, "sticker"), path(OWNER, "used")].sort());
  });

  it("collects as an orphan the file of a purged canvas that was recorded less than an hour ago, later", async () => {
    const { add, path, ports, state } = world();
    add.canvas("old", { trashedDaysAgo: 40 });
    add.file("old", "late", { ageHours: 0.5 });
    expect(await runPurge(ports)).toMatchObject({ canvases: 1, files: 0, orphans: 0 });
    expect(state.objects.has(path(OWNER, "late"))).toBe(true);
    state.clock += 2 * HOUR;
    expect(await runPurge(ports)).toMatchObject({ orphans: 1 });
    expect(state.objects.size).toBe(0);
  });

  it("prunes operational data on every run", async () => {
    const { ports, state } = world();
    await runPurge(ports);
    expect(state.pruned).toBe(1);
    expect(state.calls.at(-1)).toBe("prune");
  });

  it("stops at the node cap and says there is more", async () => {
    const { add, ports, state } = world();
    for (let index = 0; index < 7; index += 1) add.canvas(`c${index}`, { trashedDaysAgo: 40 });
    const first = await runPurge(ports, { maxNodes: 3, pageSize: 2 });
    expect(first).toMatchObject({ canvases: 3, more: true });
    expect(state.nodes).toHaveLength(4);
    const second = await runPurge(ports, { maxNodes: 10, pageSize: 2 });
    expect(second).toMatchObject({ canvases: 4, more: false });
    expect(state.nodes).toEqual([]);
  });

  it("stops at the orphan cap and says there is more", async () => {
    const { add, ports, state } = world();
    for (let index = 0; index < 5; index += 1) add.object(OWNER, `o${index}`, 5);
    expect(await runPurge(ports, { maxOrphans: 4, orphanPage: 2 })).toMatchObject({ more: true, orphans: 4 });
    expect(state.objects.size).toBe(1);
    expect(await runPurge(ports, { maxOrphans: 4, orphanPage: 2 })).toMatchObject({ more: false, orphans: 1 });
  });

  it("stops when the time budget is spent, still prunes, and says there is more", async () => {
    const { add, ports, state } = world();
    for (let index = 0; index < 50; index += 1) add.canvas(`c${index}`, { trashedDaysAgo: 40 });
    state.tick = 1000; // every call takes a second
    const result = await runPurge(ports, { budgetMs: 20_000 });
    expect(result.more).toBe(true);
    expect(result.canvases).toBeGreaterThan(0);
    expect(result.canvases).toBeLessThan(50);
    expect(state.pruned).toBe(1);
  });

  it("counts a failing canvas, leaves it and its files, and goes on with the rest", async () => {
    const { add, ports, state } = world();
    add.canvas("bad", { trashedDaysAgo: 40 });
    add.canvas("good", { trashedDaysAgo: 40 });
    add.file("bad", "aaa");
    const failing: PurgePorts = {
      ...ports,
      async removeObjects(paths) {
        if (paths.some((name) => name.includes("aaa"))) throw new Error("storage unavailable");
        return ports.removeObjects(paths);
      },
    };
    const result = await runPurge(failing);
    expect(result).toMatchObject({ canvases: 1, errors: 1, files: 0, more: false });
    expect(ids(state.nodes)).toEqual(["bad"]);
    expect(state.objects.size).toBe(1);
  });

  it("removes files in batches", async () => {
    const { add, ports, state } = world();
    add.canvas("old", { trashedDaysAgo: 40 });
    for (let index = 0; index < 250; index += 1) add.file("old", `h${index}`);
    expect(await runPurge(ports)).toMatchObject({ canvases: 1, files: 250 });
    const removes = state.calls.filter((call) => call.startsWith("remove "));
    expect(removes.map((call) => call.split(",").length)).toEqual([100, 100, 50]);
  });
});

describe("GET|POST /api/maintenance/purge", () => {
  afterEach(() => vi.unstubAllEnvs());

  const call = (method: string, secret?: string) =>
    new Request("https://draw.altu.se/api/maintenance/purge", { headers: secret ? { authorization: `Bearer ${secret}` } : {}, method });

  it("answers 404 without CRON_SECRET or the service key", async () => {
    vi.stubEnv("CRON_SECRET", "");
    vi.stubEnv("SUPABASE_SERVICE_ROLE_KEY", "key");
    expect((await purgeRoute(call("GET", "anything"))).status).toBe(404);
    vi.stubEnv("CRON_SECRET", "s3cret");
    vi.stubEnv("SUPABASE_SERVICE_ROLE_KEY", "");
    expect((await purgeRoute(call("GET", "s3cret"))).status).toBe(404);
  });

  it("answers 401 without the secret and does nothing", async () => {
    vi.stubEnv("CRON_SECRET", "s3cret");
    const { add, ports, state } = world();
    add.canvas("old", { trashedDaysAgo: 40 });
    for (const request of [call("GET"), call("POST", "wrong!"), call("GET", "s3cret-and-more")]) {
      const response = await purgeRoute(request, { ports });
      expect(response.status).toBe(401);
    }
    expect(state.calls).toEqual([]);
    expect(state.nodes).toHaveLength(1);
  });

  it("runs with the secret, by GET (Vercel Cron) or POST, and answers counts only", async () => {
    vi.stubEnv("CRON_SECRET", "s3cret");
    for (const method of ["GET", "POST"]) {
      const { add, ports } = world();
      add.canvas("old", { trashedDaysAgo: 40 });
      add.file("old", "aaa");
      add.object(OWNER, "orphan", 5);
      const response = await purgeRoute(call(method, "s3cret"), { ports });
      expect(response.status).toBe(200);
      expect(await response.json()).toEqual({ canvases: 1, errors: 0, files: 1, folders: 0, more: false, orphans: 1 });
    }
  });
});
