// SPDX-License-Identifier: AGPL-3.0-or-later

import { createClient, type SupabaseClient } from "@supabase/supabase-js";

/**
 * The daily clean-up, so that "deleted items are gone after 30 days" holds
 * for an account that never opens the app again:
 *
 *   a. Trash: every canvas that has been in the Trash for 30 days is removed
 *      for good, files first (only those nothing else of the account uses),
 *      then the row (its board, patches and file records go with it); then
 *      the trashed folders that are empty by now.
 *   b. Orphans: Storage objects no board and no sticker refers to.
 *   c. Operational data past its retention (audit log, billing events,
 *      deletion log).
 *
 * Identifiers only: it reads ids and object names, never a board's content.
 * Written over a small set of ports so it can be tested with fakes and run
 * both from the web server's cron route and from the self-host command
 * (tools/src/purge.ts). This file imports nothing from the web app, so plain
 * Node can load it.
 */

export type PurgeNode = { id: string; kind: string; owner_id: string };

export type PurgePorts = {
  /** Trashed nodes past the retention: canvases first, then folders with no child left. */
  candidates(days: number, limit: number): Promise<PurgeNode[]>;
  /** Hard-deletes the node if it is still in the Trash; false when it no longer is. */
  deleteNode(node: PurgeNode): Promise<boolean>;
  /** Storage object names of the board's files that nothing else of the account uses. */
  listUnused(boardId: string): Promise<string[]>;
  /** Milliseconds. */
  now(): number;
  /** Storage object names nothing refers to (the SQL applies the one-hour grace). */
  orphans(limit: number): Promise<string[]>;
  /** Deletes operational data past its retention. */
  prune(): Promise<void>;
  /**
   * Re-checked just before anything is removed: the node is still in the
   * Trash and past the retention (it was not restored a moment ago), and a
   * folder still has no child.
   */
  purgeable(node: PurgeNode, days: number): Promise<boolean>;
  /** Removes objects from the `files` bucket through the Storage API. */
  removeObjects(paths: string[]): Promise<void>;
};

export type PurgeOptions = {
  /** Stop starting new work after this long (ms). The route's limit is 60 s. */
  budgetMs: number;
  /** Days in the Trash before an item is removed. */
  days: number;
  /** Most nodes looked at per call. */
  maxNodes: number;
  /** Most orphaned objects removed per call. */
  maxOrphans: number;
  /** Orphans asked for per request. */
  orphanPage: number;
  /** Candidates asked for per request. */
  pageSize: number;
  /** Objects per Storage remove request. */
  removeBatch: number;
  /** Told about each failure (a step name, an id, the error): for the log. Identifiers only. */
  report?: (message: string) => void;
};

export const PURGE_DEFAULTS: PurgeOptions = {
  budgetMs: 50_000,
  days: 30,
  maxNodes: 500,
  maxOrphans: 2000,
  orphanPage: 500,
  pageSize: 200,
  removeBatch: 100,
};

export type PurgeResult = {
  /** Canvases removed for good. */
  canvases: number;
  /** Items that failed and were left for the next run. */
  errors: number;
  /** Files of purged canvases removed from Storage. */
  files: number;
  /** Folders removed for good. */
  folders: number;
  /** True when a cap or the time budget stopped the run with work left: call again. */
  more: boolean;
  /** Orphaned objects removed from Storage. */
  orphans: number;
};

