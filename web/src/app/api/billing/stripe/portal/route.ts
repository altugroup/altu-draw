// SPDX-License-Identifier: AGPL-3.0-or-later

import { liveDeps } from "@/server/stripe/deps";
import { handlePortal } from "@/server/stripe/portal";

// Opens the Stripe Customer Portal for the signed-in account. The logic is in src/server/stripe/portal.ts.
// Identifiers only: no note content, image or export passes through here.

export const runtime = "nodejs";
export const preferredRegion = "arn1";
export const dynamic = "force-dynamic";

export const POST = (request: Request) => handlePortal(request, liveDeps);
