# SPDX-License-Identifier: AGPL-3.0-or-later
#
# The web app as a standalone Next.js server. Build from the repository root:
#
#   docker build -f web/Dockerfile -t altu-draw-web .
#
# One image runs against any Supabase address. Next.js compiles
# NEXT_PUBLIC_* values into the JavaScript, so the build compiles in two
# placeholders instead, and the container writes the real values over them
# each time it starts (web/docker/runtime-config.mjs). Set at run time:
#
#   NEXT_PUBLIC_SUPABASE_URL        e.g. https://draw.example.com
#   NEXT_PUBLIC_SUPABASE_ANON_KEY   the server's anon key
#   NEXT_PUBLIC_AUTH_PROVIDERS      optional: apple,google — the "Sign in
#                                   with …" buttons; empty = emailed code only
#
# Build arguments (compiled in, a rebuild changes them):
#
#   NEXT_PUBLIC_SOURCE_URL   where the "Source code" link points (AGPL §13);
#                            set it when you build a modified copy
#   ALTU_HOSTED              "1" only for Altu's own instance (landing and
#                            legal pages); leave empty for a self-hosted copy

# Node 24.23.0 on Alpine 3.24; the digests pin the multi-platform images.
ARG NODE_IMAGE=node:24.23.0-alpine3.24@sha256:da569d43a16b0fb87cfd57abdbf55e8bf7175a19683ebca4328bbddb68061a4c
ARG ALPINE_IMAGE=alpine:3.24.4@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf

# ── Dependencies ───────────────────────────────────────────────────────────
FROM ${NODE_IMAGE} AS deps
ENV PNPM_HOME=/pnpm \
    COREPACK_ENABLE_DOWNLOAD_PROMPT=0 \
    CI=1
ENV PATH=$PNPM_HOME:$PATH
WORKDIR /repo
# Only what decides the dependency tree, so this layer is reused until the
# lockfile changes. pnpm itself is the version named in package.json.
COPY package.json pnpm-lock.yaml pnpm-workspace.yaml ./
COPY web/package.json web/
COPY web/e2e/package.json web/e2e/
COPY tools/package.json tools/
RUN corepack enable && corepack install
# The web app only: not the test browser driver, not the Supabase CLI.
RUN --mount=type=cache,id=altu-draw-pnpm-store,target=/pnpm/store \
    pnpm config set store-dir /pnpm/store && \
    pnpm install --frozen-lockfile --filter altu-canvas

# ── Build ──────────────────────────────────────────────────────────────────
FROM deps AS build
COPY web web
COPY docs/legal/public docs/legal/public
ARG NEXT_PUBLIC_SOURCE_URL=
ARG ALTU_HOSTED=
ENV NEXT_TELEMETRY_DISABLED=1 \
    NEXT_PUBLIC_SOURCE_URL=${NEXT_PUBLIC_SOURCE_URL} \
    ALTU_HOSTED=${ALTU_HOSTED} \
    NEXT_PUBLIC_SUPABASE_URL=http://altu-runtime-supabase-url.invalid \
    NEXT_PUBLIC_SUPABASE_ANON_KEY=altu-runtime-supabase-anon-key \
    NEXT_PUBLIC_AUTH_PROVIDERS=altu-runtime-auth-providers
RUN pnpm --filter altu-canvas run build

# Lay the server out as it will run: /app is the workspace root, the server
# is /app/web/server.js (Next.js keeps the workspace layout in "standalone").
RUN mkdir -p /out && \
    cp -a web/.next/standalone /out/app && \
    cp -a web/.next/static /out/app/web/.next/static && \
    cp -a web/public /out/app/web/public && \
    mkdir -p /out/app/docs/legal /out/app/web/.next/cache && \
    cp -a docs/legal/public /out/app/docs/legal/public
COPY LICENSE THIRD_PARTY_NOTICES.md /out/app/
# Next.js copies only the files the server loads. Put each copied package's
# licence and notice files back next to it (and the README of the prebuilt
# libvips, which lists what that binary contains).
RUN cd /out/app/node_modules/.pnpm && \
    for pkg in */node_modules/* */node_modules/@*/*; do \
      [ -f "$pkg/package.json" ] && [ ! -L "$pkg" ] || continue; \
      for f in /repo/node_modules/.pnpm/$pkg/LICEN[CS]E* /repo/node_modules/.pnpm/$pkg/license* \
               /repo/node_modules/.pnpm/$pkg/COPYING* /repo/node_modules/.pnpm/$pkg/NOTICE* \
               /repo/node_modules/.pnpm/$pkg/THIRD-PARTY* /repo/node_modules/.pnpm/@img+sharp-libvips-*/node_modules/$(echo "$pkg" | sed 's|^.*/node_modules/||')/README.md; do \
        [ -f "$f" ] && [ ! -e "$pkg/$(basename "$f")" ] && cp "$f" "$pkg/"; \
      done; \
    done; \
    find /out/app/node_modules/.pnpm -maxdepth 5 \( -iname 'LICEN[CS]E*' -o -name 'README.md' -o -name 'NOTICE*' \) | sort
COPY web/docker/runtime-config.mjs /out/app/runtime-config.mjs
# Keep copies of the files that hold a placeholder, and let the run-time user
# write exactly those files and Next.js's cache folder; nothing else.
RUN rm -rf /app && ln -s /out/app /app && \
    node /app/runtime-config.mjs collect && \
    node -e 'for (const f of JSON.parse(require("fs").readFileSync("/app/runtime-config/files.json","utf8"))) require("fs").chownSync("/app/"+f, 1000, 1000)' && \
    chown 1000:1000 /out/app/web/.next/cache

# ── Run ────────────────────────────────────────────────────────────────────
# Alpine with only the Node binary: no npm, yarn or corepack in the image.
FROM ${NODE_IMAGE} AS node
FROM ${ALPINE_IMAGE} AS run
RUN apk add --no-cache libstdc++ libgcc && \
    addgroup -g 1000 node && adduser -u 1000 -G node -s /bin/sh -D node
COPY --from=node /usr/local/bin/node /usr/local/bin/node
COPY --from=build /out/app /app
WORKDIR /app/web
ENV NODE_ENV=production \
    NEXT_TELEMETRY_DISABLED=1 \
    HOSTNAME=0.0.0.0 \
    PORT=3000
USER node
EXPOSE 3000
# Any answer below 500 counts: "/" may be a redirect.
HEALTHCHECK --interval=15s --timeout=5s --start-period=20s --retries=4 \
  CMD ["node", "-e", "fetch('http://127.0.0.1:' + (process.env.PORT || 3000) + '/', { redirect: 'manual' }).then((r) => process.exit(r.status < 500 ? 0 : 1), () => process.exit(1))"]
LABEL org.opencontainers.image.title="Altu Draw web app" \
      org.opencontainers.image.licenses="AGPL-3.0-or-later"
CMD ["/bin/sh", "-c", "node /app/runtime-config.mjs apply && exec node server.js"]
