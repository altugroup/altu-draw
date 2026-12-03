// SPDX-License-Identifier: AGPL-3.0-or-later

import { liveDeps } from "@/server/stripe/deps";
import { handleCheckout } from "@/server/stripe/checkout";

// Starts a Stripe Checkout Session for the signed-in account. The logic is in src/server/stripe/checkout.ts.
// Identifiers only: no note content, image or export passes through here.

export const runtime = "nodejs";
export const preferredRegion = "arn1";
export const dynamic = "force-dynamic";

export const POST = (request: Request) => handleCheckout(request, liveDeps);
