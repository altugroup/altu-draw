// SPDX-License-Identifier: AGPL-3.0-or-later

import { Suspense } from "react";
import { AuthGate } from "../_components/AuthGate";
import { Library } from "../_components/library/Library";

/** The app's home: the signed-in account's library. */
export default function AppHome() {
  // The open folder comes from the query string, read on the client.
  return (
    <AuthGate>
      <Suspense>
        <Library />
      </Suspense>
    </AuthGate>
  );
}
