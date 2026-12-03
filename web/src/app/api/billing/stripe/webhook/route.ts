// SPDX-License-Identifier: AGPL-3.0-or-later

import { liveDeps } from "@/server/stripe/deps";
import { handleWebhook } from "@/server/stripe/webhook";

// Receives Stripe's signed events (the raw body is verified). The logic is in src/server/stripe/webhook.ts.
// Identifiers only: no note content, image or export passes through here.

export const runtime = "nodejs";
export const preferredRegion = "arn1";
export const dynamic = "force-dynamic";

export const POST = (request: Request) => handleWebhook(request, liveDeps);
