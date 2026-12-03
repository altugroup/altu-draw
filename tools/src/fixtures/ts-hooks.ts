// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * Lets Node run the web app's TypeScript directly (the fixture generators
 * import the engine): relative imports without an extension resolve to
 * `.ts`/`.tsx`, as the web's bundler resolves them. Loaded with `--import`.
 */

import { existsSync } from "node:fs";
import { registerHooks } from "node:module";
import { fileURLToPath } from "node:url";

registerHooks({
  resolve(specifier, context, nextResolve) {
    const relative = specifier.startsWith("./") || specifier.startsWith("../");
    if (relative && context.parentURL && !/\.(?:[cm]?[jt]sx?|json)$/.test(specifier)) {
      for (const suffix of [".ts", ".tsx", "/index.ts"]) {
        const url = new URL(specifier + suffix, context.parentURL);
        if (existsSync(fileURLToPath(url))) return { ...nextResolve(url.href, context), format: "module-typescript" };
      }
    }
    const resolved = nextResolve(specifier, context);
    return /\/web\/src\/.*\.tsx?$/.test(resolved.url) ? { ...resolved, format: "module-typescript" } : resolved;
  },
});
