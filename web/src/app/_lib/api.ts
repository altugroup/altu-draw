// SPDX-License-Identifier: AGPL-3.0-or-later

import { getApp } from "./store/account";

/**
 * Calls to this app's own server routes (`/api/**`): billing, account
 * deletion. They carry identifiers only — never notes, images or exports —
 * and the account's Supabase access token as a bearer token.
 */

export type ApiResult = { error: string | null; json: Record<string, unknown>; status: number };

export async function callApi(path: string, body: Record<string, unknown> = {}): Promise<ApiResult> {
  const token = await getApp().auth.freshToken();
  try {
    const response = await fetch(path, {
      body: JSON.stringify(body),
      headers: { Authorization: `Bearer ${token ?? ""}`, "Content-Type": "application/json" },
      method: "POST",
    });
    let json: Record<string, unknown> = {};
    try {
      json = (await response.json()) as Record<string, unknown>;
    } catch {
      // Not JSON (a 404 page): the route is not set up on this deployment.
    }
    const error = response.ok ? null : typeof json.error === "string" ? json.error : response.status === 404 ? "not_configured" : "failed";
    return { error, json, status: response.status };
  } catch {
    return { error: "offline", json: {}, status: 0 };
  }
}
