// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import type { ReactNode } from "react";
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
  if (!isClient || !ready) return null;
  if (!user) return <SignIn sessionEnded={sessionEnded} />;
  // Signed in; the account's copy on this device is still being read.
  if (!accountReady) return null;
  return (
    <>
      {children}
      <AppDialogs />
    </>
  );
}
