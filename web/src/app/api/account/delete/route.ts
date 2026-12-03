// SPDX-License-Identifier: AGPL-3.0-or-later

import { deleteAccountRoute } from "@/server/account/delete";

// Erases the signed-in account (docs/BILLING.md, "Maintenance and account deletion").
export const runtime = "nodejs";
export const preferredRegion = "arn1";
export const dynamic = "force-dynamic";

export const POST = (request: Request) => deleteAccountRoute(request);
