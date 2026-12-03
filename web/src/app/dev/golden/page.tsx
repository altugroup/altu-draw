// SPDX-License-Identifier: AGPL-3.0-or-later

import { notFound } from "next/navigation";
import { GoldenStage } from "./GoldenStage";

/**
 * Development only: the page `pnpm fixtures:golden` drives to render the
 * sample boards (fixtures/golden/README.md). It shows nothing until the
 * script hands it a board. A production build answers 404.
 */
export default function GoldenPage() {
  if (process.env.NODE_ENV !== "development") notFound();
  return <GoldenStage />;
}
