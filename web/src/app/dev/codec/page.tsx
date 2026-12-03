// SPDX-License-Identifier: AGPL-3.0-or-later

import { notFound } from "next/navigation";
import { CodecBench } from "./CodecBench";

/**
 * Development only: lets the browser checks (web/e2e/account.mjs) time the
 * board codec in a real browser. A production build answers 404.
 */
export default function CodecPage() {
  if (process.env.NODE_ENV !== "development") notFound();
  return <CodecBench />;
}
