#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Starts Realtime. Copied from Supabase's self-host kit
# (docker/volumes/realtime/docker-entrypoint.sh, Apache-2.0).
#
# Realtime runs on the Erlang VM, whose nodes trust each other through a
# shared "cookie". This install runs one node, which shares it with nobody, so
# unless RELEASE_COOKIE is set a random one is made at every start.
set -e

if [ -z "${RELEASE_COOKIE:-}" ]; then
  RELEASE_COOKIE="$(openssl rand -hex 28)"
  export RELEASE_COOKIE
  echo "RELEASE_COOKIE not set; generated an ephemeral Erlang cookie for this node."
fi

# On to the image's own entrypoint (migrations, the seeded tenant) and the
# command from docker-compose.yml.
exec /usr/bin/tini -s -g -- /app/run.sh "$@"
