// SPDX-License-Identifier: AGPL-3.0-or-later

import { AuthGate } from "../../_components/AuthGate";
import { CanvasPage } from "../../_components/library/CanvasPage";

export default async function Canvas({
  params,
}: {
  params: Promise<{ id: string }>;
}) {
  const { id } = await params;
  return (
    <AuthGate>
      <CanvasPage id={decodeURIComponent(id)} />
    </AuthGate>
  );
}
