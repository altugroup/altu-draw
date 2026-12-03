#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# One encrypted backup of the database and the uploaded files.
#
#   ./backup.sh                  full backup, then delete backups older than
#                                BACKUP_RETENTION_DAYS, then BACKUP_SYNC_COMMAND
#   ./backup.sh --deletion-log   only refresh deletion-log.csv (runs often)
#
# Writes $BACKUP_DIR/<UTC time>/
#   db.dump.gpg          pg_dump (custom format) of the schemas public, auth,
#                        storage and supabase_migrations
#   storage.tar.gz.gpg   the storage volume (the image files)
#   MANIFEST             versions, row counts, sizes, SHA-256 of both files
# Both files are encrypted with gpg (AES-256) and BACKUP_PASSPHRASE from
# .env. The stack keeps running; the dump is one consistent snapshot. Files
# are copied after the dump, and files never change once uploaded, so the
# copy holds every file the dump refers to.
#
# Scheduled by ./schedule.sh install.

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_env

db_ready || die "the database is not running (docker compose up -d)."

if [[ ${1-} == --deletion-log ]]; then
  export_deletion_log
  exit 0
fi

load_backup_passphrase
# Checked before any work. 35 days is how long the database keeps the record
# of an erased account (public.account_deletions); a backup older than that
# record could bring the account back when restored.
retention=$(env_get BACKUP_RETENTION_DAYS 30)
[[ $retention =~ ^[0-9]+$ && $retention -ge 1 ]] || die "BACKUP_RETENTION_DAYS must be a number of days, at least 1."
[[ $retention -le $MAX_BACKUP_RETENTION_DAYS ]] || die "BACKUP_RETENTION_DAYS=$retention is more than $MAX_BACKUP_RETENTION_DAYS, the days an erased account stays on record. Set it to $MAX_BACKUP_RETENTION_DAYS or less in .env."
dir=$(backup_dir)
( umask 077; mkdir -p "$dir" )

lock="$dir/.lock"
mkdir "$lock" 2>/dev/null || die "another backup is running (or remove $lock)."
stamp=$(date -u +%Y%m%dT%H%M%SZ)
work="$dir/.partial-$stamp"
trap 'rm -rf "$work" "$lock"' EXIT
( umask 077; mkdir "$work" )
umask 077

schema_args=""
for s in $BACKUP_SCHEMAS; do schema_args="$schema_args -n $s"; done

say "database → db.dump.gpg"
dc exec -T db pg_dump -U supabase_admin -h localhost -d postgres -Fc $schema_args \
  | gpg_encrypt > "$work/db.dump.gpg"

say "files → storage.tar.gz.gpg"
tools_run 'tar -C /var/lib/storage -czf - .' \
  | gpg_encrypt > "$work/storage.tar.gz.gpg"

# Read both back: a backup that cannot be decrypted and listed is no backup.
say "verifying"
tables=$(gpg_decrypt < "$work/db.dump.gpg" | dc exec -T db sh -c 'pg_restore -l | grep -c " TABLE DATA "') \
  || die "the database dump does not read back."
files=$(gpg_decrypt < "$work/storage.tar.gz.gpg" | tar -tzf - | grep -vc '/$' || true)

counts=$(db_psql -At <<'SQL'
select 'accounts=' || (select count(*) from auth.users);
select 'file_records=' || (select count(*) from storage.objects);
select 'migrations=' || coalesce((select string_agg(version, ' ' order by version) from supabase_migrations.schema_migrations), '');
SQL
) || counts="(row counts unavailable)"

sha() { if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }
{
  echo "created=$stamp"
  echo "project=$(project_name)"
  echo "postgres=$(echo 'show server_version' | db_psql -At)"
  echo "schemas=$BACKUP_SCHEMAS"
  echo "tables_with_data=$tables"
  echo "$counts"
  echo "storage_entries=$files"
  echo "encryption=gpg symmetric AES256"
  echo "sha256 db.dump.gpg $(sha "$work/db.dump.gpg")"
  echo "sha256 storage.tar.gz.gpg $(sha "$work/storage.tar.gz.gpg")"
} > "$work/MANIFEST"

mv "$work" "$dir/$stamp"
say "backup written: $dir/$stamp ($(du -sh "$dir/$stamp" | cut -f1))"

# Retention: delete backups older than BACKUP_RETENTION_DAYS.
cutoff=$(days_ago "$retention" %Y%m%dT%H%M%SZ)
removed=0
for old in "$dir"/[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]T[0-9][0-9][0-9][0-9][0-9][0-9]Z; do
  [[ -d $old ]] || continue
  if [[ $(basename "$old") < $cutoff ]]; then rm -rf "$old"; removed=$((removed + 1)); fi
done
# Leftovers of interrupted runs.
find "$dir" -maxdepth 1 -name '.partial-*' -mmin +1440 -exec rm -rf {} + 2>/dev/null || true
say "retention: $removed backup(s) older than $retention days removed."

export_deletion_log

sync_command=$(env_get BACKUP_SYNC_COMMAND)
if [[ -n $sync_command ]]; then
  say "off-site copy: $sync_command"
  BACKUP_DIR="$dir" sh -c "$sync_command" || die "BACKUP_SYNC_COMMAND failed; the local backup is fine."
fi
