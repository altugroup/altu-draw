// SPDX-License-Identifier: AGPL-3.0-or-later

import { LegalPage, legalMetadata } from "../../_components/LegalPage";

export const generateMetadata = () => legalMetadata("support", "sv");

export default function Page() {
  return <LegalPage doc="support" lang="sv" />;
}
