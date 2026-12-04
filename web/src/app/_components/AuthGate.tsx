// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { useState, type ReactNode } from "react";
import { captureLink } from "../_lib/share/pendingLink";
import { SHARE_STRINGS } from "../_lib/share/strings";
import { useStrings } from "../_lib/i18n";
import { useAppState, useIsClient } from "../_lib/store/useStore";
import { AppDialogs } from "./settings/AppDialogs";
import { SignIn } from "./SignIn";

/**
 * The app needs an account (docs/PLAN.md §5): without one this shows the
 * sign-in page instead of its children. A signed-in device opens straight
 * away, offline too.
 */
export function AuthGate({ children }: { children: ReactNode }) {
  const isClient = useIsClient();
  const { accountReady, ready, sessionEnded, user } = useAppState();
  const { lang } = useStrings();
  // A shared board's or folder's link: its key leaves the address bar at
  // once and waits in this tab until the link is opened, signing in
  // included (spec/collaboration.md §1.2, §1.4).
  const [link] = useState(() => (typeof window === "undefined" ? null : captureLink()));
  if (!isClient || !ready) return null;
  if (!user) return <SignIn lead={link ? SHARE_STRINGS[lang].signInToOpen : undefined} sessionEnded={sessionEnded} />;
  // Signed in; the account's copy on this device is still being read.
  if (!accountReady) return null;
  return (
    <>
      {children}
      <AppDialogs />
    </>
  );
}
