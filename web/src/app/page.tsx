// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { Landing, landingMetadata } from "./(site)/_landing/Landing";
import { isAltuHosted } from "./(site)/_lib/site";

/**
 * "/" — on Altu's hosted service (ALTU_HOSTED=1) the public landing page;
 * everywhere else (self-hosted copies, development) straight to the app,
 * which lives at /app.
 */
export const generateMetadata = (): Metadata => (isAltuHosted() ? landingMetadata("en") : {});

export default function Home() {
  if (!isAltuHosted()) redirect("/app");
  return <Landing lang="en" />;
}
