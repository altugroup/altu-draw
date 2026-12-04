// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { useEffect } from "react";
import { getApp } from "../../_lib/store/account";
import { openSettings, useDialogs } from "../../_lib/ui/dialogs";
import { Paywall } from "./Paywall";
import { Settings } from "./Settings";

/** Settings and the paywall, wherever the signed-in app is showing. */
export function AppDialogs() {
  const { paywall, settings } = useDialogs();
  // Back from confirming an account deletion with a provider: the dialog opens where it was left.
  useEffect(() => {
    if (getApp().auth.confirmation) openSettings("delete");
  }, []);
  return (
    <>
      {settings ? <Settings section={settings} /> : null}
      {paywall ? <Paywall key={paywall} reason={paywall} /> : null}
    </>
  );
}
