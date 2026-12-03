// SPDX-License-Identifier: AGPL-3.0-or-later

import { notificationsRoute } from "@/server/apple/notifications";

// App Store Server Notifications V2 (docs/BILLING.md, "Apple setup").
export const runtime = "nodejs";
export const preferredRegion = "arn1";
export const dynamic = "force-dynamic";

export const POST = (request: Request) => notificationsRoute(request);
