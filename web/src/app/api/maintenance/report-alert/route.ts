// SPDX-License-Identifier: AGPL-3.0-or-later

import { reportAlertRoute } from "@/server/maintenance/reportAlert";

// Hourly mail about new abuse reports (spec/collaboration.md §13).
export const runtime = "nodejs";
export const preferredRegion = "arn1";
export const dynamic = "force-dynamic";

export const GET = (request: Request) => reportAlertRoute(request);
export const POST = (request: Request) => reportAlertRoute(request);
