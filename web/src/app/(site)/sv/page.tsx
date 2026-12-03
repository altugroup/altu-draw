// SPDX-License-Identifier: AGPL-3.0-or-later

import { notFound } from "next/navigation";

import { Landing, landingMetadata } from "../_landing/Landing";
import { isAltuHosted } from "../_lib/site";

export const generateMetadata = () => (isAltuHosted() ? landingMetadata("sv") : {});

/** Swedish landing page. The English one is mounted at "/" by the app. */
export default function Page() {
  if (!isAltuHosted()) notFound();
  return <Landing lang="sv" />;
}
