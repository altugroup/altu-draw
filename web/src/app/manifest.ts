// SPDX-License-Identifier: AGPL-3.0-or-later
import type { MetadataRoute } from "next";

/** Web app manifest: name and icons for "Add to Home Screen" / install. */
export default function manifest(): MetadataRoute.Manifest {
  return {
    name: "Altu Draw",
    short_name: "Altu Draw",
    start_url: "/app",
    display: "standalone",
    background_color: "#2a3152",
    theme_color: "#333b61",
    icons: [
      { src: "/icons/web-icon-192.png", sizes: "192x192", type: "image/png" },
      { src: "/icons/web-icon-512.png", sizes: "512x512", type: "image/png" },
      { src: "/icons/web-maskable-512.png", sizes: "512x512", type: "image/png", purpose: "maskable" },
    ],
  };
}
