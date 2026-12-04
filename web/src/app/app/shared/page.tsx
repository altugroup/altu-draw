// SPDX-License-Identifier: AGPL-3.0-or-later

import { Suspense } from "react";
import { AuthGate } from "../../_components/AuthGate";
import { SharedPage } from "../../_components/share/SharedPage";

/** Shared with me (spec/collaboration.md §1.9). */
export default function Shared() {
  return (
    <AuthGate>
      <Suspense>
        <SharedPage />
      </Suspense>
    </AuthGate>
  );
}
