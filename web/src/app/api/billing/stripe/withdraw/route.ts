// SPDX-License-Identifier: AGPL-3.0-or-later

import { liveDeps } from "@/server/stripe/deps";
import { handleWithdraw } from "@/server/stripe/withdraw";

// The statutory withdraw-from-contract function (plain Stripe only). The logic is in src/server/stripe/withdraw.ts.
// Identifiers only: no note content, image or export passes through here.

export const runtime = "nodejs";
export const preferredRegion = "arn1";
export const dynamic = "force-dynamic";

export const POST = (request: Request) => handleWithdraw(request, liveDeps);
