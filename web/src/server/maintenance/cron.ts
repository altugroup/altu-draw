// SPDX-License-Identifier: AGPL-3.0-or-later

import "server-only";

import { admin, configured, cronAuthorized, fail, json, notConfigured } from "../core";
import { runPurge, supabasePurgePorts, type PurgeOptions, type PurgePorts } from "./purge";

/**
 * `GET|POST /api/maintenance/purge`, called by a scheduler with
 * `Authorization: Bearer $CRON_SECRET` (Vercel Cron sends exactly that with a
 * GET). 404 without `CRON_SECRET` or the service key, 401 without the secret.
 * Answers counts only.
 */
export async function purgeRoute(
  request: Request,
  deps?: { options?: Partial<PurgeOptions>; ports: PurgePorts }
): Promise<Response> {
  if (!configured("CRON_SECRET") || (!deps && !configured("SUPABASE_SERVICE_ROLE_KEY"))) return notConfigured();
  if (!cronAuthorized(request)) return fail(401, "unauthorized");
  try {
    const result = await runPurge(deps?.ports ?? supabasePurgePorts(admin()), { report: (message) => console.error(message), ...deps?.options });
    return json(result);
  } catch {
    return fail(500, "purge_failed");
  }
}
