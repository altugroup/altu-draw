// SPDX-License-Identifier: AGPL-3.0-or-later

import { purgeRoute } from "@/server/maintenance/cron";

// The daily clean-up, called by a scheduler (docs/BILLING.md, "Maintenance and account deletion").
export const runtime = "nodejs";
export const preferredRegion = "arn1";
export const dynamic = "force-dynamic";
// Work stops itself after about 50 seconds; this is the platform's limit above it.
export const maxDuration = 60;

// Vercel Cron calls with GET; a self-host timer may use either.
export const GET = (request: Request) => purgeRoute(request);
export const POST = (request: Request) => purgeRoute(request);
