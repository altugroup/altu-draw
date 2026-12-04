// SPDX-License-Identifier: AGPL-3.0-or-later

import { reviewCodeRoute } from "@/server/auth/review";

// The App Review demo sign-in (spec §17.1; docs/SUPABASE-CLOUD-SETUP.md §1.9).
export const runtime = "nodejs";
export const preferredRegion = "arn1";
export const dynamic = "force-dynamic";

export const POST = (request: Request) => reviewCodeRoute(request);
