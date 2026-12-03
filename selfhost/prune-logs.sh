#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Deletes log entries older than LOG_RETENTION_DAYS (.env, default 30).
# Run daily (./schedule.sh install does that), as root.
#
# What carries IP addresses here, and where it lives:
#   - Caddy's access log, Postgres' log and Auth's request log: the
#     containers' Docker logs (json-file; docker-compose.yml also caps each
#     at 3 × 10 MB);
#   - Auth's audit log: the table auth.audit_log_entries.
#
# A daily run cuts at one day less than the limit, so nothing is ever older
# than LOG_RETENTION_DAYS.

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_env

days=$(env_get LOG_RETENTION_DAYS 30)
[[ $days =~ ^[0-9]+$ && $days -ge 1 ]] || die "LOG_RETENTION_DAYS must be a number of days, at least 1."
keep=$((days - 1))
cutoff=$(days_ago "$keep" %Y-%m-%dT%H:%M:%S)

# --- Auth's audit log ---------------------------------------------------
if db_ready; then
  n=$(echo "with gone as (delete from auth.audit_log_entries where created_at < now() - interval '$keep days' returning 1) select count(*) from gone" | db_psql -At)
  say "auth.audit_log_entries: $n row(s) older than $keep days deleted."
else
  say "database not running; audit log not pruned."
fi

# --- Container logs -------------------------------------------------------
# Each line of a json-file log ends with "time":"<RFC 3339 UTC>"}. Lines are
# in time order, so everything before the first line that is new enough goes.
prune_file() {
  local f=$1 first tmp
  [[ -s $f ]] || return 0
  first=$(awk -v cutoff="$cutoff" '
    match($0, /"time":"[^"]+"\}$/) { if (substr($0, RSTART + 8, 19) >= cutoff) { print NR; exit } }' "$f")
  if [[ -z $first ]]; then
    : > "$f"                      # every line is too old
    pruned=$((pruned + 1))
  elif [[ $first -gt 1 ]]; then
    tmp=$(mktemp)
    tail -n +"$first" "$f" > "$tmp"
    cat "$tmp" > "$f"             # same file, so Docker keeps writing to it
    rm -f "$tmp"
    pruned=$((pruned + 1))
  fi
}

pruned=0
unreadable=0
for id in $(dc ps -aq 2>/dev/null); do
  path=$(docker inspect -f '{{.LogPath}}' "$id" 2>/dev/null || true)
  [[ -n $path ]] || continue
  if [[ ! -r $path ]]; then unreadable=$((unreadable + 1)); continue; fi
  for f in "$path" "$path".[0-9]*; do
    [[ -f $f ]] || continue
    case $f in
      *.gz) # compressed rotations: whole file by age
        if [[ -n $(find "$f" -mtime +"$keep" 2>/dev/null) ]]; then rm -f "$f"; pruned=$((pruned + 1)); fi ;;
      *) prune_file "$f" ;;
    esac
  done
done
if [[ $unreadable -gt 0 ]]; then
  say "container logs: $unreadable log file(s) not readable from here (run as root on the Docker host;"
  say "  not possible with Docker Desktop, where the size cap in docker-compose.yml is the only limit)."
fi
say "container logs: $pruned file(s) had entries older than $keep days removed."
