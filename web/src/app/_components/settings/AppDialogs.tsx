// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { useDialogs } from "../../_lib/ui/dialogs";
import { Paywall } from "./Paywall";
import { Settings } from "./Settings";

/** Settings and the paywall, wherever the signed-in app is showing. */
export function AppDialogs() {
  const { paywall, settings } = useDialogs();
  return (
    <>
      {settings ? <Settings section={settings} /> : null}
      {paywall ? <Paywall key={paywall} reason={paywall} /> : null}
    </>
  );
}
