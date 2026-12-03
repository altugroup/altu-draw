// SPDX-License-Identifier: AGPL-3.0-or-later

import { fileURLToPath } from "node:url";
import { defineConfig } from "vitest/config";

// Unit tests for the pure engine code (codec, geometry, merge, ...).
// Test files live beside the code as `*.test.ts`. Shared cross-platform
// vectors are read from `<repo>/fixtures` (see `src/test/fixtures.ts`).
export default defineConfig({
  resolve: {
    alias: {
      "@": fileURLToPath(new URL("./src", import.meta.url)),
      // The marker package throws outside a server bundle; tests import server code directly.
      "server-only": fileURLToPath(new URL("./src/test/server-only.ts", import.meta.url)),
    },
  },
  test: {
    environment: "node",
    include: ["src/**/*.test.ts"],
    testTimeout: 30_000,
  },
});
