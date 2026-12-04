// SPDX-License-Identifier: AGPL-3.0-or-later

import "server-only";

import { admin, configured, cronAuthorized, env, fail, json, notConfigured, type Admin } from "../core";
import { mailConfigured, mailer, type Mailer } from "../email";

/**
 * `GET|POST /api/maintenance/report-alert`: tells a person that abuse reports
 * arrived (spec/collaboration.md §13), so the "reviewed within 24 hours"
 * promise holds without anyone watching the database. Called hourly by a
 * scheduler with `Authorization: Bearer $CRON_SECRET`.
 *
 * Looks at reports made in the last `windowMinutes` (a little longer than the
 * schedule, so none falls between two runs; one may be counted twice) and, if
 * there are any, mails REPORT_ALERT_TO with counts, reasons and report ids
 * only: never the details text, names or board content.
 *
 * 404 unless CRON_SECRET, REPORT_ALERT_TO, mail and the service key are set.
 */
export type ReportRow = { created_at: string; id: string; reason: string };

export async function runReportAlert(
  deps: { listRecent: (sinceIso: string) => Promise<ReportRow[]>; countOpen: () => Promise<number>; send: Mailer; to: string },
  now = new Date(),
  windowMinutes = 65
): Promise<{ mailed: boolean; new: number; open: number }> {
  const since = new Date(now.getTime() - windowMinutes * 60_000).toISOString();
  const recent = await deps.listRecent(since);
  if (recent.length === 0) return { mailed: false, new: 0, open: await deps.countOpen() };
  const open = await deps.countOpen();
  const lines = recent.map((r) => `- ${r.created_at}  ${r.reason}  ${r.id}`);
  await deps.send({
    to: deps.to,
    subject: `Altu Draw: ${recent.length} new abuse report${recent.length === 1 ? "" : "s"} (${open} open)`,
    text: [
      `${recent.length} new report(s) in the last hour; ${open} open in total.`,
      "",
      ...lines,
      "",
      "Review in Supabase (table public.abuse_reports) within 24 hours, then set status to reviewing, actioned or dismissed.",
    ].join("\n"),
  });
  return { mailed: true, new: recent.length, open };
}

export function supabaseReportPorts(client: Admin) {
  return {
    listRecent: async (sinceIso: string) => {
      const { data, error } = await client
        .from("abuse_reports")
        .select("id, reason, created_at")
        .gte("created_at", sinceIso)
        .order("created_at", { ascending: true })
        .limit(200);
      if (error) throw new Error(error.message);
      return (data ?? []) as ReportRow[];
    },
    countOpen: async () => {
      const { count, error } = await client.from("abuse_reports").select("id", { count: "exact", head: true }).eq("status", "open");
      if (error) throw new Error(error.message);
      return count ?? 0;
    },
  };
}

export async function reportAlertRoute(request: Request): Promise<Response> {
  if (!configured("CRON_SECRET", "REPORT_ALERT_TO", "SUPABASE_SERVICE_ROLE_KEY") || !mailConfigured()) return notConfigured();
  if (!cronAuthorized(request)) return fail(401, "unauthorized");
  try {
    const result = await runReportAlert({ ...supabaseReportPorts(admin()), send: mailer(), to: env("REPORT_ALERT_TO")! });
    return json(result);
  } catch {
    console.error("[report-alert] failed");
    return fail(500, "report_alert_failed");
  }
}
