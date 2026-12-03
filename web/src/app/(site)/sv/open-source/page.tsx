// SPDX-License-Identifier: AGPL-3.0-or-later

import { LegalPage, legalMetadata } from "../../_components/LegalPage";

export const generateMetadata = () => legalMetadata("open-source", "sv");

export default function Page() {
  return <LegalPage doc="open-source" lang="sv" />;
}