export async function runPurge(ports: PurgePorts, overrides: Partial<PurgeOptions> = {}): Promise<PurgeResult> {
  const options = { ...PURGE_DEFAULTS, ...overrides };
  const result: PurgeResult = { canvases: 0, errors: 0, files: 0, folders: 0, more: false, orphans: 0 };
  const started = ports.now();
  const outOfTime = () => ports.now() - started >= options.budgetMs;
  const failed = (what: string, error: unknown): void => {
    result.errors += 1;
    options.report?.(`purge: ${what} failed: ${error instanceof Error ? error.message : String(error)}`);
  };

  const remove = async (paths: string[]): Promise<void> => {
    for (let from = 0; from < paths.length; from += options.removeBatch) {
      await ports.removeObjects(paths.slice(from, from + options.removeBatch));
    }
  };

  // a. The Trash. Asked again after every page: removing the canvases of a
  // folder (and its sub-folders) is what makes the folder a candidate. A node
  // is tried once per run, so one that fails cannot hold the loop.
  const tried = new Set<string>();
  trash: for (;;) {
    if (outOfTime()) {
      result.more = true;
      break;
    }
    let page: PurgeNode[];
    try {
      page = await ports.candidates(options.days, options.pageSize);
    } catch (error) {
      failed("listing the Trash", error);
      break;
    }
    const fresh = page.filter((node) => !tried.has(node.id));
    if (fresh.length === 0) {
      // A full page of nodes that all failed or were skipped may hide more behind it.
      if (page.length >= options.pageSize) result.more = true;
      break;
    }
    for (const node of fresh) {
      if (tried.size >= options.maxNodes || outOfTime()) {
        result.more = true;
        break trash;
      }
      tried.add(node.id);
      try {
        if (!(await ports.purgeable(node, options.days))) continue;
        if (node.kind === "canvas") {
          // Files first: after the row is gone nothing names them any more.
          const paths = await ports.listUnused(node.id);
          await remove(paths);
          result.files += paths.length;
          if (await ports.deleteNode(node)) result.canvases += 1;
        } else if (await ports.deleteNode(node)) {
          result.folders += 1;
        }
      } catch (error) {
        failed(`${node.kind} ${node.id}`, error);
      }
    }
  }

  // b. Orphans.
  const swept = new Set<string>();
  for (;;) {
    if (outOfTime() || swept.size >= options.maxOrphans) {
      result.more = true;
      break;
    }
    const limit = Math.min(options.orphanPage, options.maxOrphans - swept.size);
    try {
      const listed = await ports.orphans(limit);
      const paths = listed.filter((path) => !swept.has(path));
      // Listed again after being removed: Storage did not remove them. Stop, do not spin.
      if (paths.length < listed.length) failed("orphan sweep", new Error("objects were listed again after being removed"));
      if (paths.length === 0) break;
      for (const path of paths) swept.add(path);
      await remove(paths);
      result.orphans += paths.length;
      if (listed.length < limit) break;
    } catch (error) {
      failed("orphan sweep", error);
      break;
    }
  }

  // c. Retention of operational data. Cheap, so it runs even when time is up.
  try {
    await ports.prune();
  } catch (error) {
    failed("pruning operational data", error);
  }

  return result;
}

const BUCKET = "files";
const DAY_MS = 24 * 60 * 60 * 1000;

/** The name of the SQL function behind `listUnused`. One place, should a service-role variant replace it. */
export const UNUSED_FILES_RPC = "unused_board_files";

/** The ports over a service-role Supabase client. */
export function supabasePurgePorts(client: SupabaseClient, now: () => number = Date.now): PurgePorts {
  const must = <T>(what: string, answer: { data: T | null; error: { message: string } | null }): T | null => {
    if (answer.error) throw new Error(`${what} failed: ${answer.error.message}`);
    return answer.data;
  };
  return {
    async candidates(days, limit) {
      const rows = must("purge_candidates", await client.rpc("purge_candidates", { p_days: days, p_limit: limit }));
      return ((rows ?? []) as PurgeNode[]).map((row) => ({ id: row.id, kind: row.kind, owner_id: row.owner_id }));
    },

    async deleteNode(node) {
      const rows = must(
        "library_nodes delete",
        await client.from("library_nodes").delete().eq("id", node.id).eq("deleted", true).select("id")
      );
      return ((rows ?? []) as unknown[]).length > 0;
    },

    async listUnused(boardId) {
      const rows = must(UNUSED_FILES_RPC, await client.rpc(UNUSED_FILES_RPC, { p_board_id: boardId }));
      return ((rows ?? []) as { path: string }[]).map((row) => row.path);
    },

    now,

    async orphans(limit) {
      const rows = must("orphan_files", await client.rpc("orphan_files", { p_limit: limit }));
      return ((rows ?? []) as { path: string }[]).map((row) => row.path);
    },

    async prune() {
      must("prune_operational_data", await client.rpc("prune_operational_data"));
      // The free plan's read-only rule for accounts nobody has opened since
      // their plan ended (docs/billing-contract.md, apply_plan_lock).
      must("apply_plan_locks", await client.rpc("apply_plan_locks"));
    },

    async purgeable(node, days) {
      const row = must(
        "library_nodes read",
        await client.from("library_nodes").select("deleted,deleted_at").eq("id", node.id).maybeSingle()
      ) as { deleted: boolean; deleted_at: string | null } | null;
      if (!row?.deleted || !row.deleted_at || Date.parse(row.deleted_at) >= now() - days * DAY_MS) return false;
      if (node.kind === "canvas") return true;
      const children = must("library_nodes read", await client.from("library_nodes").select("id").eq("parent_id", node.id).limit(1));
      return ((children ?? []) as unknown[]).length === 0;
    },

    async removeObjects(paths) {
      if (paths.length === 0) return;
      must("storage remove", await client.storage.from(BUCKET).remove(paths));
    },
  };
}

/** A service-role client for the self-host command (the web server has its own in core.ts). */
export function purgeClient(url: string, serviceRoleKey: string): SupabaseClient {
  return createClient(url.replace(/\/+$/, ""), serviceRoleKey, {
    auth: { autoRefreshToken: false, detectSessionInUrl: false, persistSession: false },
  });
}
