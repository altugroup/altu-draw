#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Fills the $VARIABLES in kong.yml from the environment, then starts Kong.
# Adapted from Supabase's self-host kit (docker/volumes/api/kong-entrypoint.sh,
# Apache-2.0).

# A request without an Authorization header gets its API key as the bearer
# token, so PostgREST and Storage see the `anon` (or service) role.
export LUA_AUTH_EXPR="\$(headers.authorization or headers.apikey)"
# Realtime's WebSocket: the API key arrives in the query string
# (?apikey=…) and Realtime reads it from the x-api-key header.
export LUA_RT_WS_EXPR="\$(query_params.apikey)"

# awk, not eval/echo: eval strips the double quotes that keep
# "Header: value" a YAML string.
awk '{
  result = ""
  rest = $0
  while (match(rest, /\$[A-Za-z_][A-Za-z_0-9]*/)) {
    varname = substr(rest, RSTART + 1, RLENGTH - 1)
    if (varname in ENVIRON) {
      result = result substr(rest, 1, RSTART - 1) ENVIRON[varname]
    } else {
      result = result substr(rest, 1, RSTART + RLENGTH - 1)
    }
    rest = substr(rest, RSTART + RLENGTH)
  }
  print result rest
}' /home/kong/temp.yml > "$KONG_DECLARATIVE_CONFIG"

exec /entrypoint.sh kong docker-start
