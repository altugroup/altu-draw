#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Deletes again every account that was erased before. Run after a restore
# (restore.sh does): a backup brings back accounts that were deleted after
# it was taken, and they must not stay.
#
#   ./reapply-erasures.sh
#
# Which accounts: the ids in $BACKUP_DIR/deletion-log.csv (kept up to date
# by backup.sh, outside the database) plus the rows of DELETION_LOG_TABLE
# (user_id, deleted_at), if that table exists. For each id that is in the
# database again it removes the account's files through the Storage API,
# the account through the Auth admin API (its boards, library, stickers and
# file records go with it), and Auth's audit-log entries about it. Ids are
# then written back to the table, so the log is complete again.
#
# Safe to run at any time; with nothing to do it changes nothing.

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_env
db_ready || die "the database is not running (docker compose up -d)."

table=$(deletion_table)
file="$(backup_dir)/$DELETION_LOG_FILE_NAME"

list=$(mktemp)
trap 'rm -f "$list"' EXIT

from_file=0
if [[ -f $file ]]; then
  awk -F, 'NF == 2' "$file" >> "$list"
  from_file=$(awk -F, 'NF == 2' "$file" | grep -c . || true)
else
  say "note: $file not found. It is written by backup.sh; without it only"
  say "      erasures recorded in the restored database can be re-applied."
fi

have_table=false
from_table=0
if deletion_table_exists; then
  have_table=true
  echo "copy (select user_id, to_char(deleted_at at time zone 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') from $table) to stdout with (format csv)" \
    | db_psql > "$list.table"
  from_table=$(grep -c . "$list.table" || true)
  cat "$list.table" >> "$list"; rm -f "$list.table"
else
  say "note: table $table does not exist in this database, so it has no"
  say "      deletion log of its own. Only $file is used."
fi

ids=$(awk -F, '!seen[$1]++ { print $1 "," $2 }' "$list")
total=$(grep -c . <<<"$ids" || true)
say "deletion log: $from_file id(s) on file, $from_table in the table, $total distinct."

api() { # api METHOD URL  (JSON body on stdin) → prints the HTTP status
  tools_run \
    "curl -sS -o /dev/null -w '%{http_code}' -X '$1' -H \"Authorization: Bearer \$SERVICE_ROLE_KEY\" -H \"apikey: \$SERVICE_ROLE_KEY\" -H 'Content-Type: application/json' --data-binary @- '$2'"
}

erased=0
absent=0
while IFS=, read -r id deleted_at; do
  [[ -n $id ]] || continue
  is_uuid "$id" || die "not a user id in the deletion log: $id"
  [[ $deleted_at =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$ ]] || die "not a timestamp in the deletion log: $deleted_at"

  present=$(echo "select count(*) from auth.users where id = '$id'" | db_psql -At)
  if [[ $present == 1 ]]; then
    # Files first, through the Storage API so the files on disk go too.
    before=-1
    while :; do
      count=$(echo "select count(*) from storage.objects where bucket_id = 'files' and name like '$id/%'" | db_psql -At)
      [[ $count == 0 ]] && break
      [[ $count == "$before" ]] && die "Storage answered 200 but deleted nothing for $id."
      before=$count
      body=$(echo "select json_build_object('prefixes', json_agg(name))::text from (select name from storage.objects where bucket_id = 'files' and name like '$id/%' order by name limit 100) o" | db_psql -At)
      status=$(printf '%s' "$body" | api DELETE http://storage:5000/object/files)
      [[ $status == 200 ]] || die "Storage refused to delete files of $id (HTTP $status)."
    done
    status=$(printf '{"should_soft_delete":false}' | api DELETE "http://auth:9999/admin/users/$id")
    [[ $status == 200 ]] || die "Auth refused to delete account $id (HTTP $status)."
    left=$(echo "select (select count(*) from auth.users where id = '$id') + (select count(*) from storage.objects where bucket_id = 'files' and name like '$id/%')" | db_psql -At)
    [[ $left == 0 ]] || die "account $id is still present after deletion."
    erased=$((erased + 1))
    say "erased again: $id (first deleted $deleted_at)"
  else
    absent=$((absent + 1))
  fi

  # Auth keeps who-did-what entries (with email and IP) after an account is
  # gone. Remove the ones about this account.
  echo "delete from auth.audit_log_entries where payload->>'actor_id' = '$id' or payload->'traits'->>'user_id' = '$id'" | db_psql

  if $have_table; then
    echo "insert into $table (user_id, deleted_at) select '$id', '$deleted_at'::timestamptz where not exists (select 1 from $table where user_id = '$id')" | db_psql
  fi
done <<<"$ids"

say "erasures re-applied: $erased account(s) deleted again, $absent already absent."
