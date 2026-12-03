// SPDX-License-Identifier: AGPL-3.0-or-later

import { syncRoute } from "@/server/apple/sync";

// The iPad links a purchase to the signed-in account (docs/BILLING.md, "Apple setup").
export const runtime = "nodejs";
export const preferredRegion = "arn1";
export const dynamic = "force-dynamic";

export const POST = (request: Request) => syncRoute(request);
