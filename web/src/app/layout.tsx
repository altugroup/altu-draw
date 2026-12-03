// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Metadata, Viewport } from "next";
import { Hanken_Grotesk } from "next/font/google";
// Design tokens generated from spec/tokens.json (`pnpm codegen`); globals.css
// and the CSS modules read them as var(--t-*).
import "./tokens.generated.css";
import "./globals.css";

const hanken = Hanken_Grotesk({
  display: "swap",
  subsets: ["latin"],
  variable: "--font-hanken",
});

export const metadata: Metadata = {
  description: "An infinite whiteboard.",
  robots: { follow: false, index: false },
  title: "Altu Draw",
};

// The board runs under the safe areas (viewport-fit=cover); UI keeps out of
// them with env(safe-area-inset-*). Never user-scalable=no or
// maximum-scale: the board blocks page zoom itself (spec §3.1).
export const viewport: Viewport = {
  colorScheme: "light",
  initialScale: 1,
  viewportFit: "cover",
  width: "device-width",
};

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html className={hanken.variable} lang="en">
      <body>{children}</body>
    </html>
  );
}
