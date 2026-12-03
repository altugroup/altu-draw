// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * The daily clean-up as a command, for a self-hosted copy (a systemd timer
 * or cron): removes for good what has been in the Trash for 30 days, Storage
 * objects nothing refers to, and operational data past its retention. The
 * same code as the web server's /api/maintenance/purge route
 * (web/src/server/maintenance/purge.ts); it talks to Supabase directly, so
 * the web server need not be running.
 *
 *   SUPABASE_URL=… SUPABASE_SERVICE_ROLE_KEY=… pnpm --filter @altu-canvas/tools run purge
 *
 * Prints the counts as one line of JSON. Runs again while there is more to
 * do (at most ten rounds). Exit code 1 when something failed, so a timer
 * reports it; whatever failed is tried again on the next run.
 */

type PurgeResult = { canvases: number; errors: number; files: number; folders: number; more: boolean; orphans: number };

// The web app's module, loaded by address: its sources are type-checked by
// the web package (under its own compiler settings), not by this one, so
// only the three functions used here are described.
type PurgeModule = {
  purgeClient(url: string, serviceRoleKey: string): unknown;
  runPurge(ports: unknown, options?: { report?: (message: string) => void }): Promise<PurgeResult>;
  supabasePurgePorts(client: unknown): unknown;
};
const { purgeClient, runPurge, supabasePurgePorts } = (await import(
  new URL("../../web/src/server/maintenance/purge.ts", import.meta.url).href
)) as PurgeModule;

const url = process.env.SUPABASE_URL;
const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
if (!url || !key) {
  console.error("purge: set SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY.");
  process.exit(2);
}

const ports = supabasePurgePorts(purgeClient(url, key));
const total: PurgeResult = { canvases: 0, errors: 0, files: 0, folders: 0, more: false, orphans: 0 };
for (let round = 0; round < 10; round += 1) {
  const result = await runPurge(ports, { report: (message) => console.error(message) });
  total.canvases += result.canvases;
  total.errors += result.errors;
  total.files += result.files;
  total.folders += result.folders;
  total.orphans += result.orphans;
  total.more = result.more;
  if (!result.more || result.errors > 0) break;
}
console.log(JSON.stringify(total));
process.exit(total.errors > 0 ? 1 : 0);
