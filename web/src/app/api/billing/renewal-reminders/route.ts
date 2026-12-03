// SPDX-License-Identifier: AGPL-3.0-or-later

import { liveDeps } from "@/server/stripe/deps";
import { handleRenewalReminders } from "@/server/stripe/reminders";

// Sends the yearly renewal reminders; called by cron (plain Stripe only). The logic is in src/server/stripe/reminders.ts.
// Identifiers only: no note content, image or export passes through here.

export const runtime = "nodejs";
export const preferredRegion = "arn1";
export const dynamic = "force-dynamic";

export const GET = (request: Request) => handleRenewalReminders(request, liveDeps);
export const POST = GET;
