#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Shared by the scripts in this folder. Not run on its own.

SELFHOST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="$SELFHOST_DIR/.env"

die() { echo "error: $*" >&2; exit 1; }
say() { echo "$*" >&2; }

require_env() {
  [[ -f "$ENV_FILE" ]] || die "$ENV_FILE not found. Run ./init.sh first."
}

# env_get KEY [default] — a value from .env, without surrounding quotes.
env_get() {
  local key=$1 default=${2-} line value
  line=$(grep -E "^${key}=" "$ENV_FILE" 2>/dev/null | tail -n 1) || true
  if [[ -z $line ]]; then printf '%s' "$default"; return; fi
  value=${line#*=}
  if [[ $value == \"*\" && ${#value} -ge 2 ]]; then value=${value:1:${#value}-2}
  elif [[ $value == \'*\' && ${#value} -ge 2 ]]; then value=${value:1:${#value}-2}
  fi
  if [[ -z $value ]]; then printf '%s' "$default"; else printf '%s' "$value"; fi
}

# dc … — docker compose for this install, wherever the script is called from.
dc() {
  ( cd "$SELFHOST_DIR" && docker compose "$@" )
}

# psql inside the db container, as the superuser. SQL on stdin.
db_psql() {
  dc exec -T db psql -U supabase_admin -h localhost -d postgres -v ON_ERROR_STOP=1 -X -q "$@"
}

db_ready() {
  dc exec -T db pg_isready -U postgres -h localhost >/dev/null 2>&1
}

wait_for_db() {
  local i
  for i in $(seq 1 60); do
    db_ready && return 0
    sleep 2
  done
  die "Postgres did not become ready."
}

# Backup directory as an absolute path.
backup_dir() {
  local dir
  dir=$(env_get BACKUP_DIR ./backups)
  [[ $dir == /* ]] || dir="$SELFHOST_DIR/${dir#./}"
  printf '%s' "$dir"
}

# gpg with the passphrase from .env on file descriptor 3.
gpg_encrypt() { # stdin → stdout
  gpg --batch --yes --quiet --no-tty --pinentry-mode loopback \
      --symmetric --cipher-algo AES256 --compress-algo none \
      --passphrase-fd 3 3< <(printf '%s' "$BACKUP_PASSPHRASE")
}
gpg_decrypt() { # stdin → stdout
  gpg --batch --yes --quiet --no-tty --pinentry-mode loopback \
      --decrypt --passphrase-fd 3 3< <(printf '%s' "$BACKUP_PASSPHRASE")
}

load_backup_passphrase() {
  BACKUP_PASSPHRASE=$(env_get BACKUP_PASSPHRASE)
  [[ -n $BACKUP_PASSPHRASE ]] || die "BACKUP_PASSPHRASE is empty in .env."
  command -v gpg >/dev/null || die "gpg is not installed (Debian/Ubuntu: apt install gnupg)."
}

is_uuid() {
  [[ $1 =~ ^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$ ]]
}

# "schema.table" → validated, or exit.
deletion_table() {
  local t
  t=$(env_get DELETION_LOG_TABLE public.account_deletions)
  [[ $t =~ ^[a-z_][a-z0-9_]*\.[a-z_][a-z0-9_]*$ ]] || die "DELETION_LOG_TABLE must look like schema.table"
  printf '%s' "$t"
}

deletion_table_exists() {
  local t; t=$(deletion_table)
  [[ $(echo "select to_regclass('$t') is not null" | db_psql -At) == t ]]
}

# days_ago N FORMAT — UTC time N days ago (GNU and BSD date).
days_ago() {
  date -u -d "-$1 days" +"$2" 2>/dev/null || date -u -v-"$1"d +"$2"
}

# Schemas that hold everything the product stores: accounts (auth), file
# records (storage), boards and the library (public), and the list of applied
# migrations. Everything else in the database is recreated by the images.
BACKUP_SCHEMAS="public auth storage supabase_migrations"

DELETION_LOG_FILE_NAME="deletion-log.csv"

# The database forgets an erased account after 35 days
# (prune_operational_data() in ../supabase/migrations). No backup may be
# kept longer: backup.sh refuses a larger BACKUP_RETENTION_DAYS.
MAX_BACKUP_RETENTION_DAYS=35

# export_deletion_log — merge the deletion-log table into
# $BACKUP_DIR/deletion-log.csv (user_id,deleted_at; no email). The file is
# kept outside the database backups on purpose: after a restore the table
# is as old as the backup, the file is not.
export_deletion_log() {
  local dir file table tmp keep_days cutoff
  dir=$(backup_dir); file="$dir/$DELETION_LOG_FILE_NAME"
  table=$(deletion_table)
  ( umask 077; mkdir -p "$dir"; touch "$file" )
  if ! deletion_table_exists; then
    say "deletion log: table $table does not exist; nothing exported."
    return 0
  fi
  tmp=$(mktemp)
  echo "copy (select user_id, to_char(deleted_at at time zone 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') from $table) to stdout with (format csv)" \
    | db_psql > "$tmp" || { rm -f "$tmp"; die "could not read $table"; }
  # An id stays in the file until no backup can still contain the account:
  # the backup retention plus a week (so 37 days by default, 42 at most;
  # the table itself drops a row after 35).
  keep_days=$(( $(env_get BACKUP_RETENTION_DAYS 30) + 7 ))
  cutoff=$(days_ago "$keep_days" %Y-%m-%dT%H:%M:%SZ)
  cat "$file" "$tmp" | awk -F, -v cutoff="$cutoff" 'NF == 2 && $2 >= cutoff && !seen[$1]++' | sort > "$tmp.merged"
  cat "$tmp.merged" > "$file"
  rm -f "$tmp" "$tmp.merged"
  say "deletion log: $(grep -c . "$file" || true) erased account(s) on file ($file)."
}

# The Compose project name: the environment wins over .env, as in Compose.
project_name() {
  printf '%s' "${COMPOSE_PROJECT_NAME:-$(env_get COMPOSE_PROJECT_NAME altu-draw)}"
}

# tools_run 'shell command' — one command in the helper container (storage
# volume + internal network). stdin is passed through.
tools_run() {
  ( cd "$SELFHOST_DIR" && docker compose --progress quiet run --rm --no-deps -T tools "$1" )
}
