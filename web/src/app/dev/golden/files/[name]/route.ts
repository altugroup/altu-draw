// SPDX-License-Identifier: AGPL-3.0-or-later

import { readFile } from "node:fs/promises";
import path from "node:path";

/**
 * Development only: the sample boards' pictures (fixtures/files/, named by
 * their SHA-256) for the golden-render page. A production build answers 404.
 */
export async function GET(_request: Request, { params }: { params: Promise<{ name: string }> }) {
  if (process.env.NODE_ENV !== "development") return new Response(null, { status: 404 });
  const { name } = await params;
  if (!/^[0-9a-f]{64}\.(jpg|png)$/.test(name)) return new Response(null, { status: 404 });
  try {
    const bytes = await readFile(path.join(process.cwd(), "..", "fixtures", "files", name));
    return new Response(new Uint8Array(bytes), {
      headers: { "content-type": name.endsWith(".png") ? "image/png" : "image/jpeg" },
    });
  } catch {
    return new Response(null, { status: 404 });
  }
}
