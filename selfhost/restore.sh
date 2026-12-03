#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Puts a backup made by backup.sh back: the database schemas and the
# uploaded files. EVERYTHING stored now is replaced by the backup.
#
#   ./restore.sh latest                 newest backup in BACKUP_DIR
#   ./restore.sh 20261202T023000Z       that backup
#   ./restore.sh /path/to/backup-dir    a backup somewhere else
#   … --yes                             do not ask for confirmation
#
# Works on a running install and on an empty one (new server, or after
# `docker compose down -v`): it needs only this folder, the .env the backup
# was made with (BACKUP_PASSPHRASE and the other secrets) and the backup.
#
# What it does:
#   1. reads both files back completely (a damaged backup stops here, before
#      anything is touched);
#   2. saves the current deletion log, if the database is still there;
#   3. stops everything except Postgres;
#   4. replaces the schemas public, auth, storage and supabase_migrations
#      from the dump, in one transaction (all or nothing);
#   5. replaces the contents of the storage volume;
#   6. starts the stack and applies migrations newer than the backup;
#   7. runs reapply-erasures.sh: accounts erased after the backup was taken
#      are deleted again.

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_env
load_backup_passphrase

which=""
yes=false
for arg in "$@"; do
  case $arg in
    --yes) yes=true ;;
    -h|--help) sed -n '3,26p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) which=$arg ;;
  esac
done
[[ -n $which ]] || die "which backup? ./restore.sh latest | <name> | <path>"

dir=$(backup_dir)
if [[ $which == latest ]]; then
  src=$(ls -d "$dir"/[0-9]*T[0-9]*Z 2>/dev/null | sort | tail -n 1)
  [[ -n $src ]] || die "no backups in $dir"
elif [[ -d $which ]]; then
  src=$which
else
  src="$dir/$which"
fi
[[ -f $src/db.dump.gpg && -f $src/storage.tar.gz.gpg ]] || die "$src is not a backup (db.dump.gpg, storage.tar.gz.gpg)."

say "backup: $src"
[[ -f $src/MANIFEST ]] && sed 's/^/  /' "$src/MANIFEST" >&2

if ! $yes; then
  [[ -t 0 ]] || die "refusing to restore without --yes when not run from a terminal."
  read -r -p "Replace ALL current data of '$(project_name)' with this backup? Type 'restore': " answer
  [[ $answer == restore ]] || die "cancelled."
fi

# 1. Read both files completely before touching anything. gpg checks the
#    integrity of the whole stream; tar and pg_restore check the contents.
say "1/7 checking the backup"
gpg_decrypt < "$src/db.dump.gpg" > /dev/null || die "db.dump.gpg cannot be read (wrong BACKUP_PASSPHRASE, or damaged)."
gpg_decrypt < "$src/storage.tar.gz.gpg" | tar -tzf - >/dev/null || die "storage.tar.gz.gpg cannot be read (wrong BACKUP_PASSPHRASE, or damaged)."

# 2. The deletion log of the database we are about to replace.
if db_ready; then
  say "2/7 saving the current deletion log"
  export_deletion_log || say "  (could not; continuing with the file as it is)"
else
  say "2/7 no running database; using the deletion log file as it is"
fi

# 3. Only Postgres stays up.
say "3/7 stopping the services"
dc stop caddy web kong studio meta auth rest storage >/dev/null 2>&1 || true
dc up -d db >/dev/null
wait_for_db
# A new, empty volume: wait until the image's first-start scripts are done.
for i in $(seq 1 90); do
  [[ $(echo "select count(*) from pg_roles where rolname in ('supabase_auth_admin','supabase_storage_admin','authenticator','service_role')" | db_psql -At 2>/dev/null) == 4 ]] && break
  [[ $i == 90 ]] && die "Postgres did not finish its first start."
  sleep 2
done

# 4. Database. The dump is decrypted into the db container first, so a
#    damaged file is found before the transaction starts.
say "4/7 restoring the database"
gpg_decrypt < "$src/db.dump.gpg" | dc exec -T db sh -c 'umask 077; cat > /tmp/altu-draw-restore.dump' \
  || die "db.dump.gpg cannot be read (wrong BACKUP_PASSPHRASE, or damaged). Nothing was changed."
dc exec -T db sh -c '
  set -e
  trap "rm -f /tmp/altu-draw-restore.dump" EXIT
  pg_restore -l /tmp/altu-draw-restore.dump > /dev/null
  {
    echo "set client_min_messages = warning;"
    echo "drop schema if exists '"${BACKUP_SCHEMAS// /, }"' cascade;"
    pg_restore -f - /tmp/altu-draw-restore.dump
  } | psql -U supabase_admin -h localhost -d postgres -v ON_ERROR_STOP=1 -X -q --single-transaction > /dev/null
' || die "the database restore failed and was rolled back; the database is as it was. The services are stopped: start them with docker compose up -d."

# 5. Files.
say "5/7 restoring the files"
gpg_decrypt < "$src/storage.tar.gz.gpg" \
  | tools_run 'find /var/lib/storage -mindepth 1 -delete && tar -C /var/lib/storage -xzpf - --numeric-owner' \
  || die "restoring the files failed. The database is restored; fix the cause and run restore.sh again."

# 6. Everything up; schema changes newer than the backup.
say "6/7 starting the stack"
dc up -d --wait >/dev/null 2>&1 || dc up -d >/dev/null
"$SELFHOST_DIR/migrate.sh"

# 7. Erasures made after the backup was taken.
say "7/7 re-applying account erasures"
"$SELFHOST_DIR/reapply-erasures.sh"

say "restore finished: $(echo "select count(*) from auth.users" | db_psql -At) account(s), $(echo "select count(*) from storage.objects" | db_psql -At) file record(s)."
