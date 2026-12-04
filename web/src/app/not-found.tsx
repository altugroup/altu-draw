// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Metadata } from "next";

import { NotFoundBody } from "./(site)/_components/NotFound";
import { SiteShell } from "./(site)/_components/SiteShell";

/**
 * Every unmatched URL, and every notFound() call (including the (site) pages
 * on self-hosted copies). Safe without ALTU_HOSTED: the footer hides Altu's
 * legal links there on its own.
 */
export const metadata: Metadata = {
  robots: { follow: false, index: false },
  title: "Page not found · Altu Draw",
};

export default function NotFound() {
  return (
    <SiteShell lang="en" tone="dark">
      <NotFoundBody />
    </SiteShell>
  );
}
